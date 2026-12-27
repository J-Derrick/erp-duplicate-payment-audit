# AP Continuous Monitoring — Synthetic Demo

A compact, runnable accounts-payable audit demo using a deterministic, entirely fictional vendor ledger. It showcases repeatable Python controls, PostgreSQL-style queries, and review-ready sample exports without requiring access to an ERP or real company data.

## Showcase

All charts below are generated from the synthetic ledger and September 2026 demo findings.

![Exception findings by control and severity](assets/exceptions_by_severity.png)

![Flagged amount by control](assets/flagged_amounts_by_control.png)

![Monthly new and repeat vendor activity](assets/new_vs_repeat_vendor_trend.png)

## Quick Start

```bash
python -m pip install -r requirements.txt
python main.py --demo --month 2026-09
```

The demo writes:

- `data/synthetic_vendor_ledger.csv` — deterministic 300-row fictional ledger.
- `sample_output/AP_Exceptions_2026-09_SAMPLE.xlsx` — Summary, Exceptions, and Raw Ledger worksheets.
- `sample_output/ap_exception_register_SAMPLE.csv` — flat exception register.
- `sample_output/Email_Preview_2026-09_SAMPLE.html` — local, synthetic preview (not sent).

Rebuild the images after running the demo:

```bash
python scripts/build_showcase_assets.py
```

## Implemented AP Control Domains

The current demo implements four controls:

| Control domain | Detection | Risk |
| --- | --- | --- |
| Duplicate invoices | Same vendor, invoice number, and amount | High |
| Potential split payments | Multiple same-vendor, same-day payments in the 90%-to-under-100% threshold band | High |
| Weekend postings | Posting date is Saturday or Sunday | Medium |
| Round-sum high-value payments | Amount at or above the threshold and an exact multiple of 1,000 | Low |

The threshold is 5,000 synthetic currency units. The sample ledger contains KES and USD labels, so amounts are illustrative and are not converted or aggregated across currencies.

## Pipeline and Integration Scope

The demo flow is synthetic data generation → four exception checks → Excel/CSV/HTML sample exports → chart generation. SQL examples for duplicate, split-payment, and weekend controls are in [`sql/ap_anomaly_checks.sql`](sql/ap_anomaly_checks.sql).

This checkout does **not** contain an AP01–AP29 control catalog, a fault-tolerant production engine, a review-feedback workflow, `export_idea_sql.py`, or alert transports (email, Teams, or otherwise). The HTML file is a local preview only; no messages are sent. Those capabilities should be added only with approved control definitions and transport/configuration requirements.

## Synthetic-Data Disclaimer

All records, vendor names, voucher IDs, approver IDs, and findings are **100% synthetic** and generated for demonstration. No company, employee, customer, supplier, or production ERP data is used. Do not treat demo findings as evidence of actual fraud or control failure.
