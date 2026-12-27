# ERP Duplicate-Payment & AP Anomaly Audit Automation

An automated **Python (`pandas` + `openpyxl`) & SQL** Computer-Assisted Audit Techniques (CAATs) toolkit built on a **100% synthetic vendor ledger**. Designed for Internal Audit, Finance Controls, and Forensic Analytics teams to flag payment leakage and control bypasses.

## Automated Audit Tests Included

| Test | Risk Level | Logic |
| :--- | :--- | :--- |
| **Exact Duplicate Invoices** | High | Same `vendor_name`, `invoice_no`, and `amount` posted multiple times. |
| **Split Payments Below Threshold** | High | Multiple same-day vouchers per vendor falling within 90%–99.9% of the approval limit (`5,000`). |
| **Weekend Manual Postings** | Medium | Vouchers posted on Saturday or Sunday outside normal AP operating hours. |
| **Round-Sum High-Value Payments** | Low | Payments `>= 5,000` that are exact multiples of `1,000`. |

## Quick Start

```bash
pip install pandas openpyxl
python3 scripts/audit_checks.py
```

Outputs:

- `data/synthetic_vendor_ledger.csv` — 300-row fictional AP ledger with planted anomalies.
- `output/audit_exception_report.xlsx` — Multi-tab Excel report (`Summary`, `Exceptions`, `Raw_Ledger`).

> **Disclaimer:** All data and identifiers in this repository are **100% synthetic** and generated strictly for portfolio demonstration.
