/* ============================================================================
   AP28  PO approved beyond the approver's Oracle approval limit (DOA in practice)
   ----------------------------------------------------------------------------
   Finds     : Standard POs and blanket releases whose latest approval falls in
               the period, where the final approver
                 (a) had a document-total limit below the PO value,
                 (b) had no approval limit set up for that document type, or
                 (c) cannot be found - the PO is APPROVED but has no APPROVE
                     action in its history (approved outside the workflow).
               The approver's limit is taken from Purchasing approval groups:
               approver's job/position on the approval date -> position
               controls -> control rules (DOCUMENT_TOTAL), the same set-up as
               section H of 01_followup_checks.sql. Shows whether the buyer
               approved their own PO.
   Why       : Tests that the Delegation of Authority set up in Oracle actually
               governed each approval. Compare the limits themselves with the
               Board-approved DOA separately (design test).
   Notes     : PO value = current open value (quantity less cancelled x price),
               excluding tax, converted at the PO rate. If several approval
               groups apply to the approver, the highest limit is used (the
               approver gets the benefit of the doubt).
   Anchor    : po_headers_all.approved_date / po_releases_all.approved_date
   Binds     : start_date, end_date, doa_tolerance_pct
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:doa_tolerance_pct) / 100    AS tol
    FROM   dual
),
docs AS (
    SELECT 'PO'                 AS object_type,
           ph.po_header_id      AS object_id,
           ph.po_header_id,
           CAST(NULL AS NUMBER) AS po_release_id,
           ph.approved_date,
           ph.agent_id,
           ph.revision_num
    FROM   po_headers_all ph
    CROSS  JOIN p
    WHERE  ph.type_lookup_code = 'STANDARD'
    AND    ph.authorization_status = 'APPROVED'
    AND    ph.approved_date >= p.d_start
    AND    ph.approved_date <  p.d_end_excl
    UNION ALL
    SELECT 'RELEASE',
           r.po_release_id,
           r.po_header_id,
           r.po_release_id,
           r.approved_date,
           r.agent_id,
           r.revision_num
    FROM   po_releases_all r
    CROSS  JOIN p
    WHERE  r.authorization_status = 'APPROVED'
    AND    r.approved_date >= p.d_start
    AND    r.approved_date <  p.d_end_excl
),
appr AS (
    SELECT d.object_type,
           d.object_id,
           ah.employee_id AS approver_id,
           ah.action_date,
           ROW_NUMBER() OVER (PARTITION BY d.object_type, d.object_id
                              ORDER BY ah.sequence_num DESC) AS rn
    FROM   docs d
    JOIN   po_action_history ah ON ah.object_id        = d.object_id
                               AND ah.object_type_code = d.object_type
                               AND ah.action_code      = 'APPROVE'
),
asg AS (
    SELECT a.object_type,
           a.object_id,
           a.approver_id,
           a.action_date,
           MAX(paf.job_id)      AS job_id,
           MAX(paf.position_id) AS position_id
    FROM   appr a
    LEFT   JOIN per_all_assignments_f paf
           ON  paf.person_id = a.approver_id
           AND TRUNC(a.action_date) BETWEEN paf.effective_start_date AND paf.effective_end_date
           AND paf.primary_flag = 'Y'
           AND paf.assignment_type IN ('E', 'C')
    WHERE  a.rn = 1
    GROUP  BY a.object_type, a.object_id, a.approver_id, a.action_date
),
lim AS (
    SELECT s.object_type,
           s.object_id,
           MAX(cr.amount_limit) AS approver_limit
    FROM   asg s
    JOIN   po_position_controls_all pc
           ON  (pc.job_id = s.job_id OR pc.position_id = s.position_id)
           AND TRUNC(s.action_date) BETWEEN NVL(pc.start_date, DATE '1900-01-01')
                                        AND NVL(pc.end_date,   DATE '4712-12-31')
    JOIN   po_control_functions cf
           ON  cf.control_function_id = pc.control_function_id
           AND cf.document_type_code  = CASE s.object_type WHEN 'PO' THEN 'PO' ELSE 'RELEASE' END
           AND cf.document_subtype    = CASE s.object_type WHEN 'PO' THEN 'STANDARD' ELSE 'BLANKET' END
    JOIN   po_control_rules cr
           ON  cr.control_group_id = pc.control_group_id
           AND cr.object_code      = 'DOCUMENT_TOTAL'
    GROUP  BY s.object_type, s.object_id
),
val AS (
    SELECT d.object_type,
           d.object_id,
           SUM(NVL(ll.amount,
                   (NVL(ll.quantity, 0) - NVL(ll.quantity_cancelled, 0)) * ll.price_override)) AS doc_amount
    FROM   docs d
    JOIN   po_line_locations_all ll ON ll.po_header_id = d.po_header_id
                                   AND NVL(ll.po_release_id, -1) = NVL(d.po_release_id, -1)
    WHERE  NVL(ll.cancel_flag, 'N') = 'N'
    AND    NVL(ll.shipment_type, 'X') <> 'PRICE BREAK'
    GROUP  BY d.object_type, d.object_id
),
res AS (
    SELECT d.object_type,
           d.object_id,
           d.po_header_id,
           d.po_release_id,
           d.approved_date,
           d.agent_id,
           d.revision_num,
           s.approver_id,
           s.job_id,
           s.position_id,
           l.approver_limit,
           v.doc_amount,
           v.doc_amount * NVL(ph.rate, 1) AS doc_amount_kes
    FROM   docs d
    JOIN   po_headers_all ph ON ph.po_header_id = d.po_header_id
    LEFT   JOIN asg s ON s.object_type = d.object_type AND s.object_id = d.object_id
    LEFT   JOIN lim l ON l.object_type = d.object_type AND l.object_id = d.object_id
    LEFT   JOIN val v ON v.object_type = d.object_type AND v.object_id = d.object_id
)
SELECT v.vendor_name                                                     AS vendor_name,
       v.segment1                                                        AS vendor_number,
       ph.segment1 || CASE WHEN x.po_release_id IS NOT NULL
                           THEN '-' || r.release_num END                 AS po_number,
       CASE WHEN x.object_type = 'RELEASE' THEN 'Blanket release'
            ELSE 'Standard PO' END                                       AS po_type,
       x.revision_num                                                    AS revision_num,
       TRUNC(x.approved_date)                                            AS approved_on,
       (SELECT MAX(pp.full_name) FROM per_all_people_f pp
        WHERE  pp.person_id = x.approver_id)                             AS approver,
       COALESCE(pj.name, pos.name)                                       AS approver_job_or_position,
       x.approver_limit                                                  AS approver_limit_kes,
       (SELECT MAX(pp.full_name) FROM per_all_people_f pp
        WHERE  pp.person_id = x.agent_id)                                AS buyer,
       CASE WHEN x.approver_id = x.agent_id THEN 'Y' ELSE 'N' END        AS self_approved,
       ph.currency_code                                                  AS currency,
       x.doc_amount                                                      AS po_amount,
       CASE WHEN x.approver_id IS NULL
                 THEN 'Approved with no approval record'
            WHEN x.approver_limit IS NULL
                 THEN 'Approver has no approval limit set up'
            ELSE 'PO value above approver''s limit' END                  AS exception_type,
       x.doc_amount_kes - NVL(x.approver_limit, 0)                       AS amount_above_limit_kes,
       x.doc_amount_kes                                                  AS risk_amount_kes,
       x.object_type                                                     AS document_type,
       x.object_id                                                       AS document_id
FROM   res x
CROSS  JOIN p
JOIN   po_headers_all ph       ON ph.po_header_id  = x.po_header_id
LEFT   JOIN po_releases_all r  ON r.po_release_id  = x.po_release_id
JOIN   ap_suppliers v          ON v.vendor_id      = ph.vendor_id
LEFT   JOIN per_jobs pj        ON pj.job_id        = x.job_id
LEFT   JOIN per_all_positions pos ON pos.position_id = x.position_id
WHERE  x.doc_amount_kes > 0
AND   (   x.approver_id IS NULL
       OR x.approver_limit IS NULL
       OR x.doc_amount_kes > x.approver_limit * (1 + p.tol))
ORDER  BY risk_amount_kes DESC;
