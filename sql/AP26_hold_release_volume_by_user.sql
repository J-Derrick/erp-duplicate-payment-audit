/* ============================================================================
   AP26  Manual hold releases - volume by hold type and user (summary)
   ----------------------------------------------------------------------------
   Finds     : One row per hold type and releasing user for every hold released
               manually in the period (any release code not in
               system_release_codes), INCLUDING the 4-way QUALITY hold that AP13
               leaves out. Shows releases, invoices affected and their value,
               self-releases (user also keyed the invoice), median hours on hold
               and the user's share of that hold type.
   Why       : A control indicator rather than a transaction list. At the ERP environment
               ~8,300 QUALITY holds (quantity billed > quantity accepted) were
               quick-released in 12 months, over 99% by three users, because
               acceptance is not recorded in Oracle. Tracking the monthly volume
               shows whether the 4-way match is being fixed or kept as a
               formality, and spots a user releasing unusual volumes.
   Value     : RISK_AMOUNT_KES is 0 so these summary rows do not inflate the
               "value flagged" total; INVOICE_VALUE_KES shows the invoices
               behind the releases.
   Anchor    : ap_holds_all.last_update_date (release date)
   Binds     : start_date, end_date, system_release_codes
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                           AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                       AS d_end_excl,
           ',' || UPPER(REPLACE(:system_release_codes, ' ', '')) || ',' AS sys_codes
    FROM   dual
),
rel AS (
    SELECT h.hold_lookup_code,
           h.last_updated_by                       AS released_by_id,
           h.invoice_id,
           (h.last_update_date - h.hold_date) * 24 AS hours_on_hold,
           CASE WHEN h.last_updated_by = i.created_by THEN 1 ELSE 0 END AS self_release,
           NVL(i.base_amount, i.invoice_amount)    AS amount_kes
    FROM   ap_holds_all h
    CROSS  JOIN p
    JOIN   ap_invoices_all i ON i.invoice_id = h.invoice_id
    WHERE  h.release_lookup_code IS NOT NULL
    AND    h.last_update_date >= p.d_start
    AND    h.last_update_date <  p.d_end_excl
    AND    INSTR(p.sys_codes, ',' || UPPER(REPLACE(h.release_lookup_code, ' ', '')) || ',') = 0
),
per_invoice AS (
    SELECT r.hold_lookup_code,
           r.released_by_id,
           r.invoice_id,
           COUNT(*)            AS releases,
           MAX(r.self_release) AS self_release,
           MAX(r.amount_kes)   AS amount_kes,
           MEDIAN(r.hours_on_hold) AS hours_on_hold
    FROM   rel r
    GROUP  BY r.hold_lookup_code, r.released_by_id, r.invoice_id
),
agg AS (
    SELECT x.hold_lookup_code,
           x.released_by_id,
           SUM(x.releases)              AS releases,
           COUNT(*)                     AS invoices,
           SUM(x.self_release)          AS self_released_invoices,
           SUM(x.amount_kes)            AS invoice_value_kes,
           MEDIAN(x.hours_on_hold)      AS median_hours_on_hold
    FROM   per_invoice x
    GROUP  BY x.hold_lookup_code, x.released_by_id
)
SELECT a.hold_lookup_code                                            AS hold_code,
       (SELECT MAX(hc.description) FROM ap_hold_codes hc
        WHERE  hc.hold_lookup_code = a.hold_lookup_code)             AS hold_description,
       NVL(fu.user_name, '(unknown)')                                AS released_by,
       a.releases                                                    AS releases,
       a.invoices                                                    AS invoices_affected,
       ROUND(100 * RATIO_TO_REPORT(a.releases)
             OVER (PARTITION BY a.hold_lookup_code), 1)              AS share_of_hold_type_pct,
       a.self_released_invoices                                      AS self_released_invoices,
       ROUND(a.median_hours_on_hold, 1)                              AS median_hours_on_hold,
       a.invoice_value_kes                                           AS invoice_value_kes,
       0                                                             AS risk_amount_kes,
       a.released_by_id                                              AS released_by_user_id
FROM   agg a
LEFT   JOIN fnd_user fu ON fu.user_id = a.released_by_id
ORDER  BY a.releases DESC;
