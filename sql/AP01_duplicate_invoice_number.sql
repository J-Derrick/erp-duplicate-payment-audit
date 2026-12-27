/* ============================================================================
   AP01  Potential duplicate invoice - same supplier, same normalised number
   ----------------------------------------------------------------------------
   Finds     : Invoices ENTERED in the review period whose invoice number, after
               removing spaces, dashes, slashes, dots and leading zeros, matches
               another invoice of the same supplier entered in the look-back
               window. Catches INV-0123 / INV0123 / inv 123 / 0000123 vs 123.
   Why       : Oracle only blocks an identical invoice number per supplier, so
               formatting variants pass straight through to payment.
   Excludes  : Withholding Tax (AWT) and interest invoices Oracle creates itself
   Anchor    : ap_invoices_all.creation_date (date keyed into Oracle), so a
               back-dated invoice is still tested in the month it was keyed.
   Binds     : start_date, end_date (YYYY-MM-DD text), dup_lookback_days
   Replaces  : "Potential Duplicates" (AP_Scripts_Jan_to_Jul_2026.sql) and
               "Exact Duplicates" (AP_recovery_2.sql)
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                                 AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                             AS d_end_excl,
           TO_DATE(:start_date, 'YYYY-MM-DD') - TO_NUMBER(:dup_lookback_days) AS d_lookback
    FROM   dual
),
inv AS (
    SELECT i.invoice_id,
           i.vendor_id,
           i.org_id,
           i.invoice_num,
           i.invoice_date,
           i.creation_date,
           i.created_by,
           i.invoice_currency_code,
           i.invoice_amount,
           NVL(i.base_amount, i.invoice_amount)                                 AS amount_kes,
           i.payment_status_flag,
           LTRIM(UPPER(REGEXP_REPLACE(i.invoice_num, '[^A-Za-z0-9]', '')), '0') AS inv_num_norm
    FROM   ap_invoices_all i
    CROSS  JOIN p
    WHERE  i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code NOT IN ('AWT', 'INTEREST')   -- system-generated
    AND    i.creation_date >= p.d_lookback
    AND    i.creation_date <  p.d_end_excl
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       a.org_id                                              AS org_id,
       a.invoice_num                                         AS invoice_num,
       a.invoice_date                                        AS invoice_date,
       TRUNC(a.creation_date)                                AS entered_on,
       fa.user_name                                          AS entered_by,
       a.invoice_currency_code                               AS currency,
       a.invoice_amount                                      AS invoice_amount,
       DECODE(a.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', a.payment_status_flag)          AS payment_status,
       b.invoice_num                                         AS match_invoice_num,
       b.invoice_date                                        AS match_invoice_date,
       TRUNC(b.creation_date)                                AS match_entered_on,
       fb.user_name                                          AS match_entered_by,
       b.invoice_amount                                      AS match_invoice_amount,
       DECODE(b.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', b.payment_status_flag)          AS match_payment_status,
       CASE WHEN a.invoice_amount = b.invoice_amount
            THEN 'Y' ELSE 'N' END                            AS same_amount,
       CASE WHEN a.payment_status_flag IN ('Y', 'P')
             AND b.payment_status_flag IN ('Y', 'P')
            THEN 'Y' ELSE 'N' END                            AS both_paid,
       a.amount_kes                                          AS risk_amount_kes,
       a.invoice_id                                          AS invoice_id,
       b.invoice_id                                          AS match_invoice_id
FROM   inv a
CROSS  JOIN p
JOIN   inv b
       ON  b.vendor_id    = a.vendor_id
       AND b.inv_num_norm = a.inv_num_norm
       AND b.invoice_id  <> a.invoice_id
       AND SIGN(b.invoice_amount) = SIGN(a.invoice_amount)
       -- report each pair once: b is always the earlier-keyed invoice
       AND (   b.creation_date <  a.creation_date
            OR (b.creation_date = a.creation_date AND b.invoice_id < a.invoice_id))
JOIN   ap_suppliers v  ON v.vendor_id = a.vendor_id
LEFT   JOIN fnd_user fa ON fa.user_id = a.created_by
LEFT   JOIN fnd_user fb ON fb.user_id = b.created_by
WHERE  a.creation_date >= p.d_start
AND    a.creation_date <  p.d_end_excl
AND    a.inv_num_norm IS NOT NULL
ORDER  BY risk_amount_kes DESC;
