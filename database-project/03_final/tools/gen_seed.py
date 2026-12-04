"""ReCampus 샘플 데이터 생성기 (3차) → sql/03_seed.sql

중간 보고서 P7 개선:
  - 가격 범위를 소분류가 아니라 '상품명' 단위로 지정해 비현실적인 가격(마우스 87,000원 등)을 없앴다.
  - 규모를 키웠다: 회원 150, 상품 700, 학기 전체(9/1~12/3) 기간.
  - 학기 초(9월)와 학기 말(12월)에 등록이 몰리도록 주차별 가중치를 두었다.
거래·예약·후기·교환·취소는 모두 02의 함수를 호출하므로, 기부와 포인트는 실제 업무 규칙대로 만들어진다.
고정 시드(2026)를 써서 몇 번을 실행해도 같은 데이터가 나온다.
"""
import random, datetime as dt
from pathlib import Path

random.seed(2026)
out = []
w = out.append
q = lambda s: "'" + s.replace("'", "''") + "'"
ts = lambda t: f"'{t:%Y-%m-%d %H:%M}'"
START, END = dt.datetime(2026, 9, 1), dt.datetime(2026, 12, 3, 22)

w("-- ReCampus · 03_seed.sql (tools/gen_seed.py로 생성, 직접 수정하지 말 것)")
w("SET search_path TO recampus, public;")
w("BEGIN;")

# ---------------- 기준 정보 ----------------
depts = [("경제학부", "사회과학대학"), ("정치외교학부", "사회과학대학"), ("경영학과", "경영대학"), ("컴퓨터공학부", "공과대학"),
         ("기계공학부", "공과대학"), ("전기정보공학부", "공과대학"), ("국어국문학과", "인문대학"), ("영어영문학과", "인문대학"),
         ("수리과학부", "자연과학대학"), ("화학부", "자연과학대학"), ("디자인과", "미술대학"), ("간호학과", "간호대학")]
w("INSERT INTO department(dept_name, college) VALUES " + ",".join(f"({q(a)},{q(b)})" for a, b in depts) + ";")

first = list("서민지하도수예시주유채건소현태나준윤승가우재은다")
second = list("연준우은윤아호린진원희율안민빈서채현영")
names = []
while len(names) < 150:
    n = random.choice(first) + random.choice(second)
    if n not in names:
        names.append(n)
members = []
for i, nick in enumerate(names, start=1):
    dept = random.randint(1, len(depts))
    year = random.choice([2021, 2022, 2023, 2024, 2024, 2025, 2025, 2026, 2026])
    created = dt.datetime(2026, 3, 2) + dt.timedelta(days=random.randint(0, 175), hours=random.randint(8, 23))
    members.append(dict(id=i, dept=dept, created=created))
    w(f"INSERT INTO member(dept_id,email,nickname,student_no,role,created_at) VALUES "
      f"({dept},'user{i:03d}@snu.ac.kr',{q(nick)},'{year}{random.randint(10000, 19999)}',"
      f"'{'ADMIN' if i == 1 else 'USER'}',{ts(created)});")
MEMBER_IDS = [m["id"] for m in members][1:]          # 관리자(1번) 제외

spots = [("중앙도서관 정문", "62동", "관정관 1층 출입구 앞"), ("학생회관 로비", "63동", "1층 편의점 옆"),
         ("자하연 앞", "109동", "자하연 연못 벤치"), ("공대 폭포 앞", "301동", "301동 1층 로비"),
         ("기숙사 삼거리", "919동", "관악사 버스정류장 앞"), ("경영대 라운지", "58동", "1층 라운지")]
w("INSERT INTO trade_spot(name,building,description) VALUES " + ",".join(f"({q(a)},{q(b)},{q(c)})" for a, b, c in spots) + ";")

orgs = [("관악 푸드뱅크", "지역 복지", "관악구 결식 이웃 식료품 지원"), ("초록교복", "교육", "저소득 청소년 교복·학용품 지원"),
        ("유기동물 쉼터 다온", "동물", "유기동물 보호소 사료·의료비"), ("학내 장학기금", "장학", "재학생 생활비 장학금"),
        ("지구를 지키는 캠퍼스", "환경", "교내 분리수거·재사용 캠페인 (2학기 말 제휴 종료)")]
w("INSERT INTO donation_org(name,field,description) VALUES " + ",".join(f"({q(a)},{q(b)},{q(c)})" for a, b, c in orgs) + ";")

parents = ["도서", "전자기기", "가구·생활", "의류·잡화", "기타"]
w("INSERT INTO category(parent_id,name) VALUES " + ",".join(f"(NULL,{q(p)})" for p in parents) + ";")
children = [(1, "전공서"), (1, "교양서"), (1, "수험서"), (2, "노트북·태블릿"), (2, "소형가전"), (2, "주변기기"),
            (3, "가구"), (3, "주방용품"), (3, "침구"), (4, "의류"), (4, "가방"), (5, "기타")]
w("INSERT INTO category(parent_id,name) VALUES " + ",".join(f"({p},{q(n)})" for p, n in children) + ";")

# (소분류 id, 상품명, 최저가, 최고가, 인기도)  ← P7: 상품명 단위 가격 범위
CATALOG = [
    (6, "경제원론 맨큐 9판", 12, 22, 3), (6, "회계원리 13판", 10, 20, 2), (6, "선형대수 Strang", 15, 28, 2),
    (6, "미시경제학 Varian", 15, 25, 2), (6, "일반화학 교재", 12, 25, 3), (6, "데이터베이스 개론", 12, 22, 2),
    (6, "일반물리학 Halliday", 18, 30, 3), (6, "미적분학 Stewart", 15, 30, 3),
    (7, "사피엔스", 5, 9, 1), (7, "정의란 무엇인가", 4, 8, 1), (7, "코스모스", 6, 10, 1),
    (8, "토익 RC 기본서", 6, 12, 2), (8, "한국사능력검정 기출", 5, 10, 1), (8, "PSAT 기출문제집", 8, 15, 1),
    (9, "아이패드 9세대", 200, 280, 3), (9, "갤럭시탭 S7", 180, 260, 2), (9, "맥북에어 M1", 450, 600, 3),
    (10, "전자레인지", 25, 50, 3), (10, "미니 냉장고", 40, 90, 3), (10, "전기포트", 5, 15, 2), (10, "드라이기", 8, 20, 2),
    (11, "무선 키보드", 10, 35, 2), (11, "27인치 모니터", 60, 120, 2), (11, "무선 마우스", 5, 20, 2),
    (12, "접이식 책상", 10, 30, 2), (12, "2단 책장", 8, 20, 1), (12, "원룸 의자", 10, 35, 2),
    (13, "냄비 세트", 8, 20, 1), (13, "프라이팬", 5, 15, 1), (13, "밥솥 3인용", 15, 35, 2),
    (14, "여름 이불", 5, 15, 1), (14, "극세사 이불", 8, 20, 2),
    (15, "과잠 L사이즈", 15, 40, 2), (15, "패딩 점퍼", 20, 60, 2),
    (16, "백팩", 10, 35, 1), (16, "에코백", 3, 10, 1),
    (17, "전신 거울", 8, 20, 2), (17, "스탠드 조명", 5, 18, 2), (17, "빨래 건조대", 5, 12, 2),
]

def week_weight(d):            # 학기 초·학기 말 등록 집중
    wk = (d - START).days // 7
    return {0: 3.0, 1: 2.5, 2: 1.6}.get(wk, 3.2 if wk >= 12 else 2.2 if wk >= 11 else 1.0)

days = [START + dt.timedelta(days=k) for k in range((END - START).days + 1)]
dweights = [week_weight(d) for d in days]

items = []
for iid in range(1, 701):
    cat, title, lo, hi, pop = random.choices(CATALOG, weights=[c[4] for c in CATALOG])[0]
    seller = random.choice(MEMBER_IDS)
    created = random.choices(days, weights=dweights)[0] + dt.timedelta(hours=random.randint(8, 23), minutes=random.choice([0, 15, 30, 45]))
    r = random.random()
    base = random.randint(lo, hi) * 1000
    if r < 0.25:   tt, price, org, rate = "FREE", 0, None, 0
    elif r < 0.55: tt, price, org, rate = "DONATION", base, random.choices([1, 2, 3, 4, 5], weights=[4, 3, 3, 3, 1])[0], random.choice([10, 10, 20, 20, 30, 50])
    else:          tt, price, org, rate = "SALE", base, None, 0
    cond = random.choice(["NEW", "GOOD", "GOOD", "GOOD", "FAIR", "FAIR", "POOR"])
    items.append(dict(id=iid, seller=seller, type=tt, price=price, rate=rate, created=created, pop=pop, cat=cat))
    w(f"INSERT INTO item(seller_id,category_id,org_id,title,description,price,trade_type,donation_rate,condition,view_count,created_at) VALUES "
      f"({seller},{cat},{org if org else 'NULL'},{q(title)},{q(title + ' 정리합니다. 교내 지정 장소에서 직거래해요.')},"
      f"{price},'{tt}',{rate},'{cond}',{random.randint(5, 80) * pop},{ts(created)});")
    for k in range(1, random.randint(1, 4) + 1):
        w(f"INSERT INTO item_image(item_id,url,sort_order) VALUES ({iid},'https://img.recampus.example/items/{iid}_{k}.jpg',{k});")

# 찜: 인기도와 무료 여부에 비례
for it in items:
    n = min(len(MEMBER_IDS) - 1, int(random.expovariate(1 / (1.2 * it["pop"] + (1.5 if it["type"] == "FREE" else 0)))))
    for f in random.sample([m for m in MEMBER_IDS if m != it["seller"]], n):
        w(f"INSERT INTO wishlist(member_id,item_id,created_at) VALUES ({f},{it['id']},{ts(it['created'] + dt.timedelta(hours=random.randint(1, 72)))});")

# ---------------- 채팅 → (예약) → 거래 → 후기 ----------------
MSG_B = ["안녕하세요, 아직 판매 중인가요?", "혹시 가격 조정 가능할까요?", "내일 점심때 거래 가능할까요?", "네 그때 뵐게요!"]
MSG_S = ["네 아직 있어요!", "조금은 가능해요.", "네 가능합니다.", "감사합니다 :)"]
room = 0
trade_no = 0
trades = []           # dict(no, item, buyer, final, when)
for it in sorted(items, key=lambda x: x["created"]):
    p_chat = {"FREE": 0.85, "DONATION": 0.7, "SALE": 0.65}[it["type"]]
    if random.random() > p_chat:
        continue
    buyers = random.sample([m for m in MEMBER_IDS if m != it["seller"]], random.choices([1, 2, 3], weights=[6, 3, 1])[0])
    first_chat = None
    for b in buyers:
        room += 1
        t0 = it["created"] + dt.timedelta(hours=random.randint(1, 60))
        if t0 > END: t0 = END
        first_chat = first_chat or (b, t0)
        w(f"INSERT INTO chat_room(item_id,buyer_id,created_at) VALUES ({it['id']},{b},{ts(t0)});")
        for k in range(random.randint(1, 4)):
            w(f"INSERT INTO chat_message(room_id,sender_id,content,sent_at,is_read) VALUES ({room},{b},{q(MSG_B[k])},{ts(t0 + dt.timedelta(minutes=20 * k))},true);")
            w(f"INSERT INTO chat_message(room_id,sender_id,content,sent_at,is_read) VALUES ({room},{it['seller']},{q(MSG_S[k])},{ts(t0 + dt.timedelta(minutes=20 * k + 5))},{str(k < 2).lower()});")
    buyer, t0 = first_chat
    when = t0 + dt.timedelta(days=random.randint(1, 6), hours=random.randint(0, 8))
    p_trade = {"FREE": 0.85, "DONATION": 0.75, "SALE": 0.7}[it["type"]]
    if when > END or random.random() > p_trade:
        if random.random() < 0.3 and when <= END:      # 거래 전 예약만 걸린 상품
            w(f"SELECT reserve_item({it['id']},{it['seller']},{buyer});")
        continue
    if random.random() < 0.35:                          # 예약을 거친 거래
        w(f"SELECT reserve_item({it['id']},{it['seller']},{buyer});")
    if it["type"] == "FREE":
        final = 0
    else:
        unit = 500 if it["price"] < 10000 else 1000
        final = max(unit, int(it["price"] * random.choice([1, 1, 0.95, 0.9, 0.85, 0.8]) / unit) * unit)
    trade_no += 1
    w(f"SELECT confirm_trade({it['id']},{buyer},{random.randint(1, 6)},{final});")
    w(f"UPDATE trade SET traded_at={ts(when)} WHERE trade_id={trade_no};")
    trades.append(dict(no=trade_no, item=it, buyer=buyer, final=final, when=when, canceled=False))

# 후기와 포인트 (Python에서도 같은 규칙으로 잔액을 따라가 교환 가능 여부를 판단)
balance = {m: 0 for m in MEMBER_IDS}
earned_at = {}
def points_for(tr):
    it = tr["item"]
    if it["type"] == "FREE": return 100
    if it["type"] == "DONATION": return min((tr["final"] * it["rate"] // 100) // 10, 1000)
    return 0
for tr in trades:
    it = tr["item"]
    if random.random() < 0.85:
        rt = tr["when"] + dt.timedelta(hours=random.randint(2, 70))
        if rt <= END:
            w(f"SELECT write_review({tr['no']},{tr['buyer']},{random.choices([5, 4, 3, 2, 1], weights=[50, 30, 12, 5, 3])[0]},"
              f"{q(random.choice(['친절하셨어요', '상태 좋아요', '시간 약속 잘 지키셨어요', '설명과 같아요', '좋은 거래였어요']))});")
            w(f"UPDATE review SET created_at={ts(rt)} WHERE trade_id={tr['no']} AND reviewer_id={tr['buyer']};")
            pt = points_for(tr)
            if pt > 0:
                balance[it["seller"]] += pt
                earned_at[it["seller"]] = max(earned_at.get(it["seller"], rt), rt)
                tr["points"] = pt
    if random.random() < 0.6:
        rt = tr["when"] + dt.timedelta(hours=random.randint(2, 70))
        if rt <= END:
            w(f"SELECT write_review({tr['no']},{it['seller']},{random.choices([5, 4, 3], weights=[6, 3, 1])[0]},"
              f"{q(random.choice(['깔끔한 거래였습니다', '감사합니다', '좋은 분이에요']))});")
            w(f"UPDATE review SET created_at={ts(rt)} WHERE trade_id={tr['no']} AND reviewer_id={it['seller']};")
w("UPDATE donation d SET donated_at = t.traded_at FROM trade t WHERE t.trade_id = d.trade_id;")
w("UPDATE point_history p SET created_at = r.created_at FROM review r JOIN trade t USING (trade_id) "
  "WHERE p.trade_id = r.trade_id AND r.reviewer_id = t.buyer_id AND p.reason IN ('DONATION','FREE_SHARE');")

# 거래 취소: 후기 전 취소 4건(포인트 없음) + 포인트 지급 후 취소 2건(REVOKE) → 일부는 다른 구매자와 재거래
no_pt = [t for t in trades if "points" not in t and t["item"]["type"] != "FREE"]
with_pt = [t for t in trades if t.get("points")]
for tr in random.sample(no_pt, 4) + random.sample(with_pt, 2):
    if tr.get("points"):
        balance[tr["item"]["seller"]] -= tr["points"]
    w(f"SELECT cancel_trade({tr['no']});")
    tr["canceled"] = True
    it = tr["item"]
    new_buyer = random.choice([m for m in MEMBER_IDS if m not in (it["seller"], tr["buyer"])])
    if random.random() < 0.6:
        trade_no += 1
        when = min(END, tr["when"] + dt.timedelta(days=2))
        final = tr["final"]
        w(f"INSERT INTO chat_room(item_id,buyer_id,created_at) VALUES ({it['id']},{new_buyer},{ts(when - dt.timedelta(hours=5))});")
        w(f"SELECT confirm_trade({it['id']},{new_buyer},1,{final});")
        w(f"UPDATE trade SET traded_at={ts(when)} WHERE trade_id={trade_no};")
w("UPDATE donation d SET donated_at = t.traded_at FROM trade t WHERE t.trade_id = d.trade_id;")

# ---------------- 리워드 교환 ----------------
rewards = [("아메리카노 쿠폰", "학생회관 카페", 300, 60), ("복사실 20매 이용권", "중앙도서관 복사실", 150, 80),
           ("학생회 텀블러", "총학생회", 800, 15), ("편의점 3천원권", "교내 편의점", 500, 30)]
w("INSERT INTO reward(name,partner_name,required_point,stock) VALUES " + ",".join(f"({q(a)},{q(b)},{c},{d})" for a, b, c, d in rewards) + ";")
stock = [r[3] for r in rewards]
ex_no = 0
for m in sorted(balance, key=lambda k: -balance[k]):
    t = earned_at.get(m)
    while t and random.random() < 0.75:
        options = [k for k, r in enumerate(rewards) if r[2] <= balance[m] and stock[k] > 0]
        if not options: break
        k = random.choice(options)
        t = t + dt.timedelta(days=random.randint(1, 10))
        if t > END: break
        ex_no += 1
        w(f"SELECT exchange_reward({m},{k + 1});")
        w(f"UPDATE reward_exchange SET exchanged_at={ts(t)} WHERE exchange_id={ex_no};")
        w(f"UPDATE point_history SET created_at={ts(t)} WHERE exchange_id={ex_no};")
        balance[m] -= rewards[k][2]; stock[k] -= 1

# 제휴 종료된 기부처 비활성화 (이후 새 상품에는 지정 불가 → 트리거로 검증)
w("UPDATE donation_org SET is_active = false WHERE org_id = 5;")

# 신고
reasons = ["사진과 실제 상품이 다름", "약속 장소에 나오지 않음", "판매 금지 품목 의심", "채팅에서 욕설", "가격을 거래 직전에 올림"]
for k in range(15):
    st = random.choice(["PENDING", "ACCEPTED", "REJECTED"])
    rep = random.choice(MEMBER_IDS)
    if random.random() < 0.5:
        col, tgt = "target_item_id", random.randint(1, 700)
    else:
        col, tgt = "target_member_id", random.choice([m for m in MEMBER_IDS if m != rep])
    handled = "NULL" if st == "PENDING" else ts(dt.datetime(2026, 11, 20) + dt.timedelta(days=k % 10))
    w(f"INSERT INTO report(reporter_id,{col},reason,status,handled_at) VALUES ({rep},{tgt},{q(random.choice(reasons))},'{st}',{handled});")
w("COMMIT;")

Path(__file__).resolve().parent.parent.joinpath("sql/03_seed.sql").write_text("\n".join(out) + "\n")
print(f"{len(out)} lines; {len(items)} items; {trade_no} trades; {ex_no} exchanges")
