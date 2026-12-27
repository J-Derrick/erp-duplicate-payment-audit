/* ============================================================================
   AP24  New supplier paid soon after creation
   ----------------------------------------------------------------------------
   Finds     : Suppliers whose FIRST ever payment falls in the period and within
               N days of the supplier record being created. Flags when the user
               who created the supplier also keyed one of its invoices
               (segregation of duties).
   Why       : Fictitious suppliers are typically created, invoiced and paid in
               a short burst before anyone reviews the master data.
   Anchor    : first ap_checks_all.check_date for the supplier
   Binds     : start_date, end_date, new_vendor_days, excluded_vendor_types
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           TO_NUMBER(:new_vendor_days)                                   AS max_days,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
),
new_sup AS (
    SELECT v.vendor_id
    FROM   ap_suppliers v
    CROSS  JOIN p
    WHERE  v.creation_date >= p.d_start - p.max_days - 1
    AND    v.creation_date <  p.d_end_excl
    AND    INSTR(p.excl_types,
                 ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
),
first_pay AS (
    SELECT c.vendor_id,
           MIN(TRUNC(c.check_date)) AS first_payment_date
    FROM   ap_checks_all c
    WHERE  c.void_date IS NULL
    AND    c.vendor_id IN (SELECT vendor_id FROM new_sup)
    GROUP  BY c.vendor_id
),
period_pay AS (
    SELECT c.vendor_id,
           COUNT(*)                          AS payment_count,
           SUM(NVL(c.base_amount, c.amount)) AS paid_kes,
           MAX(fu.user_name)                 AS payment_created_by
    FROM   ap_checks_all c
    CROSS  JOIN p
    LEFT   JOIN fnd_user fu ON fu.user_id = c.created_by
    WHERE  c.void_date IS NULL
    AND    c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.vendor_id IN (SELECT vendor_id FROM new_sup)
    GROUP  BY c.vendor_id
)
SELECT v.vendor_name                                                 AS vendor_name,
       v.segment1                                                    AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')                      AS vendor_type,
       TRUNC(v.creation_date)                                        AS supplier_created_on,
       fc.user_name                                                  AS supplier_created_by,
       fp.first_payment_date                                         AS first_payment_date,
       fp.first_payment_date - TRUNC(v.creation_date)                AS days_created_to_paid,
       pp.payment_count                                              AS payments_in_period,
       pp.payment_created_by                                         AS payment_created_by,
       CASE WHEN EXISTS (SELECT 1
                         FROM   ap_invoices_all i
                         WHERE  i.vendor_id  = v.vendor_id
                         AND    i.created_by = v.created_by)
            THEN 'Y' ELSE 'N' END                                    AS creator_also_keyed_invoice,
       NVL(pp.paid_kes, 0)                                           AS risk_amount_kes,
       v.vendor_id                                                   AS vendor_id
FROM   first_pay fp
CROSS  JOIN p
JOIN   ap_suppliers v       ON v.vendor_id  = fp.vendor_id
LEFT   JOIN period_pay pp   ON pp.vendor_id = fp.vendor_id
LEFT   JOIN fnd_user fc     ON fc.user_id   = v.created_by
WHERE  fp.first_payment_date >= p.d_start
AND    fp.first_payment_date <  p.d_end_excl
AND    fp.first_payment_date - TRUNC(v.creation_date) <= p.max_days
ORDER  BY risk_amount_kes DESC;
