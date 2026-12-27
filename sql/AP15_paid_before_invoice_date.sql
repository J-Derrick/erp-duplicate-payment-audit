/* ============================================================================
   AP15  Payment dated before the invoice date
   ----------------------------------------------------------------------------
   Finds     : Non-void payments dated in the period that settle an invoice
               whose invoice date is LATER than the payment date (prepayments
               excluded, and supplier types in excluded_vendor_types skipped).
   Why       : Paying before the supplier has even issued the invoice means the
               invoice was raised to fit a payment already made, or the payment
               was made without supporting documents.
   Fixes     : vendor_type_lookup_code != 'EMPLOYEE' silently dropped every
               supplier with a BLANK vendor type (NULL != x is never true).
               NVL() now keeps them. Void payments and reversed payment lines
               are excluded.
   Anchor    : ap_checks_all.check_date
   Binds     : start_date, end_date, excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
)
SELECT v.vendor_name                                        AS vendor_name,
       v.segment1                                           AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')             AS vendor_type,
       i.invoice_num                                        AS invoice_num,
       i.invoice_date                                       AS invoice_date,
       TRUNC(i.creation_date)                               AS entered_on,
       fu.user_name                                         AS entered_by,
       c.check_number                                       AS payment_doc_number,
       TRUNC(c.check_date)                                  AS payment_date,
       i.invoice_date - TRUNC(c.check_date)                 AS days_paid_before_invoice_date,
       c.payment_method_code                                AS payment_method,
       c.currency_code                                      AS currency,
       ip.amount                                            AS amount_paid,
       fp.user_name                                         AS payment_created_by,
       i.description                                        AS description,
       NVL(ip.payment_base_amount, ip.amount)               AS risk_amount_kes,
       i.invoice_id                                         AS invoice_id,
       c.check_id                                           AS check_id
FROM   ap_invoice_payments_all ip
CROSS  JOIN p
JOIN   ap_checks_all c    ON c.check_id   = ip.check_id
JOIN   ap_invoices_all i  ON i.invoice_id = ip.invoice_id
JOIN   ap_suppliers v     ON v.vendor_id  = i.vendor_id
LEFT   JOIN fnd_user fu   ON fu.user_id   = i.created_by
LEFT   JOIN fnd_user fp   ON fp.user_id   = c.created_by
WHERE  c.check_date >= p.d_start
AND    c.check_date <  p.d_end_excl
AND    c.void_date IS NULL
AND    NVL(ip.reversal_flag, 'N') = 'N'
AND    i.invoice_type_lookup_code <> 'PREPAYMENT'
AND    TRUNC(c.check_date) < i.invoice_date
AND    INSTR(p.excl_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;
