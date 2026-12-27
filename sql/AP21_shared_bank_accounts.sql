/* ============================================================================
   AP21  Same bank account on more than one active supplier
   ----------------------------------------------------------------------------
   Finds     : Active supplier bank accounts whose account number (ignoring
               spaces and dashes) at the same bank branch is held by two or
               more different active suppliers. Flags groups that mix an
               EMPLOYEE-type supplier with a trading supplier, groups where the
               account names differ, and groups touched in the period. Shows
               what was paid into the account during the period.
   Why       : Shared accounts point to duplicate supplier records, shell
               suppliers or an employee's account hidden behind a supplier name.
   Fixes     : The old query grouped by account number AND account name, so the
               most suspicious case - same number, different names - was split
               into separate groups and never shown. Branch is now part of the
               key so equal numbers at different banks do not match.
   Note      : If Oracle Payments encryption is on, bank_account_num holds a
               masked value and false matches appear. In that case replace
               eba.bank_account_num with eba.bank_account_num_hash1 in the acct
               CTE (check with section 8 of 00_environment_checks.sql).
               Account numbers are masked in the output.
   Anchor    : master data (all active records); paid amount uses check_date
   Binds     : start_date, end_date
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
),
acct AS (
    SELECT DISTINCT
           eba.ext_bank_account_id,
           NVL(eba.branch_id, -1)                                           AS branch_id,
           eba.bank_id,
           UPPER(REGEXP_REPLACE(eba.bank_account_num, '[^A-Za-z0-9]', ''))  AS acct_norm,
           UPPER(TRIM(eba.bank_account_name))                               AS account_name,
           GREATEST(eba.creation_date, eba.last_update_date)                AS acct_last_change,
           v.vendor_id,
           v.vendor_name,
           v.segment1                                                       AS vendor_number,
           NVL(v.vendor_type_lookup_code, '(none)')                         AS vendor_type,
           v.creation_date                                                  AS vendor_created
    FROM   iby_ext_bank_accounts eba
    JOIN   iby_account_owners ao ON ao.ext_bank_account_id = eba.ext_bank_account_id
    JOIN   ap_suppliers v        ON v.party_id             = ao.account_owner_party_id
    WHERE  eba.bank_account_num IS NOT NULL
    AND    NVL(eba.end_date,         SYSDATE + 1) > SYSDATE
    AND    NVL(ao.end_date,          SYSDATE + 1) > SYSDATE
    AND    NVL(v.end_date_active,    SYSDATE + 1) > SYSDATE
    AND    NVL(v.enabled_flag, 'Y') = 'Y'
),
grp AS (
    SELECT a.branch_id,
           a.acct_norm,
           MAX(a.bank_id)                                                   AS bank_id,
           COUNT(DISTINCT a.vendor_id)                                      AS supplier_count,
           COUNT(DISTINCT a.account_name)                                   AS distinct_account_names,
           MAX(CASE WHEN a.vendor_type =  'EMPLOYEE' THEN 1 ELSE 0 END)     AS has_employee,
           MAX(CASE WHEN a.vendor_type <> 'EMPLOYEE' THEN 1 ELSE 0 END)     AS has_trading,
           MAX(GREATEST(a.acct_last_change, a.vendor_created))              AS last_change
    FROM   acct a
    GROUP  BY a.branch_id, a.acct_norm
    HAVING COUNT(DISTINCT a.vendor_id) > 1
),
sup_list AS (
    SELECT z.branch_id,
           z.acct_norm,
           LISTAGG(z.vendor_name || ' (' || z.vendor_number || ', ' || z.vendor_type || ')', ' | ')
               WITHIN GROUP (ORDER BY z.vendor_name)                        AS suppliers,
           LISTAGG(z.account_name, ' | ') WITHIN GROUP (ORDER BY z.account_name) AS account_names
    FROM  (SELECT DISTINCT a.branch_id, a.acct_norm, a.vendor_name, a.vendor_number,
                           a.vendor_type, a.account_name
           FROM   acct a
           JOIN   grp g ON g.branch_id = a.branch_id AND g.acct_norm = a.acct_norm) z
    GROUP  BY z.branch_id, z.acct_norm
),
paid AS (
    SELECT k.branch_id,
           k.acct_norm,
           COUNT(c.check_id)                  AS payment_count,
           SUM(NVL(c.base_amount, c.amount))  AS paid_kes
    FROM  (SELECT DISTINCT a.branch_id, a.acct_norm, a.ext_bank_account_id
           FROM   acct a
           JOIN   grp g ON g.branch_id = a.branch_id AND g.acct_norm = a.acct_norm) k
    CROSS  JOIN p
    JOIN   ap_checks_all c ON c.external_bank_account_id = k.ext_bank_account_id
    WHERE  c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.void_date IS NULL
    GROUP  BY k.branch_id, k.acct_norm
)
SELECT (SELECT hp.party_name FROM hz_parties hp WHERE hp.party_id = g.bank_id)   AS bank_name,
       (SELECT hp.party_name FROM hz_parties hp WHERE hp.party_id = g.branch_id) AS branch_name,
       'XXXX' || SUBSTR(g.acct_norm, -4)                                         AS bank_account_masked,
       g.supplier_count                                                          AS supplier_count,
       s.suppliers                                                               AS suppliers,
       s.account_names                                                           AS account_names,
       CASE WHEN g.distinct_account_names > 1 THEN 'Y' ELSE 'N' END              AS account_names_differ,
       CASE WHEN g.has_employee = 1 AND g.has_trading = 1 THEN 'Y' ELSE 'N' END  AS employee_and_supplier,
       CASE WHEN g.last_change >= p.d_start THEN 'Y' ELSE 'N' END                AS changed_in_period,
       NVL(pd.payment_count, 0)                                                  AS payments_in_period,
       NVL(pd.paid_kes, 0)                                                       AS risk_amount_kes,
       g.branch_id                                                               AS branch_id,
       ORA_HASH(g.acct_norm)                                                     AS account_hash
FROM   grp g
CROSS  JOIN p
JOIN   sup_list s    ON s.branch_id  = g.branch_id AND s.acct_norm  = g.acct_norm
LEFT   JOIN paid pd  ON pd.branch_id = g.branch_id AND pd.acct_norm = g.acct_norm
ORDER  BY employee_and_supplier DESC, risk_amount_kes DESC;
