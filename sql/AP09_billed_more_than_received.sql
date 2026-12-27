/* ============================================================================
   AP09  Invoiced but not (fully) received - "invoice without GRN"
   ----------------------------------------------------------------------------
   Finds     : PO shipments (standard POs and blanket releases) invoiced in the
               period that were set up to need a receipt - receipt required
               and/or inspection required - where quantity billed exceeds the
               quantity RECEIVED beyond the tolerance (amount billed vs amount
               received for amount-based lines). Includes shipments with
               nothing received at all.
   Why       : Paying for goods or services the company has not received.
               Goods vs services does not matter here: the PO itself said a
               GRN was needed, so billing ahead of the GRN is an exception.
   the ERP environment note : 80% of goods shipments are flagged inspection-required (4-way),
               but acceptance is not recorded in Oracle, so every invoice stops
               on the QUALITY hold and AP quick-releases it (~700 a month,
               12-month diagnostics). Comparing with ACCEPTED quantity would
               therefore flag almost every invoice; this test compares with
               RECEIVED quantity - the real exposure behind those releases.
               ACCEPTED is shown for information.
   Columns   : GOODS_OR_SERVICE, in this order: stock item or inventory
               destination = goods; line type in service_line_types ("Service
               Items" - the ERP environment's PR/PO service line type, set up with a Goods
               purchase basis) = service; service words in category/description
               (service_keywords) = likely service; other catalogue items =
               goods; else a Goods line type with a free-text description.
   Fixes     : Replaces every "invoice without GRN" query that used
               ap_invoice_lines_all.rcv_transaction_id IS NULL (only filled for
               receipt-matched invoices, so it listed false positives).
   Anchor    : invoices entered (creation_date) in the period on the shipment
   Binds     : start_date, end_date, qty_tolerance_pct, service_keywords,
               service_line_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           ',' || UPPER(REPLACE(:service_line_types, ' ', '')) || ',' AS svc_types,
           TO_NUMBER(:qty_tolerance_pct) / 100    AS tol
    FROM   dual
),
kw AS (
    SELECT TRIM(UPPER(REGEXP_SUBSTR(:service_keywords, '[^,]+', 1, LEVEL))) AS word
    FROM   dual
    CONNECT BY REGEXP_SUBSTR(:service_keywords, '[^,]+', 1, LEVEL) IS NOT NULL
),
shp AS (
    SELECT DISTINCT l.po_line_location_id
    FROM   ap_invoice_lines_all l
    JOIN   ap_invoices_all i ON i.invoice_id = l.invoice_id
    CROSS  JOIN p
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    l.po_line_location_id IS NOT NULL
    AND    NVL(l.discarded_flag, 'N') = 'N'
),
inv_list AS (
    SELECT z.po_line_location_id,
           COUNT(*)                                                       AS invoice_count,
           LISTAGG(z.invoice_num, ', ') WITHIN GROUP (ORDER BY z.invoice_num) AS invoice_numbers,
           MAX(CASE WHEN z.payment_status_flag IN ('Y', 'P') THEN 'Y' ELSE 'N' END) AS any_invoice_paid
    FROM  (SELECT DISTINCT l.po_line_location_id, i.invoice_num, i.payment_status_flag
           FROM   ap_invoice_lines_all l
           JOIN   ap_invoices_all i ON i.invoice_id = l.invoice_id
           WHERE  l.po_line_location_id IN (SELECT po_line_location_id FROM shp)
           AND    i.cancelled_date IS NULL
           AND    NVL(l.discarded_flag, 'N') = 'N') z
    GROUP  BY z.po_line_location_id
),
calc AS (
    SELECT ll.line_location_id,
           ll.po_header_id,
           ll.po_line_id,
           ll.po_release_id,
           ll.shipment_num,
           ll.ship_to_organization_id,
           NVL(ll.matching_basis, 'QUANTITY')                       AS matching_basis,
           NVL(ll.receipt_required_flag, 'N')                       AS receipt_required,
           NVL(ll.inspection_required_flag, 'N')                    AS inspection_required,
           ll.price_override,
           NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)      AS qty_ordered,
           NVL(ll.quantity_received, 0)                             AS qty_received,
           NVL(ll.quantity_accepted, 0)                             AS qty_accepted,
           NVL(ll.quantity_billed, 0)                               AS qty_billed,
           NVL(ll.amount_received, 0)                               AS amount_received,
           NVL(ll.amount_billed, 0)                                 AS amount_billed,
           (SELECT MAX(pd.destination_type_code)
            FROM   po_distributions_all pd
            WHERE  pd.line_location_id = ll.line_location_id)       AS destination
    FROM   po_line_locations_all ll
    WHERE  ll.line_location_id IN (SELECT po_line_location_id FROM shp)
    AND   (NVL(ll.receipt_required_flag, 'N') = 'Y' OR NVL(ll.inspection_required_flag, 'N') = 'Y')
)
SELECT v.vendor_name                                              AS vendor_name,
       v.segment1                                                 AS vendor_number,
       ph.segment1 || CASE WHEN c.po_release_id IS NOT NULL
                           THEN '-' || r.release_num END          AS po_number,
       CASE WHEN c.po_release_id IS NOT NULL
            THEN INITCAP(ph.type_lookup_code) || ' release'
            ELSE INITCAP(ph.type_lookup_code) || ' PO' END        AS po_type,
       pl.line_num                                                AS po_line_num,
       c.shipment_num                                             AS shipment_num,
       plt.line_type                                              AS line_type,
       NVL(msi.segment1, '(description only)')                    AS item_code,
       pl.item_description                                        AS item_description,
       mc.concatenated_segments                                   AS po_category,
       c.destination                                              AS destination,
       CASE WHEN c.destination = 'INVENTORY' OR msi.stock_enabled_flag = 'Y'
                 THEN 'Goods - stock item'
            WHEN INSTR(p.svc_types, ',' || UPPER(REPLACE(plt.line_type, ' ', '')) || ',') > 0
                 THEN 'Service - line type'
            WHEN EXISTS (SELECT 1 FROM kw
                         WHERE kw.word IS NOT NULL
                         AND   INSTR(UPPER(NVL(mc.concatenated_segments, '') || ' ' ||
                                           NVL(pl.item_description, '')), kw.word) > 0)
                 THEN 'Likely service - keyword'
            WHEN pl.item_id IS NOT NULL
                 THEN 'Goods - non-stock item'
            ELSE 'Goods line type - description only' END                               AS goods_or_service,
       c.matching_basis                                           AS matching_basis,
       CASE WHEN c.receipt_required = 'Y' AND c.inspection_required = 'Y' THEN '4-way'
            WHEN c.receipt_required = 'Y'                                  THEN '3-way'
            ELSE 'Inspection flag only' END                       AS match_level,
       c.qty_ordered                                              AS qty_ordered,
       c.qty_received                                             AS qty_received,
       c.qty_accepted                                             AS qty_accepted,
       c.qty_billed                                               AS qty_billed,
       ph.currency_code                                           AS currency,
       c.price_override                                           AS po_unit_price,
       CASE WHEN (c.matching_basis = 'AMOUNT' AND c.amount_received = 0)
              OR (c.matching_basis <> 'AMOUNT' AND c.qty_received = 0)
            THEN 'Nothing received' ELSE 'Partly received' END    AS receipt_status,
       il.invoice_count                                           AS invoice_count,
       il.invoice_numbers                                         AS invoice_numbers,
       il.any_invoice_paid                                        AS any_invoice_paid,
       CASE WHEN EXISTS (SELECT 1
                         FROM   ap_holds_all h
                         WHERE  h.line_location_id = c.line_location_id
                         AND    h.release_lookup_code IS NULL)
            THEN 'Y' ELSE 'N' END                                 AS open_matching_hold,
       CASE WHEN c.matching_basis = 'AMOUNT'
            THEN c.amount_billed - c.amount_received
            ELSE (c.qty_billed - c.qty_received) * c.price_override
       END * NVL(ph.rate, 1)                                      AS risk_amount_kes,
       c.line_location_id                                         AS line_location_id
FROM   calc c
CROSS  JOIN p
JOIN   po_headers_all ph ON ph.po_header_id = c.po_header_id
JOIN   po_lines_all pl   ON pl.po_line_id   = c.po_line_id
JOIN   po_line_types plt ON plt.line_type_id = pl.line_type_id
LEFT   JOIN po_releases_all r          ON r.po_release_id       = c.po_release_id
LEFT   JOIN mtl_system_items_b msi     ON msi.inventory_item_id = pl.item_id
                                      AND msi.organization_id   = c.ship_to_organization_id
LEFT   JOIN mtl_categories_kfv mc      ON mc.category_id        = pl.category_id
JOIN   ap_suppliers v    ON v.vendor_id     = ph.vendor_id
LEFT   JOIN inv_list il  ON il.po_line_location_id = c.line_location_id
WHERE  (c.matching_basis =  'AMOUNT' AND c.amount_billed > c.amount_received * (1 + p.tol))
OR     (c.matching_basis <> 'AMOUNT' AND c.qty_billed    > c.qty_received    * (1 + p.tol))
ORDER  BY risk_amount_kes DESC;
