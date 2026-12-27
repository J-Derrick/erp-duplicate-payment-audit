/* ============================================================================
   AP05  Invoice dated before the purchase order (retrospective PO)
   ----------------------------------------------------------------------------
   Finds     : PO-matched invoices entered in the period whose supplier invoice
               date is earlier than the date the PO (or blanket release) was
               created in Oracle.
   Why       : Goods/services were ordered informally and the PO raised after
               the fact to get the invoice paid - approval becomes a formality.
   Fixes     : The old query joined on ap_invoices_all.po_header_id, which R12
               leaves blank for most PO-matched invoices (matching is at line
               level), so it missed the majority of cases. Blanket releases are
               compared with the release date, not the agreement date.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, retro_po_min_days
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:retro_po_min_days)          AS min_days
    FROM   dual
),
lines AS (
    SELECT l.invoice_id,
           l.po_header_id,
           l.po_release_id,
           SUM(NVL(l.base_amount, l.amount)) AS matched_amount_kes
    FROM   ap_invoices_all i
    CROSS  JOIN p
    JOIN   ap_invoice_lines_all l ON l.invoice_id = i.invoice_id
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
    AND    l.po_header_id IS NOT NULL
    AND    l.line_type_lookup_code = 'ITEM'
    AND    NVL(l.discarded_flag, 'N') = 'N'
    GROUP  BY l.invoice_id, l.po_header_id, l.po_release_id
)
SELECT v.vendor_name                                            AS vendor_name,
       v.segment1                                               AS vendor_number,
       i.invoice_num                                            AS invoice_num,
       i.invoice_date                                           AS invoice_date,
       TRUNC(i.creation_date)                                   AS entered_on,
       fu.user_name                                             AS entered_by,
       h.segment1                                               AS po_number,
       r.release_num                                            AS release_num,
       TRUNC(COALESCE(r.creation_date, h.creation_date))        AS po_created_on,
       TRUNC(COALESCE(r.approved_date, h.approved_date))        AS po_approved_on,
       fp.user_name                                             AS po_created_by,
       (SELECT MAX(pp.full_name)
        FROM   per_all_people_f pp
        WHERE  pp.person_id = h.agent_id)                       AS buyer,
       TRUNC(COALESCE(r.creation_date, h.creation_date)) - i.invoice_date
                                                                AS days_invoice_before_po,
       i.invoice_currency_code                                  AS currency,
       i.invoice_amount                                         AS invoice_amount,
       x.matched_amount_kes                                     AS matched_amount_kes,
       DECODE(i.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', i.payment_status_flag)             AS payment_status,
       x.matched_amount_kes                                     AS risk_amount_kes,
       i.invoice_id                                             AS invoice_id,
       h.po_header_id                                           AS po_header_id,
       NVL(x.po_release_id, 0)                                  AS po_release_id
FROM   lines x
CROSS  JOIN p
JOIN   ap_invoices_all i ON i.invoice_id   = x.invoice_id
JOIN   po_headers_all h  ON h.po_header_id = x.po_header_id
LEFT   JOIN po_releases_all r ON r.po_release_id = x.po_release_id
JOIN   ap_suppliers v    ON v.vendor_id    = i.vendor_id
LEFT   JOIN fnd_user fu  ON fu.user_id     = i.created_by
LEFT   JOIN fnd_user fp  ON fp.user_id     = COALESCE(r.created_by, h.created_by)
WHERE  TRUNC(COALESCE(r.creation_date, h.creation_date)) - i.invoice_date >= p.min_days
ORDER  BY risk_amount_kes DESC;
