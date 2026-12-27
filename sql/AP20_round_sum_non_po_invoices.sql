/* ============================================================================
   AP20  Round-sum non-PO invoices
   ----------------------------------------------------------------------------
   Finds     : Non-PO invoices entered in the period, at or above the amount
               threshold, whose amount is an exact multiple of the rounding unit
               (default KES 10,000).
   Why       : Genuine supplier invoices rarely land on round figures once VAT
               and unit prices apply; round sums are typical of estimates,
               "facilitation" payments and fabricated invoices. Expect some
               legitimate rent, retainers and deposits - review and tick off.
   Fixes     : The old test mixed round sums with weekend and hour checks in one
               query, used MOD 1,000 (too fine for KES), counted Saturday as a
               non-working day and included PO-matched invoices.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, round_unit, round_min_amount,
               excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           TO_NUMBER(:round_unit)                                        AS round_unit,
           TO_NUMBER(:round_min_amount)                                  AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')              AS vendor_type,
       i.invoice_num                                         AS invoice_num,
       i.invoice_date                                        AS invoice_date,
       TRUNC(i.creation_date)                                AS entered_on,
       fu.user_name                                          AS entered_by,
       i.description                                         AS description,
       i.invoice_currency_code                               AS currency,
       i.invoice_amount                                      AS invoice_amount,
       DECODE(i.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', i.payment_status_flag)          AS payment_status,
       NVL(i.base_amount, i.invoice_amount)                  AS risk_amount_kes,
       i.invoice_id                                          AS invoice_id
FROM   ap_invoices_all i
CROSS  JOIN p
JOIN   ap_suppliers v   ON v.vendor_id = i.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id  = i.created_by
WHERE  i.creation_date >= p.d_start
AND    i.creation_date <  p.d_end_excl
AND    i.cancelled_date IS NULL
AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
AND    i.po_header_id IS NULL
AND    NOT EXISTS (SELECT 1
                   FROM   ap_invoice_lines_all l
                   WHERE  l.invoice_id = i.invoice_id
                   AND    l.po_header_id IS NOT NULL)
AND    NVL(i.base_amount, i.invoice_amount) >= p.min_amount
AND    MOD(i.invoice_amount, p.round_unit) = 0
AND    INSTR(p.excl_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;
