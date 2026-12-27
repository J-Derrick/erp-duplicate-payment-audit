/* ============================================================================
   AP29  Payment to a supplier site that is on hold
   ----------------------------------------------------------------------------
   Finds     : Non-void payments dated in the period to a supplier site that is
               currently set to "Hold All Payments" or "Hold Unvalidated
               Invoices", with the site's hold reason. Flags reasons that cite
               KRA or an agency notice.
   Why       : A supplier is put on hold for a reason - at the ERP environment several cite KRA
               letters (agency notices). Under the Tax Procedures Act, money
               owed to a supplier under an agency notice must go to KRA; paying
               the supplier instead can leave the ERP environment liable for that tax.
   Limits    : Oracle keeps only the CURRENT hold flags (AuditTrail is not
               active on supplier sites), so HOLD_IN_PLACE_AT_PAYMENT is inferred:
               if the site record has not changed since before the payment, the
               hold was in place when the payment was made.
   the ERP environment note : <snapshot_date>: <hold_summary>
   Anchor    : ap_checks_all.check_date
   Binds     : start_date, end_date
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
)
SELECT v.vendor_name                                                   AS vendor_name,
       v.segment1                                                      AS vendor_number,
       ss.vendor_site_code                                             AS site_code,
       c.check_number                                                  AS payment_doc_number,
       TRUNC(c.check_date)                                             AS payment_date,
       c.payment_method_code                                           AS payment_method,
       c.currency_code                                                 AS currency,
       c.amount                                                        AS payment_amount,
       fp.user_name                                                    AS payment_created_by,
       CASE WHEN NVL(ss.hold_all_payments_flag, 'N') = 'Y'
             AND NVL(ss.hold_future_payments_flag, 'N') = 'Y'
                 THEN 'Hold all payments + hold unvalidated invoices'
            WHEN NVL(ss.hold_all_payments_flag, 'N') = 'Y'
                 THEN 'Hold all payments'
            ELSE 'Hold unvalidated invoices' END                       AS site_hold_type,
       NVL(ss.hold_reason, '(no reason given)')                        AS site_hold_reason,
       CASE WHEN UPPER(NVL(ss.hold_reason, ' ')) LIKE '%KRA%'
              OR UPPER(NVL(ss.hold_reason, ' ')) LIKE '%AGENCY%'
            THEN 'Y' ELSE 'N' END                                      AS kra_or_agency_notice,
       TRUNC(ss.last_update_date)                                      AS site_last_changed,
       CASE WHEN ss.last_update_date < c.creation_date
            THEN 'Yes - site unchanged since before the payment'
            ELSE 'Unknown - site changed after the payment' END        AS hold_in_place_at_payment,
       NVL(c.base_amount, c.amount)                                    AS risk_amount_kes,
       c.check_id                                                      AS check_id
FROM   ap_checks_all c
CROSS  JOIN p
JOIN   ap_supplier_sites_all ss ON ss.vendor_site_id = c.vendor_site_id
JOIN   ap_suppliers v           ON v.vendor_id       = c.vendor_id
LEFT   JOIN fnd_user fp         ON fp.user_id        = c.created_by
WHERE  c.check_date >= p.d_start
AND    c.check_date <  p.d_end_excl
AND    c.void_date IS NULL
AND   (NVL(ss.hold_all_payments_flag, 'N') = 'Y' OR NVL(ss.hold_future_payments_flag, 'N') = 'Y')
ORDER  BY kra_or_agency_notice DESC, risk_amount_kes DESC;
