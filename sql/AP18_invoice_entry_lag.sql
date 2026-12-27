/* ============================================================================
   AP18  Stale or future-dated invoices (entry lag)
   ----------------------------------------------------------------------------
   Finds     : Invoices entered in the period that were keyed more than N days
               after the invoice date (stale), or that carry an invoice date
               LATER than the day they were keyed (future-dated). Flags
               invoices whose GL date falls in a later month than the invoice
               date (cut-off indicator).
   Why       : Stale invoices are the classic home of duplicates, fabricated
               claims and unrecorded liabilities; future-dated invoices suggest
               documents prepared in advance or keyed before receipt.
   Fixes     : Merges "Delayed payments to invoices" (>30 days) and the entry-lag
               query, which returned the whole population with no filter.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, entry_lag_days, entry_lag_min_amount,
               excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           TO_NUMBER(:entry_lag_days)                                    AS max_lag,
           TO_NUMBER(:entry_lag_min_amount)                              AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')              AS vendor_type,
       i.invoice_num                                         AS invoice_num,
       i.invoice_date                                        AS invoice_date,
       TRUNC(i.creation_date)                                AS entered_on,
       TRUNC(i.creation_date) - i.invoice_date               AS entry_lag_days,
       CASE WHEN TRUNC(i.creation_date) < i.invoice_date
            THEN 'Future-dated invoice'
            ELSE 'Keyed more than ' || p.max_lag || ' days after invoice date'
       END                                                   AS exception_type,
       i.gl_date                                             AS gl_date,
       CASE WHEN TRUNC(i.invoice_date, 'MM') < TRUNC(i.gl_date, 'MM')
            THEN 'Y' ELSE 'N' END                            AS gl_in_later_month,
       fu.user_name                                          AS entered_by,
       i.source                                              AS invoice_source,
       i.description                                         AS description,
       i.invoice_currency_code                               AS currency,
       i.invoice_amount                                      AS invoice_amount,
       DECODE(i.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', i.payment_status_flag)          AS payment_status,
       NVL(i.base_amount, i.invoice_amount)                  AS risk_amount_kes,
       i.invoice_id                                          AS invoice_id
FROM   ap_invoices_all i
CROSS  JOIN p
JOIN   ap_suppliers v   ON v.vendor_id = i.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id  = i.created_by
WHERE  i.creation_date >= p.d_start
AND    i.creation_date <  p.d_end_excl
AND    i.cancelled_date IS NULL
AND    i.invoice_type_lookup_code <> 'PREPAYMENT'
AND    ABS(NVL(i.base_amount, i.invoice_amount)) >= p.min_amount
AND   (   TRUNC(i.creation_date) - i.invoice_date > p.max_lag
       OR TRUNC(i.creation_date) < i.invoice_date)
AND    INSTR(p.excl_types,
             ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
ORDER  BY entry_lag_days DESC;
