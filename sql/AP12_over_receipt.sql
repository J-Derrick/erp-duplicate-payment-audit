/* ============================================================================
   AP12  Received more than ordered (over-receipt)
   ----------------------------------------------------------------------------
   Finds     : Quantity-based PO shipments with a RECEIVE transaction in the
               period whose cumulative quantity received exceeds the ordered
               quantity (net of cancellations) beyond the tolerance.
   Why       : Over-receipt inflates what can later be billed and paid, and is a
               common way to absorb un-ordered deliveries without a new PO.
   Fixes     : Replaces the "Rcv Qty > PO Qty" column in the old Variance
               Drill-Down, which used RECEIVE rows only (ignoring returns and
               corrections) and repeated per invoice line.
   Anchor    : rcv_transactions.transaction_date (receipts in the period)
   Binds     : start_date, end_date, over_receipt_tolerance_pct
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')        AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1    AS d_end_excl,
           TO_NUMBER(:over_receipt_tolerance_pct) / 100 AS tol
    FROM   dual
),
rcv AS (
    SELECT z.po_line_location_id,
           COUNT(*)                                                       AS receipt_count,
           LISTAGG(z.receipt_num, ', ') WITHIN GROUP (ORDER BY z.receipt_num) AS receipt_numbers,
           MAX(z.receipt_day)                                             AS last_receipt_date,
           MAX(z.received_by)                                             AS received_by
    FROM  (SELECT DISTINCT rt.po_line_location_id,
                  rsh.receipt_num,
                  TRUNC(rt.transaction_date) AS receipt_day,
                  fu.user_name               AS received_by
           FROM   rcv_transactions rt
           CROSS  JOIN p
           JOIN   rcv_shipment_headers rsh ON rsh.shipment_header_id = rt.shipment_header_id
           LEFT   JOIN fnd_user fu         ON fu.user_id            = rt.created_by
           WHERE  rt.transaction_type = 'RECEIVE'
           AND    rt.po_line_location_id IS NOT NULL
           AND    rt.transaction_date >= p.d_start
           AND    rt.transaction_date <  p.d_end_excl) z
    GROUP  BY z.po_line_location_id
)
SELECT v.vendor_name                                                AS vendor_name,
       v.segment1                                                   AS vendor_number,
       ph.segment1 || CASE WHEN ll.po_release_id IS NOT NULL
                           THEN '-' || (SELECT r.release_num FROM po_releases_all r
                                        WHERE  r.po_release_id = ll.po_release_id) END AS po_number,
       pl.line_num                                                  AS po_line_num,
       ll.shipment_num                                              AS shipment_num,
       pl.item_description                                          AS item_description,
       pl.unit_meas_lookup_code                                     AS uom,
       NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)         AS qty_ordered,
       NVL(ll.quantity_received, 0)                                 AS qty_received,
       NVL(ll.quantity_billed, 0)                                   AS qty_billed,
       ROUND((NVL(ll.quantity_received, 0)
              / NULLIF(NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0), 0) - 1) * 100, 2)
                                                                    AS over_receipt_pct,
       r.receipt_numbers                                            AS receipt_numbers,
       r.last_receipt_date                                          AS last_receipt_date,
       r.received_by                                                AS received_by,
       ph.currency_code                                             AS currency,
       ll.price_override                                            AS po_unit_price,
       (NVL(ll.quantity_received, 0) - (NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)))
         * ll.price_override * NVL(ph.rate, 1)                      AS risk_amount_kes,
       ll.line_location_id                                          AS line_location_id
FROM   rcv r
CROSS  JOIN p
JOIN   po_line_locations_all ll ON ll.line_location_id = r.po_line_location_id
JOIN   po_lines_all pl          ON pl.po_line_id       = ll.po_line_id
JOIN   po_headers_all ph        ON ph.po_header_id     = ll.po_header_id
JOIN   ap_suppliers v           ON v.vendor_id         = ph.vendor_id
WHERE  NVL(ll.matching_basis, 'QUANTITY') = 'QUANTITY'
AND    NVL(ll.quantity_received, 0)
         > (NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)) * (1 + p.tol)
ORDER  BY risk_amount_kes DESC;
