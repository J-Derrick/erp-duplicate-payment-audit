/* ============================================================================
   AP11  Invoice unit price above PO price beyond tolerance
   ----------------------------------------------------------------------------
   Finds     : PO-matched invoice lines entered in the period where the invoiced
               unit price exceeds the PO shipment price by more than the
               tolerance. Shows the excess in KES, any UOM mismatch, and what
               happened to Oracle's PRICE hold.
   Why       : Overbilling. A released PRICE hold, or no hold at all, means the
               excess went through.
   Fixes     : 1) Compares with the shipment price (price_override), which is the
                  price Oracle matches against, not po_lines_all.unit_price.
               2) Applies a % tolerance instead of flagging every rounding cent.
               3) Only compares like-for-like currency.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, price_tolerance_pct (whole number, e.g. 2)
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:price_tolerance_pct) / 100  AS tol
    FROM   dual
),
x AS (
    SELECT i.invoice_id,
           i.invoice_num,
           i.invoice_date,
           i.creation_date,
           i.created_by,
           i.vendor_id,
           i.invoice_currency_code,
           NVL(i.exchange_rate, 1)        AS xrate,
           i.payment_status_flag,
           l.line_number,
           l.quantity_invoiced,
           l.unit_price                   AS inv_unit_price,
           l.unit_meas_lookup_code        AS inv_uom,
           ll.line_location_id,
           ll.price_override              AS po_unit_price,
           ph.segment1 || CASE WHEN ll.po_release_id IS NOT NULL
                               THEN '-' || (SELECT r.release_num FROM po_releases_all r
                                            WHERE  r.po_release_id = ll.po_release_id) END AS po_number,
           pl.line_num                    AS po_line_num,
           pl.item_description,
           pl.unit_meas_lookup_code       AS po_uom
    FROM   ap_invoices_all i
    CROSS  JOIN p
    JOIN   ap_invoice_lines_all l   ON l.invoice_id        = i.invoice_id
    JOIN   po_line_locations_all ll ON ll.line_location_id = l.po_line_location_id
    JOIN   po_lines_all pl          ON pl.po_line_id       = ll.po_line_id
    JOIN   po_headers_all ph        ON ph.po_header_id     = ll.po_header_id
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    l.line_type_lookup_code = 'ITEM'
    AND    NVL(l.discarded_flag, 'N') = 'N'
    AND    NVL(l.quantity_invoiced, 0) > 0
    AND    l.unit_price IS NOT NULL
    AND    ll.price_override > 0
    AND    i.invoice_currency_code = ph.currency_code
    AND    l.unit_price > ll.price_override * (1 + p.tol)
)
SELECT v.vendor_name                                                  AS vendor_name,
       v.segment1                                                     AS vendor_number,
       x.invoice_num                                                  AS invoice_num,
       x.line_number                                                  AS invoice_line_number,
       x.invoice_date                                                 AS invoice_date,
       TRUNC(x.creation_date)                                         AS entered_on,
       fu.user_name                                                   AS entered_by,
       x.po_number                                                    AS po_number,
       x.po_line_num                                                  AS po_line_num,
       x.item_description                                             AS item_description,
       x.invoice_currency_code                                        AS currency,
       x.quantity_invoiced                                            AS qty_invoiced,
       x.po_unit_price                                                AS po_unit_price,
       x.inv_unit_price                                               AS invoice_unit_price,
       ROUND((x.inv_unit_price / x.po_unit_price - 1) * 100, 2)       AS price_variance_pct,
       CASE WHEN NVL(x.inv_uom, '#') <> NVL(x.po_uom, '#')
            THEN 'Y' ELSE 'N' END                                     AS uom_mismatch,
       CASE WHEN EXISTS (SELECT 1 FROM ap_holds_all h
                         WHERE  h.invoice_id       = x.invoice_id
                         AND    h.line_location_id = x.line_location_id
                         AND    h.hold_lookup_code = 'PRICE'
                         AND    h.release_lookup_code IS NULL)
                 THEN 'Open PRICE hold'
            WHEN EXISTS (SELECT 1 FROM ap_holds_all h
                         WHERE  h.invoice_id       = x.invoice_id
                         AND    h.line_location_id = x.line_location_id
                         AND    h.hold_lookup_code = 'PRICE')
                 THEN 'PRICE hold released'
            ELSE 'No PRICE hold recorded' END                         AS price_hold_status,
       DECODE(x.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', x.payment_status_flag)                   AS payment_status,
       (x.inv_unit_price - x.po_unit_price) * x.quantity_invoiced * x.xrate AS risk_amount_kes,
       x.invoice_id                                                   AS invoice_id,
       x.line_location_id                                             AS line_location_id
FROM   x
JOIN   ap_suppliers v  ON v.vendor_id = x.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id = x.created_by
ORDER  BY risk_amount_kes DESC;
