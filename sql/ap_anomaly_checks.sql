-- Automated Accounts Payable Anomaly Detection Queries (Standard SQL / PostgreSQL)
-- 100% synthetic schema: synthetic_vendor_ledger

-- 1. Exact Duplicate Invoices
SELECT vendor_name, invoice_no, amount, COUNT(*) AS dup_count
FROM synthetic_vendor_ledger
GROUP BY vendor_name, invoice_no, amount
HAVING COUNT(*) > 1;

-- 2. Potential Split Payments Below Approval Threshold (5,000)
SELECT vendor_name, posting_date, COUNT(*) AS txn_count, SUM(amount) AS total_day_value
FROM synthetic_vendor_ledger
WHERE amount >= 4500 AND amount < 5000
GROUP BY vendor_name, posting_date
HAVING COUNT(*) > 1;

-- 3. Weekend Postings (ISO: 6 = Saturday, 7 = Sunday)
SELECT voucher_id, vendor_name, invoice_no, posting_date, amount, approver_id
FROM synthetic_vendor_ledger
WHERE EXTRACT(ISODOW FROM posting_date) IN (6, 7)
ORDER BY posting_date DESC;
