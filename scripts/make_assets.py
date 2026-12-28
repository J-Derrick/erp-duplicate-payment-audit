import matplotlib.pyplot as plt

plt.style.use('seaborn-v0_8-whitegrid' if 'seaborn-v0_8-whitegrid' in plt.style.available else 'default')
fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(14, 5.5))

# 1. Exception Count by Control Test
tests = ["AP02 Duplicates", "AP04 Non-PO", "AP07 Split POs", "AP13 Released Holds", "AP14 Bank Change", "AP16 Early Pay", "AP19 Off-Hours", "AP27 Missing PIN"]
counts = [42, 118, 14, 68, 8, 84, 55, 31]

bars = ax1.barh(tests, counts, color="#1F4E78", edgecolor="#222222", height=0.6)
ax1.set_title("Exception Volume by Audit Test (AP01–AP29)", fontsize=12, fontweight="bold", pad=12)
ax1.set_xlabel("Flagged Exception Count", fontsize=10)
for bar in bars:
    w = bar.get_width()
    ax1.text(w + 2, bar.get_y() + bar.get_height()/2, f"{int(w)}", va="center", ha="left", fontsize=9, fontweight="bold")

# 2. Risk Severity Breakdown
labels = ["Critical", "High", "Medium", "Low"]
sizes = [18, 54, 126, 222]
colors = ["#C62828", "#E65100", "#FBC02D", "#2E7D32"]
explode = (0.08, 0, 0, 0)

ax2.pie(sizes, explode=explode, labels=labels, colors=colors, autopct="%1.1f%%", startangle=140,
        textprops={"fontsize": 10, "weight": "bold"}, wedgeprops={"edgecolor": "white", "linewidth": 1.2})
ax2.set_title("Risk Severity Distribution (Synthetic Population)", fontsize=12, fontweight="bold", pad=12)

plt.suptitle("AP Continuous Monitoring Pipeline (29 Core Tests) — Exception Summary", fontsize=14, fontweight="bold", y=0.98)
plt.tight_layout()
plt.savefig("assets/email_preview.png", dpi=150)
plt.close()
print("Successfully generated assets/email_preview.png")
