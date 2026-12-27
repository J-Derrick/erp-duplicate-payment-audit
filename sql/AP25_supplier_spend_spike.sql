/* ============================================================================
   AP25  Supplier invoice volume spike against its own history
   ----------------------------------------------------------------------------
   Finds     : Suppliers whose invoices entered in the period are at least
               spike_multiple times what their trailing baseline (default 6
               months) predicts for a period of the same length, and at or
               above the minimum amount. Suppliers with no baseline spend are
               listed too. Works for monthly and daily runs because the
               baseline is scaled to the number of days in the period.
   Why       : A sudden burst of billing from one supplier is where padding,
               duplicate billing and collusion show up first.
   Replaces  : the 7-day "3 or more invoices" cluster query, which flags every
               high-volume supplier every week (raw materials, transport) and
               excluded KRA by exact name instead of by supplier type.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, spike_baseline_months, spike_multiple,
               spike_min_amount, excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                                         AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                                     AS d_end_excl,
           ADD_MONTHS(TO_DATE(:start_date, 'YYYY-MM-DD'), -TO_NUMBER(:spike_baseline_months)) AS d_base_start,
           TO_NUMBER(:spike_multiple)                                                 AS mult,
           TO_NUMBER(:spike_min_amount)                                               AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ','              AS excl_types
    FROM   dual
),
cur AS (
    SELECT i.vendor_id,
           COUNT(*)                                  AS invoice_count,
           SUM(NVL(i.base_amount, i.invoice_amount)) AS spend_kes
    FROM   ap_invoices_all i
    CROSS  JOIN p
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
    GROUP  BY i.vendor_id
),
base AS (
    SELECT i.vendor_id,
           COUNT(*)                                  AS invoice_count,
           SUM(NVL(i.base_amount, i.invoice_amount)) AS spend_kes
    FROM   ap_invoices_all i
    CROSS  JOIN p
    WHERE  i.creation_date >= p.d_base_start
    AND    i.creation_date <  p.d_start
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
    AND    i.vendor_id IN (SELECT vendor_id FROM cur)
    GROUP  BY i.vendor_id
),
cmp AS (
    SELECT c.vendor_id,
           c.invoice_count,
           c.spend_kes,
           NVL(b.invoice_count, 0)                                         AS base_invoice_count,
           NVL(b.spend_kes, 0)                                             AS base_spend_kes,
           NVL(b.spend_kes, 0) * (p.d_end_excl - p.d_start)
                               / (p.d_start - p.d_base_start)              AS expected_kes
    FROM   cur c
    CROSS  JOIN p
    LEFT   JOIN base b ON b.vendor_id = c.vendor_id
)
SELECT v.vendor_name                                                    AS vendor_name,
       v.segment1                                                       AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')                         AS vendor_type,
       TRUNC(v.creation_date)                                           AS supplier_created_on,
       x.invoice_count                                                  AS invoices_in_period,
       x.spend_kes                                                      AS spend_in_period_kes,
       x.base_invoice_count                                             AS baseline_invoices,
       x.base_spend_kes                                                 AS baseline_spend_kes,
       ROUND(x.expected_kes, 2)                                         AS expected_spend_kes,
       ROUND(x.spend_kes / NULLIF(x.expected_kes, 0), 2)                AS spike_ratio,
       CASE WHEN x.base_spend_kes <= 0
            THEN 'No spend in baseline window'
            ELSE 'Spend ' || TO_CHAR(ROUND(x.spend_kes / x.expected_kes, 1)) || 'x baseline'
       END                                                              AS exception_reason,
       x.spend_kes - GREATEST(x.expected_kes, 0)                        AS risk_amount_kes,
       x.vendor_id                                                      AS vendor_id
FROM   cmp x
CROSS  JOIN p
JOIN   ap_suppliers v ON v.vendor_id = x.vendor_id
WHERE  x.spend_kes >= p.min_amount
AND   (x.base_spend_kes <= 0 OR x.spend_kes >= p.mult * x.expected_kes)
AND    INSTR(p.excl_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;
