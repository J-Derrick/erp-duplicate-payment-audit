/* ============================================================================
   AP14  Payment to a supplier bank account created or changed shortly before
   ----------------------------------------------------------------------------
   Finds     : Electronic payments dated in the period where the bank account
               actually paid (ap_checks_all.external_bank_account_id) was
               created, or its record updated, within N days before the
               payment. Flags when the same user changed the account and
               created the payment (segregation-of-duties breach).
   Why       : The highest-impact AP fraud: redirect a genuine supplier's
               payment to a different account, then let the next pay run go.
   Fixes     : 1) Uses the account the payment went to. The iby_account_owners
                  variants joined EVERY account the supplier owns, multiplying
                  rows and flagging payments that went to an unchanged account.
               2) Also catches NEW accounts (creation_date), not only updates.
               3) Account numbers are masked to the last 4 characters so the
                  e-mail and workbook do not circulate full bank details.
   Note      : last_update_date moves on any edit to the record. If AuditTrail
               is enabled on IBY_EXT_BANK_ACCOUNTS (section 9 of
               00_environment_checks.sql), confirm the field that changed in
               the shadow table before raising a finding.
   Anchor    : ap_checks_all.check_date
   Binds     : start_date, end_date, bank_change_window_days
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:bank_change_window_days)    AS win
    FROM   dual
)
SELECT v.vendor_name                                                      AS vendor_name,
       v.segment1                                                         AS vendor_number,
       c.check_number                                                     AS payment_doc_number,
       TRUNC(c.check_date)                                                AS payment_date,
       c.payment_method_code                                              AS payment_method,
       c.currency_code                                                    AS currency,
       c.amount                                                           AS payment_amount,
       c.status_lookup_code                                               AS payment_status,
       (SELECT hp.party_name FROM hz_parties hp WHERE hp.party_id = eba.bank_id) AS bank_name,
       'XXXX' || SUBSTR(REGEXP_REPLACE(eba.bank_account_num, '[^A-Za-z0-9]', ''), -4)
                                                                          AS bank_account_masked,
       eba.bank_account_name                                              AS bank_account_name,
       TRUNC(eba.creation_date)                                           AS account_created_on,
       fc.user_name                                                       AS account_created_by,
       TRUNC(eba.last_update_date)                                        AS account_updated_on,
       fu.user_name                                                       AS account_updated_by,
       CASE WHEN TRUNC(c.check_date) - TRUNC(eba.creation_date) BETWEEN 0 AND p.win
            THEN 'New bank account'
            ELSE 'Bank account record updated' END                        AS change_type,
       -- most recent qualifying change (last_update_date is never before creation_date)
       CASE WHEN TRUNC(c.check_date) - TRUNC(eba.last_update_date) BETWEEN 0 AND p.win
            THEN TRUNC(c.check_date) - TRUNC(eba.last_update_date)
            ELSE TRUNC(c.check_date) - TRUNC(eba.creation_date) END       AS days_change_to_payment,
       fp.user_name                                                       AS payment_created_by,
       CASE WHEN c.created_by IN (eba.created_by, eba.last_updated_by)
            THEN 'Y' ELSE 'N' END                                         AS same_user_changed_and_paid,
       NVL(c.base_amount, c.amount)                                       AS risk_amount_kes,
       c.check_id                                                         AS check_id
FROM   ap_checks_all c
CROSS  JOIN p
JOIN   iby_ext_bank_accounts eba ON eba.ext_bank_account_id = c.external_bank_account_id
JOIN   ap_suppliers v            ON v.vendor_id             = c.vendor_id
LEFT   JOIN fnd_user fc          ON fc.user_id              = eba.created_by
LEFT   JOIN fnd_user fu          ON fu.user_id              = eba.last_updated_by
LEFT   JOIN fnd_user fp          ON fp.user_id              = c.created_by
WHERE  c.check_date >= p.d_start
AND    c.check_date <  p.d_end_excl
AND    c.void_date IS NULL
AND   (   TRUNC(c.check_date) - TRUNC(eba.creation_date)    BETWEEN 0 AND p.win
       OR TRUNC(c.check_date) - TRUNC(eba.last_update_date) BETWEEN 0 AND p.win)
ORDER  BY risk_amount_kes DESC;
