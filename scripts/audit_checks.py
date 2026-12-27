import pandas as pd
import numpy as np
from pathlib import Path

DATA_DIR = Path("data")
OUT_DIR = Path("output")
DATA_DIR.mkdir(exist_ok=True)
OUT_DIR.mkdir(exist_ok=True)

def generate_synthetic_ledger(n_rows=300, seed=42):
    """Generates a deterministic, 100% fictional vendor ledger."""
    rng = np.random.default_rng(seed)
    vendors = [f"Vendor_{chr(65 + i)}" for i in range(15)]
    dates = pd.date_range("2026-07-01", "2026-12-20", freq="D")

    df = pd.DataFrame({
        "voucher_id": [f"VCH-{1000 + i}" for i in range(n_rows)],
        "vendor_name": rng.choice(vendors, size=n_rows),
        "invoice_no": [f"INV-{rng.integers(5000, 5400)}" for _ in range(n_rows)],
        "posting_date": rng.choice(dates, size=n_rows),
        "amount": np.round(rng.uniform(450, 12500, size=n_rows), 2),
        "approver_id": rng.choice(["USR_01", "USR_02", "USR_03", "USR_04"], size=n_rows),
        "currency": rng.choice(["KES", "KES", "USD"], size=n_rows),
    })

    # Plant realistic anomalies for demonstration
    # 1. Exact duplicates
    df.loc[10, ["vendor_name", "invoice_no", "posting_date", "amount"]] = ["Vendor_A", "INV-9991", pd.Timestamp("2026-09-08"), 4950.00]
    df.loc[11, ["vendor_name", "invoice_no", "posting_date", "amount"]] = ["Vendor_A", "INV-9991", pd.Timestamp("2026-09-08"), 4950.00]
    # 2. Split payments just below the approval threshold on the same day
    df.loc[20, ["vendor_name", "posting_date", "amount"]] = ["Vendor_B", pd.Timestamp("2026-09-12"), 4990.00]
    df.loc[21, ["vendor_name", "posting_date", "amount"]] = ["Vendor_B", pd.Timestamp("2026-09-12"), 4980.00]
    # 3. Weekend manual posting
    df.loc[30, ["vendor_name", "posting_date", "amount"]] = ["Vendor_C", pd.Timestamp("2026-09-13"), 8200.00]
    # 4. Round-sum high-value payment
    df.loc[40, ["vendor_name", "posting_date", "amount"]] = ["Vendor_D", pd.Timestamp("2026-09-03"), 10000.00]

    df.to_csv(DATA_DIR / "synthetic_vendor_ledger.csv", index=False)
    return df

def run_audit_tests(df, approval_threshold=5000.0):
    """Runs automated CAATs exception tests on the vendor ledger."""
    df = df.copy()
    df["posting_date"] = pd.to_datetime(df["posting_date"])

    # 1. Exact Duplicate Invoice (Vendor + Invoice No + Amount)
    exact_dups = df[df.duplicated(subset=["vendor_name", "invoice_no", "amount"], keep=False)].copy()
    exact_dups["audit_flag"] = "Exact Duplicate Invoice"
    exact_dups["risk_level"] = "High"

    # 2. Split Payments Below Approval Threshold (same vendor, same day, 90%–99.9% of limit)
    near_limit = df[(df["amount"] >= approval_threshold * 0.90) & (df["amount"] < approval_threshold)]
    split_flags = near_limit[near_limit.duplicated(subset=["vendor_name", "posting_date"], keep=False)].copy()
    split_flags["audit_flag"] = "Potential Split Payment"
    split_flags["risk_level"] = "High"

    # 3. Weekend Manual Postings (Sat=5, Sun=6)
    weekend_posts = df[df["posting_date"].dt.dayofweek >= 5].copy()
    weekend_posts["audit_flag"] = "Weekend Posting"
    weekend_posts["risk_level"] = "Medium"

    # 4. Large Round-Sum Payments (>= threshold and exact multiple of 1,000)
    round_sums = df[(df["amount"] >= approval_threshold) & (df["amount"] % 1000 == 0)].copy()
    round_sums["audit_flag"] = "Round-Sum High-Value Payment"
    round_sums["risk_level"] = "Low"

    exceptions = pd.concat([exact_dups, split_flags, weekend_posts, round_sums], ignore_index=True)
    return exceptions

if __name__ == "__main__":
    ledger = generate_synthetic_ledger()
    findings = run_audit_tests(ledger)
    output_path = OUT_DIR / "audit_exception_report.xlsx"

    with pd.ExcelWriter(output_path, engine="openpyxl") as writer:
        summary = (
            findings.groupby(["audit_flag", "risk_level"], as_index=False)
            .agg(exception_count=("voucher_id", "count"), total_value=("amount", "sum"))
        )
        summary.to_excel(writer, sheet_name="Summary", index=False)
        findings.to_excel(writer, sheet_name="Exceptions", index=False)
        ledger.to_excel(writer, sheet_name="Raw_Ledger", index=False)

    print(f"Audit complete: {len(findings)} exceptions exported to {output_path}")
