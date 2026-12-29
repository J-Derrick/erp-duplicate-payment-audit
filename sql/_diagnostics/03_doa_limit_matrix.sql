-- Which job or position holds which approval limit in Oracle (for comparison with the Board DOA).
SELECT COALESCE(pj.name, pp.name) AS job_or_position, cf.document_type_code, cf.document_subtype,
       cg.control_group_name, cr.amount_limit
FROM   po_position_controls_all pc
JOIN   po_control_functions cf  ON cf.control_function_id = pc.control_function_id
JOIN   po_control_groups_all cg ON cg.control_group_id    = pc.control_group_id
JOIN   po_control_rules cr      ON cr.control_group_id    = cg.control_group_id AND cr.object_code = 'DOCUMENT_TOTAL'
LEFT   JOIN per_jobs pj         ON pj.job_id              = pc.job_id
LEFT   JOIN per_all_positions pp ON pp.position_id        = pc.position_id
WHERE  NVL(pc.end_date, SYSDATE + 1) > SYSDATE
ORDER  BY cf.document_type_code, cf.document_subtype, cr.amount_limit DESC, 1;
