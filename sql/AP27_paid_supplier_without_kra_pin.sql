/* ============================================================================
   AP27  Domestic supplier paid in the period without a valid KRA PIN
   ----------------------------------------------------------------------------
   Finds     : Suppliers paid in the period that have no value in KRA PIN
               format (A or P + 9 digits + letter) in any of the three places
               the ERP environment records it - supplier Taxpayer ID, supplier Tax
               Registration, or an active site's Tax Registration. Supplier
               types in pin_exempt_vendor_types (import suppliers, employees,
               the tax authority) are skipped.
   Why       : A Kenyan supplier without a PIN cannot issue a valid tax invoice,
               withholding obligations cannot be reported against it, and an
               unidentifiable payee is a classic shell-supplier trait.
   the ERP environment note : <tax_id_coverage>
               (diagnostics <snapshot_date>); this test shows which of the rest are
               actually being paid.
   Anchor    : ap_checks_all.check_date
   Binds     : start_date, end_date, pin_exempt_vendor_types
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                              AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                          AS d_end_excl,
           ',' || UPPER(REPLACE(:pin_exempt_vendor_types, ' ', '')) || ',' AS exempt_types
    FROM   dual
),
paid AS (
    SELECT c.vendor_id,
           COUNT(*)                          AS payment_count,
           SUM(NVL(c.base_amount, c.amount)) AS paid_kes,
           MAX(TRUNC(c.check_date))          AS last_payment_date
    FROM   ap_checks_all c
    CROSS  JOIN p
    WHERE  c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.void_date IS NULL
    GROUP  BY c.vendor_id
),
pins AS (
    SELECT v.vendor_id, UPPER(REGEXP_REPLACE(v.num_1099, '[^A-Za-z0-9]', '')) AS pin
    FROM   ap_suppliers v
    WHERE  v.vendor_id IN (SELECT vendor_id FROM paid) AND v.num_1099 IS NOT NULL
    UNION ALL
    SELECT v.vendor_id, UPPER(REGEXP_REPLACE(v.vat_registration_num, '[^A-Za-z0-9]', ''))
    FROM   ap_suppliers v
    WHERE  v.vendor_id IN (SELECT vendor_id FROM paid) AND v.vat_registration_num IS NOT NULL
    UNION ALL
    SELECT ss.vendor_id, UPPER(REGEXP_REPLACE(ss.vat_registration_num, '[^A-Za-z0-9]', ''))
    FROM   ap_supplier_sites_all ss
    WHERE  ss.vendor_id IN (SELECT vendor_id FROM paid) AND ss.vat_registration_num IS NOT NULL
    AND    NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
)
SELECT v.vendor_name                                                  AS vendor_name,
       v.segment1                                                     AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')                       AS vendor_type,
       TRUNC(v.creation_date)                                         AS supplier_created_on,
       v.num_1099                                                     AS taxpayer_id_on_file,
       v.vat_registration_num                                         AS tax_registration_on_file,
       CASE WHEN EXISTS (SELECT 1 FROM pins x WHERE x.vendor_id = v.vendor_id)
            THEN 'Value on file but not in KRA PIN format'
            ELSE 'No PIN recorded' END                                AS pin_status,
       pd.payment_count                                               AS payments_in_period,
       pd.last_payment_date                                           AS last_payment_date,
       pd.paid_kes                                                    AS risk_amount_kes,
       v.vendor_id                                                    AS vendor_id
FROM   paid pd
CROSS  JOIN p
JOIN   ap_suppliers v ON v.vendor_id = pd.vendor_id
WHERE  NOT EXISTS (SELECT 1 FROM pins x
                   WHERE  x.vendor_id = v.vendor_id
                   AND    REGEXP_LIKE(x.pin, '^[AP][0-9]{9}[A-Z]$'))
AND    INSTR(p.exempt_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;
