# AP Continuous Monitoring SQL Library (`AP01`–`AP29`)

Sanitized Oracle E-Business Suite / ERP continuous-monitoring queries used by `erp-duplicate-payment-audit`.

## Control Domains

| Range | Domain | Scripts |
| :--- | :--- | :--- |
| `AP01`–`AP03` | Duplicate Invoices & Cross-Supplier Checks | `AP01_duplicate_invoice_number.sql` … `AP03_duplicate_across_suppliers.sql` |
| `AP04`–`AP08` | PO Governance, Split Orders & Non-PO Spend | `AP04_non_po_invoices.sql` … `AP08_split_non_po_invoices.sql` |
| `AP09`–`AP13` | 2/3/4-Way Matching, Pricing & Hold Releases | `AP09_billed_more_than_received.sql` … `AP13_matching_holds_released.sql` |
| `AP14`–`AP19` | Payment Timing, Terms & Posting Controls | `AP14_bank_account_change_before_payment.sql` … `AP19_off_hours_entries.sql` |
| `AP20`–`AP29` | Master Data, Bank/KRA PIN & Approval Limits | `AP20_round_sum_non_po_invoices.sql` … `AP29_payment_to_supplier_on_hold.sql` |

> **Note:** Queries are parameterized for portfolio/demo review; verify bind variables and local site/org filters before running against any environment.
