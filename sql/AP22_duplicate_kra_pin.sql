/* ============================================================================
   AP22  Same KRA PIN on more than one active supplier
   ----------------------------------------------------------------------------
   Finds     : Active suppliers sharing a KRA PIN. The PIN is read from all
               three places the ERP environment records it - supplier Taxpayer ID (num_1099),
               supplier Tax Registration (vat_registration_num) and supplier
               SITE Tax Registration - with spaces and punctuation removed.
               Placeholder values shorter than 8 characters are ignored. Flags
               groups that include an EMPLOYEE-type supplier, checks the PIN
               format (A/P + 9 digits + letter) and shows what was paid to the
               group in the period.
   Why       : One tax identity behind several supplier records = duplicate
               supplier set-up, split spend, or an employee trading with the ERP environment.
   the ERP environment note : Diagnostics show <tax_id_coverage>
               registration number and 197 a taxpayer ID, so reading only one
               field would miss matches.
   Anchor    : master data (all active suppliers); paid amount uses check_date
   Binds     : start_date, end_date
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
),
sup AS (
    SELECT v.vendor_id,
           v.vendor_name,
           v.segment1                                    AS vendor_number,
           NVL(v.vendor_type_lookup_code, '(none)')      AS vendor_type,
           GREATEST(v.creation_date, v.last_update_date) AS last_change,
           v.num_1099,
           v.vat_registration_num
    FROM   ap_suppliers v
    WHERE  NVL(v.end_date_active, SYSDATE + 1) > SYSDATE
    AND    NVL(v.enabled_flag, 'Y') = 'Y'
),
pins AS (
    SELECT s.vendor_id,
           UPPER(REGEXP_REPLACE(s.num_1099, '[^A-Za-z0-9]', ''))             AS kra_pin,
           'Taxpayer ID'                                                    AS pin_source
    FROM   sup s
    WHERE  s.num_1099 IS NOT NULL
    UNION
    SELECT s.vendor_id,
           UPPER(REGEXP_REPLACE(s.vat_registration_num, '[^A-Za-z0-9]', '')),
           'Tax registration'
    FROM   sup s
    WHERE  s.vat_registration_num IS NOT NULL
    UNION
    SELECT ss.vendor_id,
           UPPER(REGEXP_REPLACE(ss.vat_registration_num, '[^A-Za-z0-9]', '')),
           'Site tax registration'
    FROM   ap_supplier_sites_all ss
    JOIN   sup s ON s.vendor_id = ss.vendor_id
    WHERE  ss.vat_registration_num IS NOT NULL
    AND    NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
),
grp AS (
    SELECT x.kra_pin
    FROM   pins x
    WHERE  LENGTH(x.kra_pin) >= 8
    GROUP  BY x.kra_pin
    HAVING COUNT(DISTINCT x.vendor_id) > 1
),
members AS (
    SELECT DISTINCT g.kra_pin, s.vendor_id, s.vendor_name, s.vendor_number, s.vendor_type, s.last_change
    FROM   grp g
    JOIN   pins x ON x.kra_pin   = g.kra_pin
    JOIN   sup s  ON s.vendor_id = x.vendor_id
),
summary AS (
    SELECT m.kra_pin,
           COUNT(*)                                                     AS supplier_count,
           MAX(CASE WHEN m.vendor_type = 'EMPLOYEE' THEN 1 ELSE 0 END)  AS has_employee,
           MAX(m.last_change)                                           AS last_change,
           LISTAGG(m.vendor_name || ' (' || m.vendor_number || ', ' || m.vendor_type || ')', ' | ')
               WITHIN GROUP (ORDER BY m.vendor_name)                    AS suppliers
    FROM   members m
    GROUP  BY m.kra_pin
),
sources AS (
    SELECT z.kra_pin,
           LISTAGG(z.pin_source, ', ') WITHIN GROUP (ORDER BY z.pin_source) AS pin_found_in
    FROM  (SELECT DISTINCT g.kra_pin, x.pin_source
           FROM   grp g JOIN pins x ON x.kra_pin = g.kra_pin) z
    GROUP  BY z.kra_pin
),
paid AS (
    SELECT m.kra_pin,
           COUNT(c.check_id)                 AS payment_count,
           SUM(NVL(c.base_amount, c.amount)) AS paid_kes
    FROM   members m
    CROSS  JOIN p
    JOIN   ap_checks_all c ON c.vendor_id = m.vendor_id
    WHERE  c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.void_date IS NULL
    GROUP  BY m.kra_pin
)
SELECT s.kra_pin                                                         AS kra_pin,
       CASE WHEN REGEXP_LIKE(s.kra_pin, '^[AP][0-9]{9}[A-Z]$')
            THEN 'Y' ELSE 'N' END                                        AS pin_format_valid,
       s.supplier_count                                                  AS supplier_count,
       s.suppliers                                                       AS suppliers,
       src.pin_found_in                                                  AS pin_found_in,
       CASE WHEN s.has_employee = 1 THEN 'Y' ELSE 'N' END                AS includes_employee,
       CASE WHEN s.last_change >= p.d_start THEN 'Y' ELSE 'N' END        AS changed_in_period,
       NVL(pd.payment_count, 0)                                          AS payments_in_period,
       NVL(pd.paid_kes, 0)                                               AS risk_amount_kes
FROM   summary s
CROSS  JOIN p
JOIN   sources src  ON src.kra_pin = s.kra_pin
LEFT   JOIN paid pd ON pd.kra_pin  = s.kra_pin
ORDER  BY includes_employee DESC, risk_amount_kes DESC;
