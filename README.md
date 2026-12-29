# ERP AP Continuous Monitoring (`AP01`–`AP31`)

Accounts-payable audit and continuous-monitoring toolkit built around **31 SQL control checks**, **5 scrubbed diagnostic scripts**, and a **deterministic synthetic demo**. It is designed for Internal Audit teams, ERP/finance analysts, and consulting reviewers who want to inspect control logic without exposing production ledgers.

![AP Continuous Monitoring Showcase](assets/hero_showcase.png)

## What This Covers
- **Duplicate & split-payment risk:** Exact/near-duplicate invoices, same-day threshold clustering, and cross-vendor anomalies.
- **Procure-to-pay & DOA controls:** Non-PO spend, match tolerances, and approval-authority checks (`AP01`–`AP31`).
- **Pre-payment hygiene:** Bank-detail change windows, off-hours postings, holds, and unapplied prepayments.

## Repository Layout
| Path | Purpose | Status |
| :--- | :--- | :--- |
| `main.py` | CLI runner for synthetic demo and sample export generation | Runnable locally |
| `sql/AP01_*.sql` – `sql/AP31_*.sql` | Control query catalog (ERP/SQL reference) | Reference SQL |
| `sql/_diagnostics/` | Environment, DOA matrix, and follow-up templates (scrubbed) | Sanitized |
| `scripts/build_showcase_assets.py` | Generates `assets/hero_showcase.png` | Runnable locally |
| `docs/showcase.md` | Secondary visuals, triage notes, and run caveats | Documentation |

## Quick Start
```powershell
uv venv .venv
uv pip install --python .\.venv\Scripts\python.exe -r requirements.txt
.\.venv\Scripts\python.exe .\main.py --demo --month 2025-01
.\.venv\Scripts\python.exe .\scripts\build_showcase_assets.py
