/* ============================================================================
   AP17  Due date / terms date / payment terms changed to pay sooner
   ----------------------------------------------------------------------------
   Finds     : Invoices entered in the period where at least one of these
               ACCELERATES payment beyond the tolerance:
               (a) terms date set earlier than the invoice date, on supplier
                   sites whose terms date basis is "Invoice" or "Invoice
                   Received" (<site_count>; a received date earlier
                   than the invoice date is not physically possible);
               (b) a stored payment-schedule due date earlier than terms date +
                   the terms' due days (a manual schedule edit);
               (c) payment terms on the invoice shorter than the supplier site's
                   default terms.
   Why       : These are the levers a clerk can pull to move an invoice into an
               earlier pay run.
   Fixes     : 1) Only flags changes that bring payment FORWARD; the old ABS()
                  version also listed harmless later dates.
               2) Respects the site's terms-date basis - only on "Goods
                  Received" sites is a terms date before the invoice date normal.
               3) Terms lines joined on sequence_num = payment_num (no
                  cross-multiplication on split terms).
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, due_date_tolerance_days
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:due_date_tolerance_days)    AS tol
    FROM   dual
),
inv AS (
    SELECT i.invoice_id,
           i.invoice_num,
           i.invoice_date,
           i.terms_date,
           i.terms_id,
           i.vendor_id,
           i.created_by,
           i.creation_date,
           i.invoice_currency_code,
           i.invoice_amount,
           NVL(i.base_amount, i.invoice_amount)   AS amount_kes,
           i.payment_status_flag,
           ss.terms_id                            AS site_terms_id,
           NVL(ss.terms_date_basis, 'Invoice')    AS terms_date_basis
    FROM   ap_invoices_all i
    CROSS  JOIN p
    JOIN   ap_supplier_sites_all ss ON ss.vendor_site_id = i.vendor_site_id
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
),
sched AS (
    SELECT ps.invoice_id,
           MAX((inv.terms_date + tl.due_days) - TRUNC(ps.due_date)) AS max_sched_accel_days,
           MIN(TRUNC(ps.due_date))                                  AS first_due_date
    FROM   ap_payment_schedules_all ps
    JOIN   inv            ON inv.invoice_id  = ps.invoice_id
    JOIN   ap_terms_lines tl ON tl.term_id    = inv.terms_id
                         AND tl.sequence_num = ps.payment_num
    WHERE  tl.due_days IS NOT NULL
    AND    inv.terms_date IS NOT NULL
    GROUP  BY ps.invoice_id
),
term_days AS (
    SELECT tl.term_id, MAX(tl.due_days) AS max_due_days
    FROM   ap_terms_lines tl
    GROUP  BY tl.term_id
),
flags AS (
    SELECT inv.invoice_id,
           inv.invoice_num,
           inv.invoice_date,
           inv.terms_date,
           inv.terms_id,
           inv.site_terms_id,
           inv.terms_date_basis,
           inv.vendor_id,
           inv.created_by,
           inv.creation_date,
           inv.invoice_currency_code,
           inv.invoice_amount,
           inv.amount_kes,
           inv.payment_status_flag,
           s.first_due_date,
           CASE WHEN UPPER(inv.terms_date_basis) NOT LIKE 'GOODS%'
                 AND inv.terms_date < inv.invoice_date
                THEN inv.invoice_date - inv.terms_date ELSE 0 END          AS terms_date_accel_days,
           GREATEST(NVL(s.max_sched_accel_days, 0), 0)                     AS due_date_accel_days,
           CASE WHEN it.max_due_days < st.max_due_days
                THEN st.max_due_days - it.max_due_days ELSE 0 END          AS shorter_terms_days
    FROM   inv
    LEFT   JOIN sched s      ON s.invoice_id = inv.invoice_id
    LEFT   JOIN term_days it ON it.term_id   = inv.terms_id
    LEFT   JOIN term_days st ON st.term_id   = inv.site_terms_id
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       f.invoice_num                                         AS invoice_num,
       f.invoice_date                                        AS invoice_date,
       f.terms_date                                          AS terms_date,
       f.terms_date_basis                                    AS site_terms_date_basis,
       ti.name                                               AS invoice_terms,
       ts.name                                               AS supplier_site_terms,
       f.first_due_date                                      AS oracle_due_date,
       f.terms_date_accel_days                               AS terms_date_accel_days,
       f.due_date_accel_days                                 AS due_date_accel_days,
       f.shorter_terms_days                                  AS shorter_terms_days,
       RTRIM(CASE WHEN f.terms_date_accel_days > p.tol
                  THEN 'Terms date set before invoice date; ' END ||
             CASE WHEN f.due_date_accel_days > p.tol
                  THEN 'Due date earlier than terms allow; ' END ||
             CASE WHEN f.shorter_terms_days > 0
                  THEN 'Invoice terms shorter than supplier site terms; ' END,
             '; ')                                           AS exception_reason,
       TRUNC(f.creation_date)                                AS entered_on,
       fu.user_name                                          AS entered_by,
       f.invoice_currency_code                               AS currency,
       f.invoice_amount                                      AS invoice_amount,
       DECODE(f.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', f.payment_status_flag)          AS payment_status,
       f.amount_kes                                          AS risk_amount_kes,
       f.invoice_id                                          AS invoice_id
FROM   flags f
CROSS  JOIN p
JOIN   ap_suppliers v   ON v.vendor_id  = f.vendor_id
LEFT   JOIN ap_terms ti ON ti.term_id   = f.terms_id
LEFT   JOIN ap_terms ts ON ts.term_id   = f.site_terms_id
LEFT   JOIN fnd_user fu ON fu.user_id   = f.created_by
WHERE  f.terms_date_accel_days > p.tol
OR     f.due_date_accel_days   > p.tol
OR     f.shorter_terms_days    > 0
ORDER  BY risk_amount_kes DESC;
