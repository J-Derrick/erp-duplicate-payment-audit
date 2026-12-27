import argparse
from pathlib import Path

import pandas as pd

from scripts.audit_checks import generate_synthetic_ledger, run_audit_tests


SAMPLE_DIR = Path("sample_output")


def build_demo(month: str) -> Path:
    ledger = generate_synthetic_ledger()
    month_start = pd.Period(month, freq="M").start_time
    month_end = pd.Period(month, freq="M").end_time
    month_ledger = ledger[
        (pd.to_datetime(ledger["posting_date"]) >= month_start)
        & (pd.to_datetime(ledger["posting_date"]) <= month_end)
    ].copy()
    findings = run_audit_tests(month_ledger)

    SAMPLE_DIR.mkdir(parents=True, exist_ok=True)
    report_path = SAMPLE_DIR / f"AP_Exceptions_{month}_SAMPLE.xlsx"
    register_path = SAMPLE_DIR / "ap_exception_register_SAMPLE.csv"
    preview_path = SAMPLE_DIR / f"Email_Preview_{month}_SAMPLE.html"

    summary = (
        findings.groupby(["audit_flag", "risk_level"], as_index=False)
        .agg(exception_count=("voucher_id", "count"), total_value=("amount", "sum"))
    )
    with pd.ExcelWriter(report_path, engine="openpyxl") as writer:
        summary.to_excel(writer, sheet_name="Summary", index=False)
        findings.to_excel(writer, sheet_name="Exceptions", index=False)
        month_ledger.to_excel(writer, sheet_name="Raw_Ledger", index=False)

    findings.to_csv(register_path, index=False)
    preview = findings[
        ["voucher_id", "vendor_name", "audit_flag", "risk_level", "amount"]
    ].head(20)
    preview_path.write_text(
        "<!doctype html><html><head><meta charset=\"utf-8\">"
        "<title>Synthetic AP Exceptions</title></head><body>"
        f"<h1>AP exception preview — {month}</h1>"
        "<p>Synthetic demonstration data only.</p>"
        f"<p>{len(findings)} control findings in this monthly sample.</p>"
        f"{preview.to_html(index=False, escape=True)}"
        "</body></html>",
        encoding="utf-8",
    )

    print(
        f"Demo complete for {month}: {len(month_ledger)} ledger rows, "
        f"{len(findings)} findings. Report: {report_path}"
    )
    return report_path


def main() -> None:
    parser = argparse.ArgumentParser(description="Run the synthetic AP audit demo.")
    parser.add_argument("--demo", action="store_true", help="run using synthetic data")
    parser.add_argument("--month", default="2026-09", help="report month in YYYY-MM format")
    args = parser.parse_args()
    if not args.demo:
        parser.error("this repository supports synthetic demo mode only; pass --demo")
    try:
        pd.Period(args.month, freq="M")
    except (ValueError, TypeError) as error:
        parser.error(f"invalid --month {args.month!r}; expected YYYY-MM ({error})")
    build_demo(args.month)


if __name__ == "__main__":
    main()
