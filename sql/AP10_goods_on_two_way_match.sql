/* ============================================================================
   AP10  PO lines paid without any receipt requirement (2-way match), with a
         goods / service classification
   ----------------------------------------------------------------------------
   Finds     : PO shipments (standard POs and blanket releases) invoiced in the
               period whose receipt-required flag is OFF, so Oracle pays on PO
               vs invoice alone and never asks for a GRN. Each line is
               classified so goods can be separated from services.
   Why       : Services are often legitimately 2-way. Goods should not be: a
               goods line set to 2-way is a control-design gap that lets goods
               be paid with no GRN and no hold.
   the ERP environment note : Every the ERP environment line type has a GOODS purchase basis, including the
               "Service Items" type requisitioners pick for services (1,920 PR
               lines in 12 months), so purchase basis cannot separate them but
               the line type NAME can. GOODS_OR_SERVICE, in this order:
                 Goods - stock item                 inventory destination or stock item
                 Service - line type                line type in service_line_types
                 Likely service - keyword           service word in category/description
                 Goods - non-stock item             other catalogue item
                 Goods line type - description only free text on a Goods line type
               Includes shipments flagged inspection-required without receipt-
               required (1,557 in 12 months): only the 4-way QUALITY check
               applies to those, and the ERP environment quick-releases QUALITY holds.
   Anchor    : invoices entered (creation_date) in the period
   Binds     : start_date, end_date, service_keywords, service_line_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           ',' || UPPER(REPLACE(:service_line_types, ' ', '')) || ',' AS svc_types
    FROM   dual
),
kw AS (
    SELECT TRIM(UPPER(REGEXP_SUBSTR(:service_keywords, '[^,]+', 1, LEVEL))) AS word
    FROM   dual
    CONNECT BY REGEXP_SUBSTR(:service_keywords, '[^,]+', 1, LEVEL) IS NOT NULL
),
bl AS (
    SELECT l.po_line_location_id,
           i.invoice_id,
           i.invoice_num,
           SUM(NVL(l.base_amount, l.amount)) AS amount_kes
    FROM   ap_invoice_lines_all l
    JOIN   ap_invoices_all i ON i.invoice_id = l.invoice_id
    CROSS  JOIN p
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    l.po_line_location_id IS NOT NULL
    AND    l.line_type_lookup_code = 'ITEM'
    AND    NVL(l.discarded_flag, 'N') = 'N'
    GROUP  BY l.po_line_location_id, i.invoice_id, i.invoice_num
),
billed AS (
    SELECT bl.po_line_location_id,
           COUNT(*)                                                         AS invoice_count,
           SUM(bl.amount_kes)                                               AS invoiced_kes,
           LISTAGG(bl.invoice_num, ', ') WITHIN GROUP (ORDER BY bl.invoice_num) AS invoice_numbers
    FROM   bl
    GROUP  BY bl.po_line_location_id
),
shp AS (
    SELECT b.po_line_location_id,
           b.invoice_count,
           b.invoiced_kes,
           b.invoice_numbers,
           (SELECT MAX(pd.destination_type_code)
            FROM   po_distributions_all pd
            WHERE  pd.line_location_id = b.po_line_location_id) AS destination
    FROM   billed b
    JOIN   po_line_locations_all ll ON ll.line_location_id = b.po_line_location_id
    WHERE  NVL(ll.receipt_required_flag, 'N') = 'N'
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       ph.segment1 || CASE WHEN ll.po_release_id IS NOT NULL
                           THEN '-' || r.release_num END     AS po_number,
       CASE WHEN ll.po_release_id IS NOT NULL
            THEN INITCAP(ph.type_lookup_code) || ' release'
            ELSE INITCAP(ph.type_lookup_code) || ' PO' END   AS po_type,
       pl.line_num                                           AS po_line_num,
       ll.shipment_num                                       AS shipment_num,
       plt.line_type                                         AS line_type,
       NVL(msi.segment1, '(description only)')               AS item_code,
       pl.item_description                                   AS item_description,
       mc.concatenated_segments                              AS po_category,
       s.destination                                         AS destination,
       CASE WHEN s.destination = 'INVENTORY' OR msi.stock_enabled_flag = 'Y'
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
            ELSE 'Goods line type - description only' END                          AS goods_or_service,
       CASE WHEN NVL(ll.inspection_required_flag, 'N') = 'Y'
            THEN 'Inspection flag only (no receipt required)'
            ELSE '2-way' END                                 AS match_level,
       DECODE(ll.match_option, 'P', 'PO', 'R', 'Receipt', ll.match_option) AS invoice_match_option,
       fp.user_name                                          AS po_created_by,
       TRUNC(ph.creation_date)                               AS po_created_on,
       s.invoice_count                                       AS invoice_count,
       s.invoice_numbers                                     AS invoice_numbers,
       s.invoiced_kes                                        AS invoiced_in_period_kes,
       s.invoiced_kes                                        AS risk_amount_kes,
       ll.line_location_id                                   AS line_location_id
FROM   shp s
CROSS  JOIN p
JOIN   po_line_locations_all ll ON ll.line_location_id = s.po_line_location_id
JOIN   po_lines_all pl          ON pl.po_line_id       = ll.po_line_id
JOIN   po_line_types plt        ON plt.line_type_id    = pl.line_type_id
JOIN   po_headers_all ph        ON ph.po_header_id     = ll.po_header_id
LEFT   JOIN po_releases_all r      ON r.po_release_id       = ll.po_release_id
LEFT   JOIN mtl_system_items_b msi ON msi.inventory_item_id = pl.item_id
                                  AND msi.organization_id   = ll.ship_to_organization_id
LEFT   JOIN mtl_categories_kfv mc  ON mc.category_id        = pl.category_id
JOIN   ap_suppliers v           ON v.vendor_id         = ph.vendor_id
LEFT   JOIN fnd_user fp         ON fp.user_id          = ph.created_by
ORDER  BY risk_amount_kes DESC;
