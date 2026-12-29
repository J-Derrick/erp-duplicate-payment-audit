from pathlib import Path
import matplotlib.pyplot as plt
import numpy as np

out_dir = Path("assets")
out_dir.mkdir(parents=True, exist_ok=True)

plt.rcParams.update({
    "figure.facecolor": "#0B1120",
    "axes.facecolor": "#111827",
    "axes.edgecolor": "#1F2937",
    "axes.labelcolor": "#E5E7EB",
    "xtick.color": "#9CA3AF",
    "ytick.color": "#9CA3AF",
    "text.color": "#F9FAFB",
    "font.size": 10,
})

fig = plt.figure(figsize=(14, 7.8), dpi=180)
gs = fig.add_gridspec(2, 2, height_ratios=[1.15, 1], hspace=0.38, wspace=0.22,
                      left=0.06, right=0.96, top=0.82, bottom=0.10)

# Header
fig.text(0.06, 0.93, "AP CONTINUOUS MONITORING  |  SYNTHETIC AUDIT SHOWCASE",
         fontsize=17, fontweight="bold", color="#F9FAFB")
fig.text(0.06, 0.885, "31 SQL control checks (AP01-AP31) + 5 diagnostics  ·  Illustrative synthetic ledger (zero client/ERP data)",
         fontsize=10.5, color="#38BDF8")

# Panel 1: Flagged volume by control family
ax1 = fig.add_subplot(gs[0, 0])
families = ["AP30-31\nHolds/Prepay", "AP20-29\nMaster/Tax", "AP14-19\nBank/Timing",
            "AP09-13\n3-Way Match", "AP04-08\nPO/DOA Rules", "AP01-03\nDuplicates"]
counts = [7, 19, 11, 18, 22, 14]
colors = ["#60A5FA", "#38BDF8", "#FBBF24", "#F97316", "#EF4444", "#F43F5E"]
bars = ax1.barh(families, counts, color=colors, height=0.62)
ax1.set_title("Synthetic Flagged Exceptions by Control Family", loc="left", fontsize=11.5, fontweight="bold", pad=10)
ax1.set_xlabel("Flagged Records (Demo)")
ax1.grid(axis="x", linestyle="--", alpha=0.2)
ax1.set_axisbelow(True)
for b in bars:
    w = b.get_width()
    ax1.text(w + 0.6, b.get_y() + b.get_height()/2, f"{int(w)}", va="center", fontsize=9.5, color="#F9FAFB")

# Panel 2: Severity donut-style bar / breakdown
ax2 = fig.add_subplot(gs[0, 1])
sev_labels = ["Critical\n(Bank/Dup)", "High\n(Match/DOA)", "Medium\n(Timing/Holds)", "Low\n(Rounding)"]
sev_vals = [18, 34, 24, 15]
sev_cols = ["#EF4444", "#F97316", "#EAB308", "#38BDF8"]
x = np.arange(len(sev_labels))
b2 = ax2.bar(x, sev_vals, color=sev_cols, width=0.55)
ax2.set_xticks(x)
ax2.set_xticklabels(sev_labels, fontsize=9)
ax2.set_title("Triage Queue Distribution (Illustrative)", loc="left", fontsize=11.5, fontweight="bold", pad=10)
ax2.set_ylabel("Items in Queue")
ax2.grid(axis="y", linestyle="--", alpha=0.2)
ax2.set_axisbelow(True)
for rect in b2:
    h = rect.get_height()
    ax2.text(rect.get_x() + rect.get_width()/2, h + 0.8, f"{int(h)}", ha="center", fontsize=9.5)

# Panel 3: Monthly trend (spanning bottom row)
ax3 = fig.add_subplot(gs[1, :])
months = ["Apr", "May", "Jun", "Jul", "Aug", "Sep"]
t_idx = np.arange(len(months))
repeat_v = np.array([42, 45, 44, 49, 47, 52])
new_v = np.array([8, 11, 7, 13, 9, 12])
ax3.plot(t_idx, repeat_v, marker="o", linewidth=2.4, color="#38BDF8", label="Active Repeat Vendors")
ax3.plot(t_idx, new_v, marker="s", linewidth=2.4, color="#34D399", label="Newly Onboarded Vendors")
ax3.fill_between(t_idx, new_v, color="#34D399", alpha=0.12)
ax3.set_xticks(t_idx)
ax3.set_xticklabels(months)
ax3.set_title("Vendor Onboarding vs. Repeat Activity (Synthetic Trend)", loc="left", fontsize=11.5, fontweight="bold", pad=10)
ax3.set_ylabel("Vendor Count")
ax3.grid(True, linestyle="--", alpha=0.2)
ax3.legend(frameon=False, loc="upper left")

fig.savefig(out_dir / "hero_showcase.png", dpi=180, facecolor=fig.get_facecolor())
plt.close(fig)
print("Wrote assets/hero_showcase.png")
