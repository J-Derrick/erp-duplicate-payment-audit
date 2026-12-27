/* ============================================================================
   AP02  Potential duplicate invoice - same supplier, amount and invoice date,
         different invoice number
   ----------------------------------------------------------------------------
   Finds     : Invoices entered in the period that share supplier, currency,
               amount and invoice date with another invoice of that supplier
               in the look-back window, but carry a different invoice number
               (a typo or a re-keyed copy with a new reference).
   Why       : The fuzzy number match in AP01 cannot catch a duplicate whose
               reference was re-typed. Amount + date is the second fingerprint.
   Excludes  : Withholding Tax (AWT) and interest invoices Oracle creates itself;
               pairs where BOTH invoices are matched to receipts and the receipts
               differ - each has its own GRN, so they are separate deliveries
               (Sept-2026 first run: 253 pairs, mostly repeat deliveries at the
               same price on the same day).
   Flags     : PAIR_MATCHING = 'Same receipt billed twice' when both invoices are
               matched to the same receipt line - the strongest duplicate signal.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, dup_lookback_days, dup_min_amount,
               excluded_vendor_types (comma list, e.g. TAX AUTHORITY,EMPLOYEE)
   Replaces  : new test (the old duplicate query grouped by description too,
               which hid exactly these cases)
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                                 AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                             AS d_end_excl,
           TO_DATE(:start_date, 'YYYY-MM-DD') - TO_NUMBER(:dup_lookback_days) AS d_lookback,
           TO_NUMBER(:dup_min_amount)                                         AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ','      AS excl_types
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
    AND    i.invoice_amount <> 0
),
pairs AS (
    SELECT a.invoice_id            AS a_id,
           b.invoice_id            AS b_id,
           a.vendor_id,
           a.org_id,
           a.invoice_num,
           a.invoice_date,
           a.creation_date,
           a.created_by,
           a.invoice_currency_code,
           a.invoice_amount,
           a.amount_kes,
           a.payment_status_flag,
           b.invoice_num           AS b_invoice_num,
           b.creation_date         AS b_creation_date,
           b.created_by            AS b_created_by,
           b.payment_status_flag   AS b_payment_status_flag
    FROM   inv a
    CROSS  JOIN p
    JOIN   inv b
           ON  b.vendor_id             = a.vendor_id
           AND b.invoice_date          = a.invoice_date
           AND b.invoice_amount        = a.invoice_amount
           AND b.invoice_currency_code = a.invoice_currency_code
           AND b.invoice_id           <> a.invoice_id
           AND NVL(b.inv_num_norm, '#') <> NVL(a.inv_num_norm, '#')
           AND (   b.creation_date <  a.creation_date
                OR (b.creation_date = a.creation_date AND b.invoice_id < a.invoice_id))
    JOIN   ap_suppliers v ON v.vendor_id = a.vendor_id
    WHERE  a.creation_date >= p.d_start
    AND    a.creation_date <  p.d_end_excl
    AND    ABS(a.amount_kes) >= p.min_amount
    AND    INSTR(p.excl_types,
                 ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
),
rcv AS (
    SELECT l.invoice_id,
           COUNT(l.rcv_transaction_id) AS rcv_lines
    FROM   ap_invoice_lines_all l
    WHERE  l.invoice_id IN (SELECT a_id FROM pairs UNION SELECT b_id FROM pairs)
    GROUP  BY l.invoice_id
),
shared AS (
    SELECT DISTINCT pr.a_id, pr.b_id
    FROM   pairs pr
    JOIN   ap_invoice_lines_all la ON la.invoice_id = pr.a_id
                                  AND la.rcv_transaction_id IS NOT NULL
    JOIN   ap_invoice_lines_all lb ON lb.invoice_id = pr.b_id
                                  AND lb.rcv_transaction_id = la.rcv_transaction_id
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')              AS vendor_type,
       x.org_id                                              AS org_id,
       x.invoice_num                                         AS invoice_num,
       x.invoice_date                                        AS invoice_date,
       TRUNC(x.creation_date)                                AS entered_on,
       fa.user_name                                          AS entered_by,
       x.invoice_currency_code                               AS currency,
       x.invoice_amount                                      AS invoice_amount,
       DECODE(x.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', x.payment_status_flag)          AS payment_status,
       x.b_invoice_num                                       AS match_invoice_num,
       TRUNC(x.b_creation_date)                              AS match_entered_on,
       fb.user_name                                          AS match_entered_by,
       DECODE(x.b_payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', x.b_payment_status_flag)        AS match_payment_status,
       CASE WHEN sh.a_id IS NOT NULL                         THEN 'Same receipt billed twice'
            WHEN NVL(ra.rcv_lines, 0) > 0
              OR NVL(rb.rcv_lines, 0) > 0                    THEN 'Only one receipt-matched'
            ELSE 'Neither receipt-matched' END               AS pair_matching,
       CASE WHEN x.payment_status_flag IN ('Y', 'P')
             AND x.b_payment_status_flag IN ('Y', 'P')
            THEN 'Y' ELSE 'N' END                            AS both_paid,
       x.amount_kes                                          AS risk_amount_kes,
       x.a_id                                                AS invoice_id,
       x.b_id                                                AS match_invoice_id
FROM   pairs x
JOIN   ap_suppliers v   ON v.vendor_id   = x.vendor_id
LEFT   JOIN rcv ra      ON ra.invoice_id = x.a_id
LEFT   JOIN rcv rb      ON rb.invoice_id = x.b_id
LEFT   JOIN shared sh   ON sh.a_id = x.a_id AND sh.b_id = x.b_id
LEFT   JOIN fnd_user fa ON fa.user_id    = x.created_by
LEFT   JOIN fnd_user fb ON fb.user_id    = x.b_created_by
-- drop pairs where each invoice has its own, different receipt (separate deliveries)
WHERE  sh.a_id IS NOT NULL
OR     NOT (NVL(ra.rcv_lines, 0) > 0 AND NVL(rb.rcv_lines, 0) > 0)
ORDER  BY risk_amount_kes DESC;
