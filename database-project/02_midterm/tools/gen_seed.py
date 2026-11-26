"""ReCampus 샘플 데이터 생성기 → sql/03_seed.sql
고정 시드(42)를 써서 몇 번을 실행해도 같은 데이터가 나온다."""
import random, datetime as dt
random.seed(42)
out = []
w = out.append
q = lambda s: "'" + s.replace("'", "''") + "'"

w("-- ReCampus · 03_seed.sql (tools/gen_seed.py로 생성, 직접 수정하지 말 것)")
w("SET search_path TO recampus;")
w("BEGIN;")

depts = [("경제학부","사회과학대학"),("경영학과","경영대학"),("컴퓨터공학부","공과대학"),("기계공학부","공과대학"),
         ("국어국문학과","인문대학"),("수리과학부","자연과학대학"),("화학부","자연과학대학"),("디자인과","미술대학")]
w("INSERT INTO department(dept_name, college) VALUES " + ",".join(f"({q(a)},{q(b)})" for a,b in depts) + ";")

fam = list("김이박최정강조윤장임한오서신권황안송류홍")
given = ["서연","민준","지우","하은","도윤","수아","예준","지호","서준","하린","유진","시우","채원","주원","다은","건우","소율","현우","지안","태윤","나연","준서","윤서","승민","가은","민서","우진","수빈","재희","은채"]
members = []
for i in range(30):
    nick = given[i]   # 닉네임 (30명 모두 다름)
    dept = (i % 8) + 1
    sno = f"20{random.choice([21,22,23,24,25,26])}{random.randint(10000,19999)}"
    created = dt.datetime(2026,3,2) + dt.timedelta(days=random.randint(0,180))
    role = "ADMIN" if i == 0 else "USER"
    members.append((i+1, dept))
    w(f"INSERT INTO member(dept_id,email,nickname,student_no,role,created_at) VALUES ({dept},'user{i+1:02d}@snu.ac.kr',{q(nick)},'{sno}','{role}','{created:%Y-%m-%d %H:%M}');")

spots = [("중앙도서관 정문","62동","관정관 1층 출입구 앞"),("학생회관 로비","63동","1층 편의점 옆"),("자하연 앞","109동","자하연 연못 벤치"),
         ("공대 폭포 앞","301동","301동 1층 로비"),("기숙사 삼거리","919동","관악사 버스정류장 앞"),("경영대 라운지","58동","1층 라운지")]
w("INSERT INTO trade_spot(name,building,description) VALUES " + ",".join(f"({q(a)},{q(b)},{q(c)})" for a,b,c in spots) + ";")

orgs = [("관악 푸드뱅크","지역 복지","관악구 결식 이웃 식료품 지원"),("초록교복","교육","저소득 청소년 교복·학용품 지원"),
        ("유기동물 쉼터 다온","동물","유기동물 보호소 사료·의료비"),("학내 장학기금","장학","재학생 생활비 장학금")]
w("INSERT INTO donation_org(name,field,description) VALUES " + ",".join(f"({q(a)},{q(b)},{q(c)})" for a,b,c in orgs) + ";")

parents = ["도서","전자기기","가구·생활","의류·잡화","기타"]
w("INSERT INTO category(parent_id,name) VALUES " + ",".join(f"(NULL,{q(p)})" for p in parents) + ";")
children = [(1,"전공서"),(1,"교양서"),(1,"수험서"),(2,"노트북·태블릿"),(2,"소형가전"),(2,"주변기기"),
            (3,"가구"),(3,"주방용품"),(3,"침구"),(4,"의류"),(4,"가방"),(5,"기타")]
w("INSERT INTO category(parent_id,name) VALUES " + ",".join(f"({p},{q(n)})" for p,n in children) + ";")
# child category ids = 6..17
cat_titles = {6:["경제원론 맨큐 9판","회계원리 13판","선형대수 Strang","미시경제학 Varian","일반화학 교재","데이터베이스 개론"],
              7:["사피엔스","정의란 무엇인가","코스모스"],8:["토익 RC 기본서","한국사능력검정 기출"],
              9:["아이패드 9세대","갤럭시탭 S7"],10:["전자레인지","미니 냉장고","전기포트","드라이기"],11:["무선 키보드","27인치 모니터","마우스"],
              12:["접이식 책상","2단 책장","원룸 의자"],13:["냄비 세트","프라이팬","밥솥 3인용"],14:["여름 이불","극세사 이불"],
              15:["과잠 L사이즈","패딩 점퍼"],16:["백팩","에코백"],17:["전신 거울","스탠드 조명","빨래 건조대"]}
price_rng = {6:(8,25),7:(4,10),8:(5,12),9:(150,350),10:(15,60),11:(10,120),12:(10,40),13:(5,25),14:(5,20),15:(10,40),16:(5,30),17:(5,25)}
items = []
iid = 0
for _ in range(80):
    cat = random.choice(list(cat_titles))
    title = random.choice(cat_titles[cat])
    seller = random.randint(2,30)
    r = random.random()
    if r < 0.25:   tt, price, org, rate = "FREE", 0, "NULL", 0
    elif r < 0.55: tt, price, org, rate = "DONATION", random.randint(*price_rng[cat])*1000, str(random.randint(1,4)), random.choice([10,20,30,50])
    else:          tt, price, org, rate = "SALE", random.randint(*price_rng[cat])*1000, "NULL", 0
    cond = random.choice(["NEW","GOOD","GOOD","FAIR","POOR"])
    created = dt.datetime(2026,9,1) + dt.timedelta(days=random.randint(0,80), hours=random.randint(8,22))
    iid += 1
    items.append(dict(id=iid, seller=seller, type=tt, price=price, created=created))
    w(f"INSERT INTO item(seller_id,category_id,org_id,title,description,price,trade_type,donation_rate,condition,view_count,created_at) VALUES "
      f"({seller},{cat},{org},{q(title)},{q(title+' 팝니다. 교내 직거래만 가능합니다.')},{price},'{tt}',{rate},'{cond}',{random.randint(0,300)},'{created:%Y-%m-%d %H:%M}');")
    for k in range(1, random.randint(1,4)+1):
        w(f"INSERT INTO item_image(item_id,url,sort_order) VALUES ({iid},'https://img.recampus.example/items/{iid}_{k}.jpg',{k});")

# 찜
for it in items:
    fans = random.sample([m for m,_ in members if m != it["seller"]], random.choice([0,0,1,2,3,4,6,8]))
    for f in fans:
        w(f"INSERT INTO wishlist(member_id,item_id,created_at) VALUES ({f},{it['id']},'{it['created']+dt.timedelta(hours=random.randint(1,72)):%Y-%m-%d %H:%M}');")

# 채팅 → 일부는 거래 확정 → 후기
msgs_b = ["안녕하세요, 아직 판매 중인가요?","혹시 가격 조정 가능할까요?","내일 점심때 거래 가능할까요?","네 그때 뵐게요!"]
msgs_s = ["네 아직 있어요!","조금은 가능해요.","네 가능합니다.","감사합니다 :)"]
trades = []
room = 0
for it in random.sample(items, 55):
    buyer = random.choice([m for m,_ in members if m != it["seller"]])
    room += 1
    t0 = it["created"] + dt.timedelta(hours=random.randint(2,48))
    w(f"INSERT INTO chat_room(item_id,buyer_id,created_at) VALUES ({it['id']},{buyer},'{t0:%Y-%m-%d %H:%M}');")
    for k in range(random.randint(2,4)):
        w(f"INSERT INTO chat_message(room_id,sender_id,content,sent_at,is_read) VALUES ({room},{buyer},{q(msgs_b[k])},'{t0+dt.timedelta(minutes=20*k):%Y-%m-%d %H:%M}',true);")
        w(f"INSERT INTO chat_message(room_id,sender_id,content,sent_at,is_read) VALUES ({room},{it['seller']},{q(msgs_s[k])},'{t0+dt.timedelta(minutes=20*k+5):%Y-%m-%d %H:%M}',{str(k<2).lower()});")
    if random.random() < 0.7:
        final = 0 if it["type"]=="FREE" else int(it["price"]*random.choice([1,1,0.9,0.8])/1000)*1000
        trades.append((it, buyer, final, t0 + dt.timedelta(days=1)))

w("-- 거래 확정·후기는 02의 함수를 그대로 호출해, 기부·포인트가 실제 업무 규칙대로 생기게 함")
for n,(it,buyer,final,ts) in enumerate(trades, start=1):
    w(f"SELECT confirm_trade({it['id']},{buyer},{random.randint(1,6)},{final});")
    w(f"UPDATE trade SET traded_at='{ts:%Y-%m-%d %H:%M}' WHERE trade_id={n};")
    if random.random() < 0.85:
        w(f"SELECT write_review({n},{buyer},{random.choice([5,5,5,4,4,3,2])},{q(random.choice(['친절하셨어요','상태 좋아요','시간 약속 잘 지키셨어요','설명과 같아요']))});")
    if random.random() < 0.6:
        w(f"SELECT write_review({n},{it['seller']},{random.choice([5,5,4,4,3])},{q(random.choice(['깔끔한 거래였습니다','감사합니다','좋은 분이에요']))});")
w("UPDATE donation d SET donated_at = t.traded_at FROM trade t WHERE t.trade_id = d.trade_id;")
w("UPDATE point_history p SET created_at = t.traded_at + interval '1 day' FROM trade t WHERE t.trade_id = p.trade_id;")

rewards = [("아메리카노 쿠폰","학생회관 카페",300,20),("복사실 20매 이용권","중앙도서관 복사실",150,30),
           ("학생회 텀블러","총학생회",800,5),("편의점 3천원권","교내 편의점",500,1)]
w("INSERT INTO reward(name,partner_name,required_point,stock) VALUES " + ",".join(f"({q(a)},{q(b)},{c},{d})" for a,b,c,d in rewards) + ";")
# 잔액이 충분한 회원 몇 명이 교환 (함수 안에서 잔액 부족이면 예외 → 그래서 DO 블록으로 감쌈)
w("""DO $$ DECLARE r RECORD; BEGIN
  FOR r IN SELECT member_id, balance FROM v_member_point WHERE balance >= 150 ORDER BY balance DESC LIMIT 6 LOOP
    PERFORM exchange_reward(r.member_id, CASE WHEN r.balance >= 300 THEN 1 ELSE 2 END);
  END LOOP; END $$;""")

reports = [(5,"target_item_id",12,"사진과 실제 상품이 다르다는 문의가 많음","ACCEPTED"),(8,"target_member_id",17,"약속 장소에 두 번 나오지 않음","PENDING"),
           (14,"target_item_id",40,"판매 금지 품목(의약품) 의심","REJECTED"),(21,"target_member_id",9,"채팅에서 욕설","PENDING")]
for rep,col,tgt,reason,st in reports:
    handled = "NULL" if st=="PENDING" else "'2026-11-20 10:00'"
    w(f"INSERT INTO report(reporter_id,{col},reason,status,handled_at) VALUES ({rep},{tgt},{q(reason)},'{st}',{handled});")
w("COMMIT;")
open("sql/03_seed.sql","w").write("\n".join(out)+"\n")
print(len(out), "lines;", len(items), "items;", len(trades), "trades")
