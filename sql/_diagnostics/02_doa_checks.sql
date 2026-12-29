/* ============================================================================
   02  DELEGATION OF AUTHORITY (DOA) CHECKS
   ----------------------------------------------------------------------------
   Read-only; run with F5. Results contain job titles and counts only - no
   personal names - so they are short and safe to share.
     H2  Approval limits in Purchasing, one row per document type and limit
     H3  Other rules inside each approval group (account / item ranges)
     K1  Do invoices go through Oracle's invoice approval workflow?
     K2  Invoice approval actions recorded in the last 12 months
   ============================================================================ */

-- H2. Active approval limits by document type (summary of section H).
--     Use the STANDARD PO limits for approval_limits in config.py.
SELECT cf.document_type_code,
       cf.document_subtype,
       cr.amount_limit,
       COUNT(DISTINCT cg.control_group_id)        AS approval_groups,
       COUNT(DISTINCT COALESCE(pj.name, pp.name)) AS jobs_or_positions,
       LISTAGG(DISTINCT COALESCE(pj.name, pp.name), ', ')
           WITHIN GROUP (ORDER BY COALESCE(pj.name, pp.name)) AS job_titles
FROM   po_control_rules cr
JOIN   po_control_groups_all cg     ON cg.control_group_id    = cr.control_group_id
JOIN   po_position_controls_all pc  ON pc.control_group_id    = cg.control_group_id
JOIN   po_control_functions cf      ON cf.control_function_id = pc.control_function_id
LEFT   JOIN per_jobs pj             ON pj.job_id              = pc.job_id
LEFT   JOIN per_all_positions pp    ON pp.position_id         = pc.position_id
WHERE  cr.object_code = 'DOCUMENT_TOTAL'
AND    NVL(pc.end_date, SYSDATE + 1) > SYSDATE
GROUP  BY cf.document_type_code, cf.document_subtype, cr.amount_limit
ORDER  BY cf.document_type_code, cf.document_subtype, cr.amount_limit;

-- K1. Invoice approval status, last 12 months, PO-matched vs non-PO.
--     NOT REQUIRED = Oracle never asked anyone to approve the invoice;
--     MANUALLY APPROVED = approval forced by an AP user; WFAPPROVED = approved
--     through the workflow.
WITH s AS (
    SELECT CASE WHEN EXISTS (SELECT 1 FROM ap_invoice_lines_all l
                             WHERE  l.invoice_id = i.invoice_id
                             AND    l.po_header_id IS NOT NULL)
                THEN 'PO-matched' ELSE 'Non-PO' END     AS invoice_kind,
           NVL(i.wfapproval_status, '(blank)')         AS approval_status,
           NVL(v.vendor_type_lookup_code, '(none)')    AS vendor_type,
           NVL(i.base_amount, i.invoice_amount)        AS amount_kes
    FROM   ap_invoices_all i
    JOIN   ap_suppliers v ON v.vendor_id = i.vendor_id
    WHERE  i.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
)
SELECT invoice_kind, vendor_type, approval_status,
       COUNT(*) AS invoices, ROUND(SUM(amount_kes)) AS amount_kes
FROM   s
GROUP  BY invoice_kind, vendor_type, approval_status
ORDER  BY invoice_kind, vendor_type, invoices DESC;

-- K2. Invoice approval history actions, last 12 months (no rows = the invoice
--     approval workflow is not used, so AP08's limits come from the DOA
--     document only).
SELECT NVL(h.response, '(blank)')   AS response,
       COUNT(*)                     AS actions,
       COUNT(DISTINCT h.invoice_id) AS invoices,
       COUNT(DISTINCT h.approver_id) AS approvers
FROM   ap_inv_aprvl_hist_all h
WHERE  h.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY NVL(h.response, '(blank)')
ORDER  BY actions DESC;

-- H3. (optional) Other rules inside each active approval group. Account or item
--     ranges restrict where a group's limit applies - check these before treating an
--     odd limit (e.g. 12M for Assistant Manager) as a finding. Group names only.
SELECT cg.control_group_name,
       cr.object_code,
       cr.rule_type_code,
       cr.amount_limit,
       cr.segment1_low, cr.segment1_high,
       cr.segment2_low, cr.segment2_high,
       cr.segment3_low, cr.segment3_high,
       cr.segment4_low, cr.segment4_high
FROM   po_control_rules cr
JOIN   po_control_groups_all cg ON cg.control_group_id = cr.control_group_id
WHERE  cg.control_group_id IN (SELECT pc.control_group_id
                               FROM   po_position_controls_all pc
                               WHERE  NVL(pc.end_date, SYSDATE + 1) > SYSDATE)
ORDER  BY cg.control_group_name, cr.object_code, cr.rule_type_code;
