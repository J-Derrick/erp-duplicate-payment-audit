/* ============================================================================
   01  FOLLOW-UP CHECKS (after the 14-Oct-2026 environment checks)
   ----------------------------------------------------------------------------
   Read-only. Run in SQL Developer with F5 ("Run Script"); each query opens its
   own result tab. Post each result (screenshot, or right-click the grid >
   Export > Excel for long ones). Nothing here returns bank account numbers.
     A  What each hold code means
     B  Which supplier sites force a PO / are on hold   (answers: does AP flag non-PO invoices?)
     C  Invoice tolerances                              (why no QTY REC / PRICE holds in 12 months?)
     D  PO shipments by receipt flags, match option, document type, item kind
     E  PO categories with receipt vs no-receipt counts  (goods vs services)
     F  Requisition fields in use                        (where the PR marks goods vs services)
     G  Blanket agreements and releases in use           (do we need blanket-specific tests?)
     H  Purchasing approval limits                       (the DOA bands for AP07)
     I  KRA PIN coverage by field and supplier type
     J  Is AuditTrail actually switched on?
   ============================================================================ */

-- A. Hold codes seen at target ERP and Oracle's description of each
SELECT hold_lookup_code, hold_type, description, user_releaseable_flag
FROM   ap_hold_codes
WHERE  hold_lookup_code IN ('QUALITY', 'VENDOR', 'PO REQUIRED', 'QTY REC', 'QTY ORD', 'PRICE',
                            'AMT REC', 'AMT ORD', 'DIST VARIANCE', 'LINE VARIANCE',
                            'CANT FUNDS CHECK', 'PREPAID AMOUNT')
ORDER  BY hold_lookup_code;

-- B1. Active supplier sites by invoice-hold settings.
--     Hold Unmatched Invoices = Y  -> Oracle puts a PO REQUIRED hold on any invoice without a PO
--     Hold Unvalidated Invoices = Y -> Oracle puts a VENDOR (supplier) hold on every invoice
SELECT NVL(ss.hold_unmatched_invoices_flag, 'N') AS hold_unmatched_invoices,
       NVL(ss.hold_future_payments_flag, 'N')    AS hold_unvalidated_invoices,
       NVL(ss.hold_all_payments_flag, 'N')       AS hold_all_payments,
       COUNT(*)                                  AS active_sites
FROM   ap_supplier_sites_all ss
WHERE  NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
GROUP  BY NVL(ss.hold_unmatched_invoices_flag, 'N'),
          NVL(ss.hold_future_payments_flag, 'N'),
          NVL(ss.hold_all_payments_flag, 'N')
ORDER  BY active_sites DESC;

-- B2. Why sites are on hold (the reasons behind the ~500 VENDOR holds released)
SELECT NVL(ss.hold_reason, '(no reason given)') AS hold_reason, COUNT(*) AS active_sites
FROM   ap_supplier_sites_all ss
WHERE  NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
AND   (NVL(ss.hold_future_payments_flag, 'N') = 'Y' OR NVL(ss.hold_all_payments_flag, 'N') = 'Y')
GROUP  BY NVL(ss.hold_reason, '(no reason given)')
ORDER  BY active_sites DESC;

-- C1. Invoice tolerance templates (all columns). Oracle documents that a percentage
--     tolerance of 0 with its check switched on is treated as UNLIMITED, so no hold
--     is ever placed. Zero QTY REC / PRICE holds in 12 months suggests this.
SELECT * FROM ap_tolerance_templates ORDER BY tolerance_id;

-- C2. Which tolerance template the active supplier sites use
SELECT NVL(t.tolerance_name, '(none assigned)') AS goods_tolerance_template, COUNT(*) AS active_sites
FROM   ap_supplier_sites_all ss
LEFT   JOIN ap_tolerance_templates t ON t.tolerance_id = ss.tolerance_id
WHERE  NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
GROUP  BY NVL(t.tolerance_name, '(none assigned)')
ORDER  BY active_sites DESC;

-- D. PO shipments, last 12 months (replaces section 11 of 00, which split NULL
--    and 'N' into separate rows). Match option R = invoices matched to receipts,
--    which also prevents QTY REC holds.
WITH s AS (
    SELECT NVL(ll.receipt_required_flag, 'N')    AS receipt_required,
           NVL(ll.inspection_required_flag, 'N') AS inspection_required,
           DECODE(ll.match_option, 'P', 'PO', 'R', 'Receipt', NVL(ll.match_option, '(blank)')) AS match_option,
           CASE WHEN ll.po_release_id IS NOT NULL THEN INITCAP(ph.type_lookup_code) || ' release'
                ELSE INITCAP(ph.type_lookup_code) || ' PO' END                                AS po_type,
           CASE WHEN pl.item_id IS NULL           THEN 'Description only'
                WHEN msi.stock_enabled_flag = 'Y' THEN 'Stock item'
                ELSE 'Non-stock item' END                                                    AS item_kind,
           NVL((SELECT MAX(pd.destination_type_code) FROM po_distributions_all pd
                WHERE  pd.line_location_id = ll.line_location_id), '(none)')                 AS destination
    FROM   po_line_locations_all ll
    JOIN   po_lines_all pl   ON pl.po_line_id   = ll.po_line_id
    JOIN   po_headers_all ph ON ph.po_header_id = ll.po_header_id
    LEFT   JOIN mtl_system_items_b msi ON msi.inventory_item_id = pl.item_id
                                      AND msi.organization_id   = ll.ship_to_organization_id
    WHERE  ll.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
    AND    NVL(ll.cancel_flag, 'N') = 'N'
    AND    NVL(ll.shipment_type, 'X') <> 'PRICE BREAK'
)
SELECT receipt_required, inspection_required, match_option, po_type, item_kind, destination,
       COUNT(*) AS shipments
FROM   s
GROUP  BY receipt_required, inspection_required, match_option, po_type, item_kind, destination
ORDER  BY shipments DESC;

-- E. Top 60 PO categories, last 12 months, with receipt-required vs not and two
--    example descriptions. Use it to tune service_keywords in config.py.
SELECT NVL(mc.concatenated_segments, '(no category)')                         AS po_category,
       COUNT(*)                                                               AS shipments,
       SUM(CASE WHEN NVL(ll.receipt_required_flag, 'N') = 'Y' THEN 1 ELSE 0 END) AS receipt_required,
       SUM(CASE WHEN NVL(ll.receipt_required_flag, 'N') = 'N' THEN 1 ELSE 0 END) AS no_receipt_required,
       SUM(CASE WHEN pl.item_id IS NULL THEN 1 ELSE 0 END)                    AS description_only,
       MIN(pl.item_description)                                               AS example_1,
       MAX(pl.item_description)                                               AS example_2
FROM   po_line_locations_all ll
JOIN   po_lines_all pl ON pl.po_line_id = ll.po_line_id
LEFT   JOIN mtl_categories_kfv mc ON mc.category_id = pl.category_id
WHERE  ll.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
AND    NVL(ll.cancel_flag, 'N') = 'N'
AND    NVL(ll.shipment_type, 'X') <> 'PRICE BREAK'
GROUP  BY NVL(mc.concatenated_segments, '(no category)')
ORDER  BY shipments DESC
FETCH  FIRST 60 ROWS ONLY;

-- F1. Requisition lines, last 12 months: line type and destination
SELECT NVL(plt.line_type, '(none)')            AS pr_line_type,
       NVL(prl.destination_type_code, '(none)') AS pr_destination,
       COUNT(*)                                AS pr_lines
FROM   po_requisition_lines_all prl
LEFT   JOIN po_line_types plt ON plt.line_type_id = prl.line_type_id
WHERE  prl.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY NVL(plt.line_type, '(none)'), NVL(prl.destination_type_code, '(none)')
ORDER  BY pr_lines DESC;

-- F2. Which custom (DFF) fields are filled on requisition HEADERS and LINES.
--     A column filled on most rows is likely target ERP own field - e.g. a
--     "Goods / Services" box on the PR screen. Then run F3 for that column.
SELECT 'PR header' AS level_, COUNT(*) AS rows_,
       COUNT(attribute_category) AS context_, COUNT(attribute1) a1, COUNT(attribute2) a2,
       COUNT(attribute3) a3, COUNT(attribute4) a4, COUNT(attribute5) a5, COUNT(attribute6) a6,
       COUNT(attribute7) a7, COUNT(attribute8) a8, COUNT(attribute9) a9, COUNT(attribute10) a10,
       COUNT(attribute11) a11, COUNT(attribute12) a12, COUNT(attribute13) a13,
       COUNT(attribute14) a14, COUNT(attribute15) a15
FROM   po_requisition_headers_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
UNION ALL
SELECT 'PR line', COUNT(*),
       COUNT(attribute_category), COUNT(attribute1), COUNT(attribute2),
       COUNT(attribute3), COUNT(attribute4), COUNT(attribute5), COUNT(attribute6),
       COUNT(attribute7), COUNT(attribute8), COUNT(attribute9), COUNT(attribute10),
       COUNT(attribute11), COUNT(attribute12), COUNT(attribute13),
       COUNT(attribute14), COUNT(attribute15)
FROM   po_requisition_lines_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12);

-- F3. Values in one DFF column (edit attribute1 to the column F2 points to,
--     and _lines_ to _headers_ if it is a header field)
SELECT attribute1 AS value_, COUNT(*) AS rows_
FROM   po_requisition_lines_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY attribute1
ORDER  BY rows_ DESC
FETCH  FIRST 30 ROWS ONLY;

-- G1. Purchasing document types created in the last 12 months
SELECT type_lookup_code AS document_type, COUNT(*) AS documents
FROM   po_headers_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY type_lookup_code
ORDER  BY documents DESC;

-- G2. Releases against blanket/planned agreements in the last 12 months
SELECT COUNT(*) AS releases, COUNT(DISTINCT po_header_id) AS agreements_used
FROM   po_releases_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12);

-- G3. Invoice lines entered in the last 12 months by what they are matched to
SELECT CASE WHEN l.po_release_id IS NOT NULL THEN 'Blanket/planned release'
            WHEN l.po_header_id  IS NOT NULL THEN 'Standard PO'
            ELSE 'No PO' END                       AS matched_to,
       COUNT(DISTINCT l.invoice_id)                AS invoices,
       ROUND(SUM(NVL(l.base_amount, l.amount)))    AS amount_kes
FROM   ap_invoice_lines_all l
JOIN   ap_invoices_all i ON i.invoice_id = l.invoice_id
WHERE  i.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
AND    i.cancelled_date IS NULL
AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
AND    l.line_type_lookup_code = 'ITEM'
GROUP  BY CASE WHEN l.po_release_id IS NOT NULL THEN 'Blanket/planned release'
               WHEN l.po_header_id  IS NOT NULL THEN 'Standard PO'
               ELSE 'No PO' END
ORDER  BY amount_kes DESC;

-- H. Approval limits set up in Purchasing (approval groups -> jobs/positions).
--    The DOCUMENT_TOTAL amount limits are target ERP PO and requisition approval
--    bands in Oracle. Compare them with the Board-approved DOA document.
SELECT cf.control_function_name,
       cf.document_type_code,
       cf.document_subtype,
       cg.control_group_name                    AS approval_group,
       cr.amount_limit,
       COALESCE(pj.name, pp.name, '(group not assigned)') AS job_or_position,
       pc.start_date,
       pc.end_date
FROM   po_control_rules cr
JOIN   po_control_groups_all cg      ON cg.control_group_id = cr.control_group_id
LEFT   JOIN po_position_controls_all pc ON pc.control_group_id = cg.control_group_id
LEFT   JOIN po_control_functions cf  ON cf.control_function_id = pc.control_function_id
LEFT   JOIN per_jobs pj              ON pj.job_id = pc.job_id
LEFT   JOIN per_all_positions pp     ON pp.position_id = pc.position_id
WHERE  cr.object_code = 'DOCUMENT_TOTAL'
ORDER  BY cf.document_type_code, cr.amount_limit;

-- I. KRA PIN coverage: how many active suppliers have a value in KRA PIN format
--    (A/P + 9 digits + letter) in each field, by supplier type
SELECT NVL(v.vendor_type_lookup_code, '(none)') AS vendor_type,
       COUNT(*)                                 AS active_suppliers,
       SUM(CASE WHEN REGEXP_LIKE(UPPER(REGEXP_REPLACE(v.num_1099, '[^A-Za-z0-9]', '')),
                                 '^[AP][0-9]{9}[A-Z]$') THEN 1 ELSE 0 END)             AS pin_in_taxpayer_id,
       SUM(CASE WHEN REGEXP_LIKE(UPPER(REGEXP_REPLACE(v.vat_registration_num, '[^A-Za-z0-9]', '')),
                                 '^[AP][0-9]{9}[A-Z]$') THEN 1 ELSE 0 END)             AS pin_in_tax_registration,
       SUM(CASE WHEN v.num_1099 IS NULL AND v.vat_registration_num IS NULL
                THEN 1 ELSE 0 END)                                                    AS nothing_recorded
FROM   ap_suppliers v
WHERE  NVL(v.end_date_active, SYSDATE + 1) > SYSDATE
GROUP  BY NVL(v.vendor_type_lookup_code, '(none)')
ORDER  BY active_suppliers DESC;

-- J1. AuditTrail master switch (profile "AuditTrail: Activate"; level 10001 = site)
SELECT fpo.profile_option_name, fpov.level_id, fpov.profile_option_value
FROM   fnd_profile_options fpo
JOIN   fnd_profile_option_values fpov ON fpov.profile_option_id = fpo.profile_option_id
                                     AND fpov.application_id    = fpo.application_id
WHERE  fpo.profile_option_name = 'AUDITTRAIL:ACTIVATE';

-- J2. Do the shadow (history) tables exist? State "R" in section 9 = Enable
--     Requested: auditing starts only once AuditTrail Update Tables has run and
--     these tables exist. No rows here = supplier changes are not being logged.
SELECT owner, object_name, object_type, created
FROM   all_objects
WHERE  object_name IN ('AP_SUPPLIERS_A', 'AP_SUPPLIER_SITES_ALL_A', 'IBY_EXT_BANK_ACCOUNTS_A')
ORDER  BY object_name;

