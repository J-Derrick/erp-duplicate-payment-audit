/* ============================================================================
   AP31  Supplier sites on hold - reconciliation list
   ----------------------------------------------------------------------------
   NEW. Every site held today, for matching against the KRA notices received and
   revoked. Finds holds with no reason, and holds that may be stale.
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')     AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1 AS d_end_excl
    FROM   dual
)
SELECT v.vendor_name, v.segment1 AS vendor_number, ss.vendor_site_code AS site_code,
       NVL(v.num_1099, v.vat_registration_num) AS kra_pin,
       NVL(ss.hold_all_payments_flag, 'N') AS hold_all_payments,
       NVL(ss.hold_future_payments_flag, 'N') AS hold_unvalidated_invoices,
       NVL(ss.hold_reason, '(no reason given)') AS hold_reason,
       CASE WHEN UPPER(ss.hold_reason) LIKE '%KRA%' OR UPPER(ss.hold_reason) LIKE '%AGENCY%'
            THEN 'Y' ELSE 'N' END AS kra_or_agency_notice,
       TRUNC(ss.last_update_date) AS site_last_changed, fu.user_name AS last_changed_by,
       TRUNC(p.d_end_excl - 1) - TRUNC(ss.last_update_date) AS days_since_change,
       (SELECT MAX(i.invoice_date) FROM ap_invoices_all i
        WHERE  i.vendor_site_id = ss.vendor_site_id AND i.cancelled_date IS NULL) AS last_invoice_date,
       (SELECT MAX(c.check_date) FROM ap_checks_all c
        WHERE  c.vendor_site_id = ss.vendor_site_id AND c.void_date IS NULL) AS last_payment_date,
       0 AS risk_amount_kes, ss.vendor_site_id
FROM   ap_supplier_sites_all ss
CROSS  JOIN p
JOIN   ap_suppliers v ON v.vendor_id = ss.vendor_id
LEFT   JOIN fnd_user fu ON fu.user_id = ss.last_updated_by
WHERE  (NVL(ss.hold_all_payments_flag, 'N') = 'Y' OR NVL(ss.hold_future_payments_flag, 'N') = 'Y')
AND    NVL(ss.inactive_date, SYSDATE + 1) > SYSDATE
ORDER  BY kra_or_agency_notice DESC, v.vendor_name;
