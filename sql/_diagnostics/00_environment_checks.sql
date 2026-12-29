/* ============================================================================
   00  ENVIRONMENT CHECKS - run once in SQL Developer (F5, "Run Script")
   ----------------------------------------------------------------------------
   Not part of the monthly run. These read-only queries confirm the
   assumptions the AP tests make about target ERP Oracle EBS set-up and give you
   the values to put in config.py. Re-run after an EBS upgrade.
   ============================================================================ */

-- 1. Database version. LISTAGG ... WITHIN GROUP needs 11gR2+; the tests do not
--    use LISTAGG(DISTINCT), which would need 19c.
SELECT banner FROM v$version;

-- 2. Database clock. AP19 assumes creation_date is East Africa Time (UTC+3).
--    If SYSDATE is 3 hours behind your wall clock, the DB runs on UTC: shift
--    work_start_hour / work_end_hour in config.py by -3.
SELECT TO_CHAR(SYSDATE, 'YYYY-MM-DD HH24:MI:SS') AS db_sysdate,
       SYSTIMESTAMP                                AS db_systimestamp,
       DBTIMEZONE                                  AS db_timezone
FROM   dual;

-- 3. Functional currency per ledger (amounts labelled _KES assume KES) and
--    operating units (org_id values that appear in the outputs).
SELECT name, currency_code FROM gl_ledgers ORDER BY name;
SELECT organization_id AS org_id, name FROM hr_operating_units ORDER BY organization_id;

-- 4. Supplier types in use -> excluded_vendor_types in config.py
SELECT NVL(vendor_type_lookup_code, '(none)') AS vendor_type, COUNT(*) AS suppliers
FROM   ap_suppliers
GROUP  BY vendor_type_lookup_code
ORDER  BY suppliers DESC;

-- 5. Invoice sources and the users keying invoices at night/weekends in the
--    last 6 months -> excluded_invoice_sources / excluded_entry_users (AP19).
--    Exclude only genuine system or interface accounts.
SELECT NVL(source, '(none)') AS invoice_source, COUNT(*) AS invoices
FROM   ap_invoices_all
WHERE  creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -6)
GROUP  BY source
ORDER  BY invoices DESC;

SELECT fu.user_name,
       COUNT(*) AS invoices_keyed,
       SUM(CASE WHEN TO_NUMBER(TO_CHAR(i.creation_date, 'HH24')) NOT BETWEEN 7 AND 18
                  OR TRUNC(i.creation_date) - TRUNC(i.creation_date, 'IW') = 6
                THEN 1 ELSE 0 END) AS off_hours_or_sunday
FROM   ap_invoices_all i
LEFT   JOIN fnd_user fu ON fu.user_id = i.created_by
WHERE  i.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -6)
GROUP  BY fu.user_name
ORDER  BY off_hours_or_sunday DESC;

-- 6. Hold and release codes used in the last 12 months -> matching_hold_codes
--    and system_release_codes (AP13). Codes released mostly by the AutoApproval
--    / system user are automatic; codes released by named AP users are manual.
SELECT h.hold_lookup_code,
       NVL(h.release_lookup_code, '(still open)') AS release_lookup_code,
       fu.user_name                               AS released_by,
       COUNT(*)                                   AS holds
FROM   ap_holds_all h
LEFT   JOIN fnd_user fu ON fu.user_id = h.last_updated_by
WHERE  h.hold_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY h.hold_lookup_code, h.release_lookup_code, fu.user_name
ORDER  BY h.hold_lookup_code, holds DESC;

-- 7. Terms-date basis on active supplier sites (AP17 only flags a terms date
--    before the invoice date on "Invoice" basis sites).
SELECT NVL(terms_date_basis, '(none)') AS terms_date_basis, COUNT(*) AS sites
FROM   ap_supplier_sites_all
WHERE  NVL(inactive_date, SYSDATE + 1) > SYSDATE
GROUP  BY terms_date_basis
ORDER  BY sites DESC;

-- 8. Bank account storage. If bank_account_num shows XXXX-style masks for most
--    rows, Oracle Payments encryption is on: switch AP21 to bank_account_num_hash1.
SELECT CASE WHEN REGEXP_LIKE(bank_account_num, '^[X*]+') THEN 'Masked'
            ELSE 'Clear' END AS storage, COUNT(*) AS accounts
FROM   iby_ext_bank_accounts
GROUP  BY CASE WHEN REGEXP_LIKE(bank_account_num, '^[X*]+') THEN 'Masked'
               ELSE 'Clear' END;

-- 9. Is AuditTrail switched on for supplier / bank tables? If yes, the shadow
--    table (e.g. IBY_EXT_BANK_ACCOUNTS_A) shows old vs new account numbers for
--    every AP14 hit. (Fixed: the original join omitted table_app_id.)
SELECT a.group_name, ft.table_name, a.state
FROM   fnd_audit_groups a
JOIN   fnd_audit_tables fat ON fat.audit_group_id = a.audit_group_id
                           AND fat.audit_group_app_id = a.application_id
JOIN   fnd_tables ft        ON ft.table_id        = fat.table_id
                           AND ft.application_id  = fat.table_app_id
WHERE  ft.table_name IN ('IBY_EXT_BANK_ACCOUNTS', 'AP_SUPPLIERS',
                         'AP_SUPPLIER_SITES_ALL', 'AP_INVOICES_ALL');

-- 10. PO line types and purchase basis (AP10 treats purchase_basis = GOODS as
--     goods). Confirm services line types are not marked GOODS.
SELECT line_type_id, line_type, purchase_basis, order_type_lookup_code
FROM   po_line_types
ORDER  BY line_type_id;

-- 11. How goods POs are set up: receipt-required (3-way) vs not (2-way), last
--     12 months. A large 2-way GOODS population is itself a finding.
--     (Fixed 14-Oct: NULL and 'N' flags were grouped separately. Section D of
--     01_followup_checks.sql gives a fuller breakdown.)
SELECT plt.purchase_basis,
       NVL(ll.receipt_required_flag, 'N')    AS receipt_required,
       NVL(ll.inspection_required_flag, 'N') AS inspection_required,
       COUNT(*)                              AS shipments
FROM   po_line_locations_all ll
JOIN   po_lines_all pl   ON pl.po_line_id    = ll.po_line_id
JOIN   po_line_types plt ON plt.line_type_id = pl.line_type_id
WHERE  ll.creation_date >= ADD_MONTHS(TRUNC(SYSDATE), -12)
GROUP  BY plt.purchase_basis, NVL(ll.receipt_required_flag, 'N'), NVL(ll.inspection_required_flag, 'N')
ORDER  BY plt.purchase_basis, shipments DESC;

-- 12. Where is the KRA PIN kept? (AP22 reads num_1099, then vat_registration_num)
SELECT COUNT(*)                     AS active_suppliers,
       COUNT(num_1099)              AS with_num_1099,
       COUNT(vat_registration_num)  AS with_vat_registration_num
FROM   ap_suppliers
WHERE  NVL(end_date_active, SYSDATE + 1) > SYSDATE;

