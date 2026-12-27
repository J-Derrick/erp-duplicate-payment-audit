/* ============================================================================
   AP07  Split purchase orders below an approval limit
   ----------------------------------------------------------------------------
   Finds     : Two or more standard POs to the same supplier, raised by the same
               buyer on the same day, where EACH PO is below an approval limit
               but together they reach or exceed it. Reports the highest limit
               that was sidestepped.
   Why       : Splitting keeps every PO inside the buyer's own authority and
               avoids the next approver in the Delegation of Authority (DOA).
   Fixes     : The old split tests flagged groups whose TOTAL fell between
               9,000 and 10,000 (or 4,500 and 5,000). A total below the limit
               needs no split - the tell-tale is parts below, total above.
               Thresholds were also USD template values, not the ERP environment's KES DOA.
   Anchor    : po_headers_all.creation_date
   Binds     : start_date, end_date, approval_limits (comma list of the ERP environment's PO
               approval limits in KES, e.g. 500000,1000000,5000000)
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
),
tiers AS (
    -- one row per approval limit in the comma list
    SELECT TO_NUMBER(TRIM(REGEXP_SUBSTR(:approval_limits, '[^,]+', 1, LEVEL))) AS limit_kes
    FROM   dual
    CONNECT BY REGEXP_SUBSTR(:approval_limits, '[^,]+', 1, LEVEL) IS NOT NULL
),
po AS (
    SELECT ph.po_header_id,
           ph.segment1                                                  AS po_number,
           ph.vendor_id,
           ph.agent_id,
           TRUNC(ph.creation_date)                                      AS po_day,
           SUM(NVL(pl.amount, pl.quantity * pl.unit_price)) * NVL(ph.rate, 1) AS po_amount_kes
    FROM   po_headers_all ph
    CROSS  JOIN p
    JOIN   po_lines_all pl ON pl.po_header_id = ph.po_header_id
    WHERE  ph.creation_date >= p.d_start
    AND    ph.creation_date <  p.d_end_excl
    AND    ph.type_lookup_code = 'STANDARD'
    AND    NVL(ph.cancel_flag, 'N') = 'N'
    AND    NVL(pl.cancel_flag, 'N') = 'N'
    GROUP  BY ph.po_header_id, ph.segment1, ph.vendor_id, ph.agent_id,
              TRUNC(ph.creation_date), ph.rate
),
grp AS (
    SELECT po.vendor_id,
           po.agent_id,
           po.po_day,
           t.limit_kes,
           COUNT(*)                                                     AS po_count,
           SUM(po.po_amount_kes)                                        AS combined_kes,
           MAX(po.po_amount_kes)                                        AS largest_po_kes,
           LISTAGG(po.po_number, ', ') WITHIN GROUP (ORDER BY po.po_number) AS po_numbers
    FROM   po
    JOIN   tiers t ON po.po_amount_kes < t.limit_kes
    WHERE  t.limit_kes > 0
    GROUP  BY po.vendor_id, po.agent_id, po.po_day, t.limit_kes
    HAVING COUNT(*) >= 2
    AND    SUM(po.po_amount_kes) >= t.limit_kes
),
ranked AS (
    SELECT g.vendor_id, g.agent_id, g.po_day, g.limit_kes, g.po_count,
           g.combined_kes, g.largest_po_kes, g.po_numbers,
           ROW_NUMBER() OVER (PARTITION BY g.vendor_id, g.agent_id, g.po_day
                              ORDER BY g.limit_kes DESC) AS rn
    FROM   grp g
)
SELECT v.vendor_name                                 AS vendor_name,
       v.segment1                                    AS vendor_number,
       (SELECT MAX(pp.full_name)
        FROM   per_all_people_f pp
        WHERE  pp.person_id = r.agent_id)            AS buyer,
       r.po_day                                      AS po_date,
       r.limit_kes                                   AS approval_limit_kes,
       r.po_count                                    AS po_count,
       r.po_numbers                                  AS po_numbers,
       r.largest_po_kes                              AS largest_po_kes,
       r.combined_kes                                AS combined_value_kes,
       r.combined_kes - r.limit_kes                  AS amount_above_limit_kes,
       r.combined_kes                                AS risk_amount_kes,
       r.vendor_id                                   AS vendor_id,
       r.agent_id                                    AS agent_id
FROM   ranked r
JOIN   ap_suppliers v ON v.vendor_id = r.vendor_id
WHERE  r.rn = 1
ORDER  BY risk_amount_kes DESC;
