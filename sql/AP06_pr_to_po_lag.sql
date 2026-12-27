/* ============================================================================
   AP06  Requisition-to-PO timing exceptions (standard POs and blanket releases)
   ----------------------------------------------------------------------------
   Finds     : Standard POs and blanket/planned RELEASES created in the period
               that are linked to an approved requisition and either (a) were
               created BEFORE the requisition, or (b) were created more than N
               days after it. For a release the release date is used, not the
               date of the underlying agreement.
   Why       : (a) indicates a requisition raised after the fact to paper over
               a PO; (b) is a procurement-efficiency KPI.
   Fixes     : The old CASE labelled every 1-3 day lag as "PO initiated before
               PR - Erroneous transaction" because only lag = 0 and lag > 3 were
               handled before the ELSE. Blanket releases were not covered.
   Anchor    : po_headers_all.creation_date / po_releases_all.creation_date
   Binds     : start_date, end_date, max_pr_po_lag_days
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:max_pr_po_lag_days)         AS max_lag
    FROM   dual
),
docs AS (
    SELECT ph.po_header_id,
           CAST(NULL AS NUMBER) AS po_release_id,
           ph.creation_date     AS doc_created,
           ph.created_by        AS doc_created_by
    FROM   po_headers_all ph
    CROSS  JOIN p
    WHERE  ph.creation_date >= p.d_start
    AND    ph.creation_date <  p.d_end_excl
    AND    ph.type_lookup_code = 'STANDARD'
    UNION ALL
    SELECT r.po_header_id,
           r.po_release_id,
           r.creation_date,
           r.created_by
    FROM   po_releases_all r
    CROSS  JOIN p
    WHERE  r.creation_date >= p.d_start
    AND    r.creation_date <  p.d_end_excl
),
links AS (
    SELECT DISTINCT
           prh.requisition_header_id,
           d.po_header_id,
           d.po_release_id,
           d.doc_created,
           d.doc_created_by
    FROM   docs d
    JOIN   po_distributions_all pd        ON pd.po_header_id = d.po_header_id
                                         AND NVL(pd.po_release_id, -1) = NVL(d.po_release_id, -1)
    JOIN   po_req_distributions_all prd   ON prd.distribution_id       = pd.req_distribution_id
    JOIN   po_requisition_lines_all prl   ON prl.requisition_line_id   = prd.requisition_line_id
    JOIN   po_requisition_headers_all prh ON prh.requisition_header_id = prl.requisition_header_id
    WHERE  prh.authorization_status = 'APPROVED'
),
doc_val AS (
    SELECT k.po_header_id,
           k.po_release_id,
           SUM(NVL(ll.amount,
                   (NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)) * ll.price_override)) AS doc_amount
    FROM  (SELECT DISTINCT po_header_id, po_release_id FROM links) k
    JOIN   po_line_locations_all ll ON ll.po_header_id = k.po_header_id
                                   AND NVL(ll.po_release_id, -1) = NVL(k.po_release_id, -1)
    WHERE  NVL(ll.cancel_flag, 'N') = 'N'
    AND    NVL(ll.shipment_type, 'X') <> 'PRICE BREAK'
    GROUP  BY k.po_header_id, k.po_release_id
)
SELECT prh.segment1                                              AS pr_number,
       TRUNC(prh.creation_date)                                  AS pr_created_on,
       fr.user_name                                              AS pr_created_by,
       ph.segment1 || CASE WHEN k.po_release_id IS NOT NULL
                           THEN '-' || r.release_num END         AS po_number,
       CASE WHEN k.po_release_id IS NOT NULL
            THEN INITCAP(ph.type_lookup_code) || ' release'
            ELSE 'Standard PO' END                               AS po_type,
       TRUNC(k.doc_created)                                      AS po_created_on,
       fp.user_name                                              AS po_created_by,
       v.vendor_name                                             AS vendor_name,
       TRUNC(k.doc_created) - TRUNC(prh.creation_date)           AS lag_days,
       CASE WHEN TRUNC(k.doc_created) < TRUNC(prh.creation_date)
            THEN 'PO created before requisition'
            ELSE 'Requisition-to-PO lag above ' || p.max_lag || ' days'
       END                                                       AS exception_type,
       ph.currency_code                                          AS currency,
       dv.doc_amount                                             AS po_amount,
       dv.doc_amount * NVL(ph.rate, 1)                           AS risk_amount_kes,
       prh.requisition_header_id                                 AS requisition_header_id,
       ph.po_header_id                                           AS po_header_id,
       NVL(k.po_release_id, 0)                                   AS po_release_id
FROM   links k
CROSS  JOIN p
JOIN   po_requisition_headers_all prh ON prh.requisition_header_id = k.requisition_header_id
JOIN   po_headers_all ph              ON ph.po_header_id          = k.po_header_id
LEFT   JOIN po_releases_all r         ON r.po_release_id          = k.po_release_id
JOIN   ap_suppliers v                 ON v.vendor_id              = ph.vendor_id
LEFT   JOIN doc_val dv                ON dv.po_header_id          = k.po_header_id
                                     AND NVL(dv.po_release_id, -1) = NVL(k.po_release_id, -1)
LEFT   JOIN fnd_user fr               ON fr.user_id               = prh.created_by
LEFT   JOIN fnd_user fp               ON fp.user_id               = k.doc_created_by
WHERE  TRUNC(k.doc_created) < TRUNC(prh.creation_date)
OR     TRUNC(k.doc_created) - TRUNC(prh.creation_date) > p.max_lag
ORDER  BY lag_days DESC;
