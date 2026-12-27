/* ============================================================================
   AP16  Payments made well before the due date implied by the payment terms
   ----------------------------------------------------------------------------
   Finds     : Payments dated in the period, at or above the amount threshold,
               made at least N days before the due date RECALCULATED from the
               invoice date and the invoice's payment terms (ignoring the
               editable terms date and the stored due date). Shows Oracle's due
               date alongside and any discount taken.
   Why       : Early payment favours a supplier at the ERP environment's cash-flow expense and
               is a common kickback signal. Paying early to earn a prompt-
               payment discount is legitimate - check the discount column.
   Fixes     : 1) Terms lines are joined on sequence_num = payment_num. The old
                  join multiplied every schedule by every terms line on split-
                  installment terms (e.g. 50/50), duplicating rows.
               2) A minimum days-early and amount threshold: weekly pay runs
                  routinely pay a few days early, which drowned the real cases.
               3) Day-of-month terms are capped at month end (e.g. due day 31
                  in a 30-day month).
               Basing the calculation on invoice date (your design) is
               conservative: it never makes a payment look earlier than terms.
   Anchor    : ap_checks_all.check_date
   Binds     : start_date, end_date, early_pay_min_days, early_pay_min_amount,
               excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           TO_NUMBER(:early_pay_min_days)                                AS min_days,
           TO_NUMBER(:early_pay_min_amount)                              AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
),
pay AS (
    SELECT i.invoice_id,
           i.invoice_num,
           i.invoice_date,
           i.vendor_id,
           i.terms_id,
           i.invoice_currency_code,
           ps.payment_num,
           TRUNC(ps.due_date)                         AS oracle_due_date,
           c.check_id,
           c.check_number,
           TRUNC(c.check_date)                        AS payment_date,
           c.created_by                               AS pay_created_by,
           ip.amount                                  AS amount_paid,
           NVL(ip.payment_base_amount, ip.amount)     AS amount_kes,
           NVL(ip.discount_taken, 0)                  AS discount_taken,
           tl.due_days,
           tl.due_day_of_month,
           tl.due_months_forward
    FROM   ap_invoice_payments_all ip
    CROSS  JOIN p
    JOIN   ap_checks_all c             ON c.check_id    = ip.check_id
    JOIN   ap_invoices_all i           ON i.invoice_id  = ip.invoice_id
    JOIN   ap_payment_schedules_all ps ON ps.invoice_id = ip.invoice_id
                                      AND ps.payment_num = ip.payment_num
    LEFT   JOIN ap_terms_lines tl      ON tl.term_id      = i.terms_id
                                      AND tl.sequence_num = ps.payment_num
    WHERE  c.check_date >= p.d_start
    AND    c.check_date <  p.d_end_excl
    AND    c.void_date IS NULL
    AND    NVL(ip.reversal_flag, 'N') = 'N'
    AND    i.invoice_type_lookup_code <> 'PREPAYMENT'
),
calc AS (
    SELECT pay.invoice_id, pay.invoice_num, pay.invoice_date, pay.vendor_id, pay.terms_id,
           pay.invoice_currency_code, pay.payment_num, pay.oracle_due_date, pay.check_id,
           pay.check_number, pay.payment_date, pay.pay_created_by, pay.amount_paid,
           pay.amount_kes, pay.discount_taken,
           CASE
             WHEN pay.due_days IS NOT NULL
               THEN pay.invoice_date + pay.due_days
             WHEN pay.due_day_of_month IS NOT NULL
               THEN LEAST(ADD_MONTHS(TRUNC(pay.invoice_date, 'MM'), NVL(pay.due_months_forward, 0))
                            + pay.due_day_of_month - 1,
                          LAST_DAY(ADD_MONTHS(TRUNC(pay.invoice_date, 'MM'), NVL(pay.due_months_forward, 0))))
           END AS calc_due_date
    FROM   pay
)
SELECT v.vendor_name                                   AS vendor_name,
       v.segment1                                      AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')        AS vendor_type,
       c.invoice_num                                   AS invoice_num,
       c.invoice_date                                  AS invoice_date,
       t.name                                          AS payment_terms,
       c.calc_due_date                                 AS calculated_due_date,
       c.oracle_due_date                               AS oracle_due_date,
       c.payment_date                                  AS payment_date,
       c.calc_due_date - c.payment_date                AS days_paid_early,
       CASE WHEN c.oracle_due_date < c.calc_due_date
            THEN 'Y' ELSE 'N' END                      AS oracle_due_date_earlier,
       c.check_number                                  AS payment_doc_number,
       c.invoice_currency_code                         AS currency,
       c.amount_paid                                   AS amount_paid,
       c.discount_taken                                AS discount_taken,
       fp.user_name                                    AS payment_created_by,
       c.amount_kes                                    AS risk_amount_kes,
       c.invoice_id                                    AS invoice_id,
       c.check_id                                      AS check_id,
       c.payment_num                                   AS payment_num
FROM   calc c
CROSS  JOIN p
JOIN   ap_suppliers v  ON v.vendor_id = c.vendor_id
LEFT   JOIN ap_terms t ON t.term_id   = c.terms_id
LEFT   JOIN fnd_user fp ON fp.user_id = c.pay_created_by
WHERE  c.calc_due_date IS NOT NULL
AND    c.calc_due_date - c.payment_date >= p.min_days
AND    c.amount_kes >= p.min_amount
AND    INSTR(p.excl_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;
