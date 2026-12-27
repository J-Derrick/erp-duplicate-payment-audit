/* ============================================================================
   AP03  Potential duplicate invoice - same number and amount, DIFFERENT supplier
   ----------------------------------------------------------------------------
   Finds     : Invoices entered in the period whose normalised invoice number,
               currency and amount match an invoice booked against another
               supplier record in the look-back window.
   Why       : One real supplier set up twice (or a look-alike record) lets the
               same invoice be paid once to each record. Oracle's duplicate
               check is per supplier, so it never sees this.
   Excludes  : Withholding Tax (AWT) and interest invoices Oracle creates itself
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, dup_lookback_days, dup_min_amount,
               xsup_min_invnum_length (ignore very short numbers like "12")
   Replaces  : new test
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                                 AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                             AS d_end_excl,
           TO_DATE(:start_date, 'YYYY-MM-DD') - TO_NUMBER(:dup_lookback_days) AS d_lookback,
           TO_NUMBER(:dup_min_amount)                                         AS min_amount,
           TO_NUMBER(:xsup_min_invnum_length)                                 AS min_len
    FROM   dual
),
inv AS (
    SELECT i.invoice_id,
           i.vendor_id,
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
    AND    i.invoice_amount <> 0
)
SELECT va.vendor_name                                        AS vendor_name,
       va.segment1                                           AS vendor_number,
       a.invoice_num                                         AS invoice_num,
       a.invoice_date                                        AS invoice_date,
       TRUNC(a.creation_date)                                AS entered_on,
       fa.user_name                                          AS entered_by,
       a.invoice_currency_code                               AS currency,
       a.invoice_amount                                      AS invoice_amount,
       DECODE(a.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', a.payment_status_flag)          AS payment_status,
       vb.vendor_name                                        AS match_vendor_name,
       vb.segment1                                           AS match_vendor_number,
       b.invoice_num                                         AS match_invoice_num,
       b.invoice_date                                        AS match_invoice_date,
       TRUNC(b.creation_date)                                AS match_entered_on,
       DECODE(b.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', b.payment_status_flag)          AS match_payment_status,
       CASE WHEN UPPER(NVL(va.num_1099, va.vat_registration_num))
               = UPPER(NVL(vb.num_1099, vb.vat_registration_num))
            THEN 'Y' ELSE 'N' END                            AS same_kra_pin,
       CASE WHEN a.payment_status_flag IN ('Y', 'P')
             AND b.payment_status_flag IN ('Y', 'P')
            THEN 'Y' ELSE 'N' END                            AS both_paid,
       a.amount_kes                                          AS risk_amount_kes,
       a.invoice_id                                          AS invoice_id,
       b.invoice_id                                          AS match_invoice_id
FROM   inv a
CROSS  JOIN p
JOIN   inv b
       ON  b.inv_num_norm          = a.inv_num_norm
       AND b.invoice_amount        = a.invoice_amount
       AND b.invoice_currency_code = a.invoice_currency_code
       AND b.vendor_id            <> a.vendor_id
       AND (   b.creation_date <  a.creation_date
            OR (b.creation_date = a.creation_date AND b.invoice_id < a.invoice_id))
JOIN   ap_suppliers va ON va.vendor_id = a.vendor_id
JOIN   ap_suppliers vb ON vb.vendor_id = b.vendor_id
LEFT   JOIN fnd_user fa ON fa.user_id = a.created_by
WHERE  a.creation_date >= p.d_start
AND    a.creation_date <  p.d_end_excl
AND    LENGTH(a.inv_num_norm) >= p.min_len
AND    ABS(a.amount_kes) >= p.min_amount
ORDER  BY risk_amount_kes DESC;
