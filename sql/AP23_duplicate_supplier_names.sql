/* ============================================================================
   AP23  Possible duplicate suppliers (normalised name match)
   ----------------------------------------------------------------------------
   Finds     : Active suppliers whose names match after upper-casing, removing
               punctuation and spaces, and dropping legal suffixes (LIMITED, LTD,
               CO, COMPANY, PLC, INC, THE). "A.B.C. Traders Ltd" and
               "ABC Traders Limited" fall in one group.
   Why       : Duplicate supplier records defeat Oracle's per-supplier duplicate
               invoice check (see AP03) and split spend across records.
   Anchor    : master data (all active suppliers); paid amount uses check_date
   Binds     : start_date, end_date
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
),
cleaned AS (
    SELECT v.vendor_id,
           v.vendor_name,
           v.segment1                                           AS vendor_number,
           NVL(v.vendor_type_lookup_code, '(none)')             AS vendor_type,
           UPPER(REGEXP_REPLACE(NVL(v.num_1099, v.vat_registration_num), '[^A-Za-z0-9]', '')) AS kra_pin,
           GREATEST(v.creation_date, v.last_update_date)        AS last_change,
           ' ' || TRIM(REGEXP_REPLACE(UPPER(v.vendor_name), '[^A-Z0-9]+', ' ')) || ' ' AS padded
    FROM   ap_suppliers v
    WHERE  NVL(v.end_date_active, SYSDATE + 1) > SYSDATE
    AND    NVL(v.enabled_flag, 'Y') = 'Y'
),
sup AS (
    -- suffix removal runs three times so consecutive suffixes ("CO LTD") all go
    SELECT c.vendor_id, c.vendor_name, c.vendor_number, c.vendor_type, c.kra_pin, c.last_change,
           REPLACE(
             REGEXP_REPLACE(
               REGEXP_REPLACE(
                 REGEXP_REPLACE(c.padded,
                   ' (LIMITED|LTD|CO|COMPANY|PLC|INC|THE) ', ' '),
                 ' (LIMITED|LTD|CO|COMPANY|PLC|INC|THE) ', ' '),
               ' (LIMITED|LTD|CO|COMPANY|PLC|INC|THE) ', ' '),
             ' ', '')                                           AS name_key
    FROM   cleaned c
),
grp AS (
    SELECT s.name_key,
           COUNT(DISTINCT s.vendor_id)                                   AS supplier_count,
           COUNT(DISTINCT s.kra_pin)                                     AS distinct_pins,
           MAX(s.last_change)                                            AS last_change,
           LISTAGG(s.vendor_name || ' (' || s.vendor_number || ', ' || s.vendor_type || ')', ' | ')
               WITHIN GROUP (ORDER BY s.vendor_name)                     AS suppliers
    FROM   sup s
    WHERE  LENGTH(s.name_key) >= 4
    GROUP  BY s.name_key
    HAVING COUNT(DISTINCT s.vendor_id) > 1
),
paid AS (
    SELECT s.name_key,
           COUNT(c.check_id)                 AS payment_count,
           SUM(NVL(c.base_amount, c.amount)) AS paid_kes
    FROM   sup s
    JOIN   grp g ON g.name_key = s.name_key
    CROSS  JOIN p
    JOIN   ap_checks_all c ON c.vendor_id = s.vendor_id
    WHERE  c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.void_date IS NULL
    GROUP  BY s.name_key
)
SELECT g.name_key                                                   AS name_key,
       g.supplier_count                                             AS supplier_count,
       g.suppliers                                                  AS suppliers,
       g.distinct_pins                                              AS distinct_kra_pins,
       CASE WHEN g.last_change >= p.d_start THEN 'Y' ELSE 'N' END   AS changed_in_period,
       NVL(pd.payment_count, 0)                                     AS payments_in_period,
       NVL(pd.paid_kes, 0)                                          AS risk_amount_kes
FROM   grp g
CROSS  JOIN p
LEFT   JOIN paid pd ON pd.name_key = g.name_key
ORDER  BY risk_amount_kes DESC;
