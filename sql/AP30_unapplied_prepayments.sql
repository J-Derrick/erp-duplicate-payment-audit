/* ============================================================================
   AP30  Prepayments paid but not applied
   ----------------------------------------------------------------------------
   NEW. Paid prepayments with a balance, older than prepay_age_days, and invoices
   of the same supplier paid afterwards WITHOUT any prepayment applied to them.
   Binds: start_date, end_date, prepay_age_days. Balance is as at the run date.
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl,
           TO_NUMBER(:prepay_age_days) AS age_days
    FROM   dual
),
pre AS (
    SELECT i.invoice_id, i.vendor_id, i.invoice_num, i.invoice_date, i.invoice_currency_code,
           i.invoice_amount, NVL(i.exchange_rate, 1) AS xrate, i.earliest_settlement_date,
           i.description, i.created_by,
           (SELECT MIN(c.check_date) FROM ap_invoice_payments_all ip
            JOIN   ap_checks_all c ON c.check_id = ip.check_id
            WHERE  ip.invoice_id = i.invoice_id AND c.void_date IS NULL
            AND    NVL(ip.reversal_flag, 'N') = 'N') AS paid_on,
           NVL(i.amount_paid, 0) AS amount_paid,
           NVL((SELECT -SUM(l.amount) FROM ap_invoice_lines_all l
                WHERE  l.prepay_invoice_id = i.invoice_id AND l.line_type_lookup_code = 'PREPAY'
                AND    NVL(l.discarded_flag, 'N') = 'N'), 0) AS applied
    FROM   ap_invoices_all i
    WHERE  i.invoice_type_lookup_code = 'PREPAYMENT' AND i.cancelled_date IS NULL
)
SELECT v.vendor_name, v.segment1 AS vendor_number, NVL(v.vendor_type_lookup_code, '(none)') AS vendor_type,
       x.invoice_num, x.invoice_date, TRUNC(x.paid_on) AS payment_date, fu.user_name AS entered_by,
       x.description, x.earliest_settlement_date AS settlement_date,
       x.invoice_currency_code AS currency, x.amount_paid, x.applied AS amount_applied,
       x.amount_paid - x.applied AS unapplied_balance,
       TRUNC(p.d_end_excl - 1) - TRUNC(x.paid_on) AS days_outstanding,
       (SELECT COUNT(DISTINCT s.invoice_id)
        FROM   ap_invoices_all s
        JOIN   ap_invoice_payments_all ip ON ip.invoice_id = s.invoice_id AND NVL(ip.reversal_flag, 'N') = 'N'
        JOIN   ap_checks_all c ON c.check_id = ip.check_id AND c.void_date IS NULL
        WHERE  s.vendor_id = x.vendor_id AND s.invoice_type_lookup_code = 'STANDARD'
        AND    s.cancelled_date IS NULL AND s.invoice_currency_code = x.invoice_currency_code
        AND    c.check_date > x.paid_on
        AND    NOT EXISTS (SELECT 1 FROM ap_invoice_lines_all l
                           WHERE l.invoice_id = s.invoice_id AND l.line_type_lookup_code = 'PREPAY')
       ) AS later_invoices_paid_in_full,
       (x.amount_paid - x.applied) * x.xrate AS risk_amount_kes,
       x.invoice_id
FROM   pre x
CROSS  JOIN p
JOIN   ap_suppliers v ON v.vendor_id = x.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id = x.created_by
WHERE  x.paid_on <= p.d_end_excl - p.age_days
AND    x.amount_paid - x.applied > 1
ORDER  BY risk_amount_kes DESC;
