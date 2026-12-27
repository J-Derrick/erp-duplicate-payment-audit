from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd


ASSET_DIR = Path("assets")
LEDGER_PATH = Path("data/synthetic_vendor_ledger.csv")
REGISTER_PATH = Path("sample_output/ap_exception_register_SAMPLE.csv")


def save_exception_charts() -> None:
    ASSET_DIR.mkdir(parents=True, exist_ok=True)
    ledger = pd.read_csv(LEDGER_PATH, parse_dates=["posting_date"])
    findings = pd.read_csv(REGISTER_PATH)

    severity = (
        findings.groupby(["audit_flag", "risk_level"]).size().unstack(fill_value=0)
    )
    severity = severity.reindex(columns=["High", "Medium", "Low"], fill_value=0)
    ax = severity.plot(
        kind="bar",
        stacked=True,
        color={"High": "#b42318", "Medium": "#f79009", "Low": "#1570ef"},
        figsize=(10, 5),
    )
    ax.set(title="Synthetic findings by control and severity", xlabel="", ylabel="Findings")
    ax.tick_params(axis="x", labelrotation=20)
    ax.legend(title="Risk level")
    ax.figure.tight_layout()
    ax.figure.savefig(ASSET_DIR / "exceptions_by_severity.png", dpi=160)
    plt.close(ax.figure)

    top_amounts = (
        findings.groupby("audit_flag")["amount"].sum().sort_values(ascending=True)
    )
    fig, ax = plt.subplots(figsize=(9, 4.5))
    top_amounts.plot(kind="barh", ax=ax, color="#175cd3")
    ax.set(title="Flagged value by control (findings may overlap)", xlabel="Amount (synthetic units)", ylabel="")
    fig.tight_layout()
    fig.savefig(ASSET_DIR / "flagged_amounts_by_control.png", dpi=160)
    plt.close(fig)

    activity = ledger.assign(month=ledger["posting_date"].dt.to_period("M"))
    first_month = activity.groupby("vendor_name")["month"].min()
    activity["activity_type"] = activity.apply(
        lambda row: "New vendor" if row["month"] == first_month[row["vendor_name"]] else "Repeat vendor",
        axis=1,
    )
    trend = activity.groupby(["month", "activity_type"]).size().unstack(fill_value=0)
    trend = trend.reindex(columns=["New vendor", "Repeat vendor"], fill_value=0)
    ax = trend.plot(
        kind="line",
        marker="o",
        color={"New vendor": "#12b76a", "Repeat vendor": "#6941c6"},
        figsize=(9, 4.5),
    )
    ax.set(title="Monthly new vs. repeat vendor activity", xlabel="Posting month", ylabel="Ledger rows")
    ax.figure.tight_layout()
    ax.figure.savefig(ASSET_DIR / "new_vs_repeat_vendor_trend.png", dpi=160)
    plt.close(ax.figure)

    print(f"Showcase charts written to {ASSET_DIR}/")


if __name__ == "__main__":
    save_exception_charts()
