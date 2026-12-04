"""ReCampus 데이터 분석·시각화 + 결과 검증 (pandas, matplotlib)

1) 통계 SQL(서비스 계층의 대시보드 쿼리)을 실행해 그래프를 만든다.
2) 같은 지표를 원본 테이블을 pandas로 읽어 '다른 방법으로' 다시 계산하고, SQL 결과와 일치하는지 검증한다.
3) 포인트 적립 상한(1,000P) 정책의 효과를 분석한다.
실행: python3 analysis/analyze.py  → analysis/figures/*.png, logs/10_analysis.log
"""
import sys
from pathlib import Path
import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from app import db, service  # noqa: E402

plt.rcParams.update({"font.family": "Noto Sans KR", "font.size": 10, "axes.spines.top": False,
                     "axes.spines.right": False, "axes.titleweight": "bold", "axes.titlesize": 11,
                     "figure.dpi": 150, "axes.unicode_minus": False})
C1, C2, C3, GRAY = "#2F6B9A", "#E08A3C", "#3A9D7A", "#9AA4AE"
FIG = ROOT / "analysis" / "figures"
log = []
p = lambda *a: (print(*a), log.append(" ".join(str(x) for x in a)))

conn = db.connect()
q = lambda sql: pd.DataFrame(conn.execute(sql).fetchall())
dash = {k: pd.DataFrame(v) for k, v in service.dashboard(conn).items()}

# ---------------- 원본 테이블 ----------------
item = q("SELECT item_id, seller_id, category_id, org_id, price, trade_type, donation_rate, status, created_at FROM item")
trade = q("SELECT trade_id, item_id, buyer_id, final_price, status, traded_at FROM trade")
don = q("SELECT donation_id, trade_id, org_id, member_id, amount, donated_at FROM donation")
org = q("SELECT org_id, name FROM donation_org")
cat = q("SELECT category_id, parent_id, name FROM category")
ph = q("SELECT member_id, amount, reason, trade_id FROM point_history")
mp = q("SELECT member_id, balance FROM v_member_point")
done = trade[trade.status == "DONE"]
p(f"원본 행 수: item {len(item)}, trade {len(trade)} (DONE {len(done)}), donation {len(don)}, point_history {len(ph)}")

# ---------------- 검증: SQL 결과 vs pandas 재계산 ----------------
checks = []
def check(name, ok, detail=""):
    checks.append((name, ok)); p(f"[{'OK' if ok else 'MISMATCH'}] {name} {detail}")

# V1 기부처별 기부액
pd_org = don.groupby("org_id").amount.agg(["count", "sum"]).reindex(org.org_id, fill_value=0)
pd_org.index = org.set_index("org_id").loc[pd_org.index, "name"].values
sql_org = dash["donation_by_org"].set_index("org")
check("V1 기부처별 기부 건수·금액", (pd_org["count"].sort_index().values == sql_org["cnt"].sort_index().values).all()
      and (pd_org["sum"].sort_index().values == sql_org["amount"].sort_index().values).all(),
      f"(총 기부액 SQL {sql_org.amount.sum():,} / pandas {pd_org['sum'].sum():,})")

# V2 월별 등록·거래·기부
item["month"] = pd.to_datetime(item.created_at).dt.strftime("%Y-%m")
done_m = pd.to_datetime(done.traded_at).dt.strftime("%Y-%m")
don_m = don.assign(month=pd.to_datetime(don.donated_at).dt.strftime("%Y-%m")).groupby("month").amount.sum()
mon = dash["monthly"].set_index("month")
ok = all(mon.loc[m, "listed"] == (item.month == m).sum() and mon.loc[m, "traded"] == (done_m == m).sum()
         and mon.loc[m, "donated"] == don_m.get(m, 0) for m in mon.index)
check("V2 월별 등록·거래·기부액", ok)

# V3 거래 유형별 성사율
merged = item.merge(done[["item_id"]].assign(sold=1), on="item_id", how="left").fillna({"sold": 0})
rate = merged.groupby("trade_type").sold.agg(["count", "sum"])
rate["rate"] = (100 * rate["sum"] / rate["count"]).round(1)
tr = dash["type_rate"].set_index("trade_type")
check("V3 거래 유형별 성사율", all(float(tr.loc[t, "rate"]) == rate.loc[t, "rate"] for t in tr.index),
      "(" + ", ".join(f"{t} {rate.loc[t,'rate']}%" for t in tr.index) + ")")

# V4 포인트 잔액 = 원장 합계 (뷰 vs pandas)
pd_bal = ph.groupby("member_id").amount.sum()
v = mp.set_index("member_id").balance
check("V4 회원 150명 포인트 잔액(뷰) = 원장 합계(pandas)", all(v.loc[m] == pd_bal.get(m, 0) for m in v.index))

# V5 기부액 = 최종가 × 기부율 (스냅샷 검증)
j = don.merge(trade, on="trade_id").merge(item[["item_id", "donation_rate"]], on="item_id")
check("V5 기부액 = 최종가 × 기부율 / 100 (전체 기부 건)", ((j.final_price * j.donation_rate // 100) == j.amount).all(), f"({len(j)}건)")

# ---------------- 그래프 ----------------
# F1 월별 추이
fig, ax = plt.subplots(figsize=(6.4, 3.2))
x = range(len(mon))
ax.bar([i - 0.2 for i in x], mon.listed, 0.4, color=C1, label="등록")
ax.bar([i + 0.2 for i in x], mon.traded, 0.4, color=C3, label="거래 성사")
ax.set_xticks(list(x), [m[5:] + "월" for m in mon.index]); ax.set_ylabel("건수")
ax2 = ax.twinx(); ax2.plot(list(x), mon.donated / 10000, color=C2, marker="o", lw=2, label="기부액(만 원)")
ax2.set_ylabel("기부액 (만 원)"); ax2.spines["top"].set_visible(False)
h1, l1 = ax.get_legend_handles_labels(); h2, l2 = ax2.get_legend_handles_labels()
ax.legend(h1 + h2, l1 + l2, frameon=False, loc="upper right", fontsize=8)
ax.set_title("월별 등록·거래·기부 추이 (12월은 3일까지)")
fig.tight_layout(); fig.savefig(FIG / "f1_monthly.png"); plt.close(fig)

# F2 기부처별 기부액
d = dash["donation_by_org"].sort_values("amount")
fig, ax = plt.subplots(figsize=(6.4, 2.6))
ax.barh(d.org, d.amount / 10000, color=[GRAY if "지구" in o else C2 for o in d.org])
for yv, (a, c) in enumerate(zip(d.amount, d.cnt)):
    ax.text(a / 10000 + 0.5, yv, f"{a/10000:.1f}만 원 · {c}건", va="center", fontsize=8)
ax.set_xlabel("누적 기부액 (만 원)"); ax.set_title("기부처별 누적 기부액 (회색: 제휴 종료로 비활성)")
ax.set_xlim(0, d.amount.max() / 10000 * 1.3)
fig.tight_layout(); fig.savefig(FIG / "f2_donation_org.png"); plt.close(fig)

# F3 거래 유형별 성사율
lab = {"FREE": "무료 나눔", "DONATION": "기부 연계", "SALE": "일반 판매"}
fig, ax = plt.subplots(figsize=(4.2, 2.6))
ax.bar([lab[t] for t in tr.index], tr.rate.astype(float), color=[C3, C2, C1])
for i, (r, n, l) in enumerate(zip(tr.rate, tr.traded, tr.listed)):
    ax.text(i, float(r) + 1, f"{r}%\n({n}/{l})", ha="center", fontsize=8)
ax.set_ylim(0, 75); ax.set_ylabel("성사율 (%)"); ax.set_title("거래 유형별 성사율")
fig.tight_layout(); fig.savefig(FIG / "f3_type_rate.png"); plt.close(fig)

# ---------------- 정책 분석: 포인트 적립 상한 ----------------
pt = j.merge(item[["item_id", "seller_id"]], on="item_id")
paid = ph[(ph.reason == "DONATION")].merge(pt[["trade_id", "amount", "seller_id"]], on="trade_id", suffixes=("", "_don"))
paid["uncapped"] = paid.amount_don // 10
capped_n = (paid.uncapped > 1000).sum()
p(f"기부 적립 {len(paid)}건 중 상한(1,000P)에 걸린 건: {capped_n}건 "
  f"(상한 없으면 {paid.uncapped.sum():,}P → 실제 {paid.amount.sum():,}P, {100*(1-paid.amount.sum()/paid.uncapped.sum()):.1f}% 감소)")
per_m = paid.groupby("member_id")[["uncapped", "amount"]].sum()
free = ph[ph.reason == "FREE_SHARE"].groupby("member_id").amount.sum()
tot_unc = per_m.uncapped.add(free, fill_value=0).sort_values(ascending=False)
tot_cap = per_m.amount.add(free, fill_value=0).reindex(tot_unc.index)
share = lambda s: 100 * s.sort_values(ascending=False).head(5).sum() / s.sum()
p(f"적립 상위 5명이 전체 적립에서 차지하는 비중: 상한 없음 {share(tot_unc):.1f}% → 상한 적용 {share(tot_cap):.1f}%")
top = tot_unc.head(8)
fig, ax = plt.subplots(figsize=(6.4, 2.8))
xs = range(len(top))
ax.bar([i - 0.2 for i in xs], top.values, 0.4, color=GRAY, label="상한 없음 (기부액의 10%)")
ax.bar([i + 0.2 for i in xs], tot_cap.loc[top.index].values, 0.4, color=C1, label="상한 1,000P/건 (적용)")
nick = q("SELECT member_id, nickname FROM member").set_index("member_id").nickname
ax.set_xticks(list(xs), [nick[m] for m in top.index]); ax.set_ylabel("누적 적립 (P)")
ax.legend(frameon=False, fontsize=8); ax.set_title("포인트 적립 상위 회원: 상한 적용 전후")
fig.tight_layout(); fig.savefig(FIG / "f4_point_cap.png"); plt.close(fig)

# 할인율(흥정) 분석: 대분류별
cj = done.merge(item, on="item_id").merge(cat, on="category_id").merge(cat.rename(columns={"category_id": "pid", "name": "parent", "parent_id": "_"}),
                                                                       left_on="parent_id", right_on="pid")
cj = cj[cj.trade_type != "FREE"]
cj["disc"] = 100 * (1 - cj.final_price / cj.price)
g = cj.groupby("parent").agg(거래수=("disc", "size"), 평균할인율=("disc", "mean"), 정가거래비율=("disc", lambda s: 100 * (s == 0).mean())).round(1)
s2 = q("""SELECT pc.name AS parent, COUNT(*) AS n,
       ROUND(AVG(1 - t.final_price::numeric / NULLIF(i.price, 0)) * 100, 1) AS disc
FROM trade t JOIN item i USING (item_id) JOIN category c ON c.category_id = i.category_id
JOIN category pc ON pc.category_id = c.parent_id
WHERE t.status = 'DONE' AND i.trade_type <> 'FREE' GROUP BY pc.name""").set_index("parent")
check("V6 대분류별 거래수·평균 할인율 (SQL S2 vs pandas)",
      all(s2.loc[k, "n"] == g.loc[k, "거래수"] and abs(float(s2.loc[k, "disc"]) - g.loc[k, "평균할인율"]) < 0.051 for k in g.index))
p("대분류별 할인율(pandas):\n" + g.sort_values("거래수", ascending=False).to_string())

p(f"\n검증 {sum(ok for _, ok in checks)}/{len(checks)} 일치")
(ROOT / "logs" / "10_analysis.log").write_text("\n".join(log) + "\n")
