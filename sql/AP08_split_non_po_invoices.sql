/* ============================================================================
   AP08  Split non-PO invoices below an approval limit
   ----------------------------------------------------------------------------
   Finds     : Two or more non-PO invoices for the same supplier, keyed by the
               same user on the same day, each below an approval limit but
               together at or above it.
   Why       : Same DOA-avoidance pattern as AP07, on the non-PO route where
               invoice approval is the only control.
   Fixes     : Correct split logic (parts below, total at/above the limit) and
               KES limits instead of the 4,500-5,000 USD template band.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, invoice_approval_limits (comma list, KES),
               excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
),
tiers AS (
    -- one row per approval limit in the comma list
    SELECT TO_NUMBER(TRIM(REGEXP_SUBSTR(:invoice_approval_limits, '[^,]+', 1, LEVEL))) AS limit_kes
    FROM   dual
    CONNECT BY REGEXP_SUBSTR(:invoice_approval_limits, '[^,]+', 1, LEVEL) IS NOT NULL
),
inv AS (
    SELECT i.invoice_id,
           i.invoice_num,
           i.vendor_id,
           i.created_by,
           TRUNC(i.creation_date)               AS entry_day,
           NVL(i.base_amount, i.invoice_amount) AS amount_kes
    FROM   ap_invoices_all i
    CROSS  JOIN p
    JOIN   ap_suppliers v ON v.vendor_id = i.vendor_id
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
    AND    i.invoice_amount > 0
    AND    i.po_header_id IS NULL
    AND    NOT EXISTS (SELECT 1
                       FROM   ap_invoice_lines_all l
                       WHERE  l.invoice_id = i.invoice_id
                       AND    l.po_header_id IS NOT NULL)
    AND    INSTR(p.excl_types,
                 ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
),
grp AS (
    SELECT inv.vendor_id,
           inv.created_by,
           inv.entry_day,
           t.limit_kes,
           COUNT(*)                                                          AS invoice_count,
           SUM(inv.amount_kes)                                               AS combined_kes,
           MAX(inv.amount_kes)                                               AS largest_invoice_kes,
           LISTAGG(inv.invoice_num, ', ') WITHIN GROUP (ORDER BY inv.invoice_num) AS invoice_numbers
    FROM   inv
    JOIN   tiers t ON inv.amount_kes < t.limit_kes
    WHERE  t.limit_kes > 0
    GROUP  BY inv.vendor_id, inv.created_by, inv.entry_day, t.limit_kes
    HAVING COUNT(*) >= 2
    AND    SUM(inv.amount_kes) >= t.limit_kes
),
ranked AS (
    SELECT g.vendor_id, g.created_by, g.entry_day, g.limit_kes, g.invoice_count,
           g.combined_kes, g.largest_invoice_kes, g.invoice_numbers,
           ROW_NUMBER() OVER (PARTITION BY g.vendor_id, g.created_by, g.entry_day
                              ORDER BY g.limit_kes DESC) AS rn
    FROM   grp g
)
SELECT v.vendor_name                              AS vendor_name,
       v.segment1                                 AS vendor_number,
       fu.user_name                               AS entered_by,
       r.entry_day                                AS entry_date,
       r.limit_kes                                AS approval_limit_kes,
       r.invoice_count                            AS invoice_count,
       r.invoice_numbers                          AS invoice_numbers,
       r.largest_invoice_kes                      AS largest_invoice_kes,
       r.combined_kes                             AS combined_value_kes,
       r.combined_kes - r.limit_kes               AS amount_above_limit_kes,
       r.combined_kes                             AS risk_amount_kes,
       r.vendor_id                                AS vendor_id,
       r.created_by                               AS entered_by_user_id
FROM   ranked r
JOIN   ap_suppliers v ON v.vendor_id = r.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id = r.created_by
WHERE  r.rn = 1
ORDER  BY risk_amount_kes DESC;
