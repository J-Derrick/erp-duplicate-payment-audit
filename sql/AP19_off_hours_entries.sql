/* ============================================================================
   AP19  Invoices and payments created on Sundays, public holidays or outside
         working hours
   ----------------------------------------------------------------------------
   Finds     : Invoices keyed and payments created in the period on a Sunday, a
               Kenyan public holiday, or outside working hours (default
               07:00-19:00, Monday-Saturday). System/batch users and interface
               sources can be excluded in config.py.
   Why       : Unsupervised windows are when unauthorised transactions are
               easiest to slip through.
   Fixes     : 1) TO_CHAR(date,'DAY') depends on the session language and pads
                  with spaces; the weekday is now worked out arithmetically, so
                  it works under any NLS setting.
               2) One working-hours definition (the three old scripts used
                  20:00-04:00, 19:00-07:00 and 18:00-07:00).
               3) Payments are tested too, not only invoices.
               4) Eid al-Fitr, Eid al-Adha and Mazingira Day added.
   Maintain  : Update the holidays list each year from the Kenya Gazette
               (Eid dates move each year).
   Check     : Hours assume the database clock runs on East Africa Time -
               confirmed for the ERP environment (SYSDATE = local time, <snapshot_date>).
   the ERP environment note : APPSMGR (system user that creates Withholding Tax invoices) and
               BOT are excluded in config.py; AWT and interest invoices are
               excluded here.
   Anchor    : creation_date of the invoice / payment
   Binds     : start_date, end_date, work_start_hour, work_end_hour,
               excluded_entry_users, excluded_invoice_sources
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                               AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                           AS d_end_excl,
           TO_NUMBER(:work_start_hour)                                      AS h_start,
           TO_NUMBER(:work_end_hour)                                        AS h_end,
           ',' || UPPER(REPLACE(:excluded_entry_users,     ' ', '')) || ',' AS excl_users,
           ',' || UPPER(REPLACE(:excluded_invoice_sources, ' ', '')) || ',' AS excl_sources
    FROM   dual
),
holidays AS (
    SELECT DATE '2026-01-01' AS hdate, 'New Year''s Day' AS hname FROM dual UNION ALL
    SELECT DATE '2026-03-21', 'Eid al-Fitr'      FROM dual UNION ALL
    SELECT DATE '2026-04-03', 'Good Friday'      FROM dual UNION ALL
    SELECT DATE '2026-04-06', 'Easter Monday'    FROM dual UNION ALL
    SELECT DATE '2026-05-01', 'Labour Day'       FROM dual UNION ALL
    SELECT DATE '2026-05-27', 'Eid al-Adha'      FROM dual UNION ALL
    SELECT DATE '2026-06-01', 'Madaraka Day'     FROM dual UNION ALL
    SELECT DATE '2026-10-10', 'Mazingira Day'    FROM dual UNION ALL
    SELECT DATE '2026-10-20', 'Mashujaa Day'     FROM dual UNION ALL
    SELECT DATE '2026-12-12', 'Jamhuri Day'      FROM dual UNION ALL
    SELECT DATE '2026-12-25', 'Christmas Day'    FROM dual UNION ALL
    SELECT DATE '2026-12-26', 'Boxing Day'       FROM dual
),
events AS (
    SELECT 'Invoice entered'                      AS event_type,
           i.creation_date                        AS event_ts,
           i.created_by                           AS user_id,
           i.vendor_id                            AS vendor_id,
           i.invoice_num                          AS document_number,
           i.invoice_currency_code                AS currency,
           i.invoice_amount                       AS amount,
           NVL(i.base_amount, i.invoice_amount)   AS amount_kes,
           i.source                               AS source,
           i.invoice_id                           AS document_id
    FROM   ap_invoices_all i
    CROSS  JOIN p
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code NOT IN ('AWT', 'INTEREST')   -- created by Oracle, not a person
    UNION ALL
    SELECT 'Payment created',
           c.creation_date,
           c.created_by,
           c.vendor_id,
           TO_CHAR(c.check_number),
           c.currency_code,
           c.amount,
           NVL(c.base_amount, c.amount),
           c.payment_method_code,
           c.check_id
    FROM   ap_checks_all c
    CROSS  JOIN p
    WHERE  c.creation_date >= p.d_start
    AND    c.creation_date <  p.d_end_excl
    AND    c.void_date IS NULL
),
classified AS (
    SELECT e.event_type, e.event_ts, e.user_id, e.vendor_id, e.document_number,
           e.currency, e.amount, e.amount_kes, e.source, e.document_id,
           TRUNC(e.event_ts) - TRUNC(e.event_ts, 'IW')  AS dow_idx,      -- 0 = Monday, 6 = Sunday
           TO_NUMBER(TO_CHAR(e.event_ts, 'HH24'))        AS hour_of_day,
           h.hname                                       AS holiday_name
    FROM   events e
    LEFT   JOIN holidays h ON h.hdate = TRUNC(e.event_ts)
)
SELECT c.event_type                                                AS event_type,
       v.vendor_name                                               AS vendor_name,
       v.segment1                                                  AS vendor_number,
       c.document_number                                           AS document_number,
       TO_CHAR(c.event_ts, 'YYYY-MM-DD HH24:MI:SS')                AS event_timestamp,
       TO_CHAR(c.event_ts, 'Dy', 'NLS_DATE_LANGUAGE=ENGLISH')      AS day_name,
       c.hour_of_day                                               AS hour_of_day,
       CASE WHEN c.holiday_name IS NOT NULL THEN 'Public holiday - ' || c.holiday_name
            WHEN c.dow_idx = 6              THEN 'Sunday'
            ELSE 'Outside working hours' END                       AS timing_flag,
       fu.user_name                                                AS created_by,
       c.source                                                    AS source_or_method,
       c.currency                                                  AS currency,
       c.amount                                                    AS amount,
       c.amount_kes                                                AS risk_amount_kes,
       c.document_id                                               AS document_id
FROM   classified c
CROSS  JOIN p
JOIN   ap_suppliers v   ON v.vendor_id = c.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id  = c.user_id
WHERE (   c.holiday_name IS NOT NULL
       OR c.dow_idx = 6
       OR c.hour_of_day <  p.h_start
       OR c.hour_of_day >= p.h_end)
AND    INSTR(p.excl_users,   ',' || UPPER(NVL(fu.user_name, '#NOUSER#')) || ',') = 0
AND    INSTR(p.excl_sources, ',' || UPPER(REPLACE(NVL(c.source, '#NOSOURCE#'), ' ', '')) || ',') = 0
ORDER  BY c.event_ts;
