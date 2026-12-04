"""ERD 그림 생성: erd/erd.html → (Playwright) erd/erd.png"""
import json, sys
T = {  # 테이블: (열, 행 순서, 도메인, [컬럼(이름, 태그)])
 "department": (0,0,"m",[("dept_id","PK"),("dept_name","UQ"),("college","")]),
 "member": (0,1,"m",[("member_id","PK"),("dept_id","FK"),("email","UQ"),("nickname","UQ"),("student_no","UQ"),("role",""),("created_at","")]),
 "category": (2,0,"i",[("category_id","PK"),("parent_id","FK"),("name","")]),
 "item": (2,1,"i",[("item_id","PK"),("seller_id","FK"),("category_id","FK"),("org_id","FK·NULL"),("title",""),("price",""),("trade_type",""),("donation_rate",""),("condition",""),("status",""),("reserved_buyer_id","FK·NULL"),("created_at","")]),
 "item_image": (2,2,"i",[("image_id","PK"),("item_id","FK"),("url",""),("sort_order","")]),
 "wishlist": (1,2,"i",[("member_id","PK·FK"),("item_id","PK·FK"),("created_at","")]),
 "chat_room": (1,0,"t",[("room_id","PK"),("item_id","FK"),("buyer_id","FK"),("UQ(item_id, buyer_id)","")]),
 "chat_message": (1,1,"t",[("message_id","PK"),("room_id","FK"),("sender_id","FK"),("content",""),("sent_at",""),("is_read","")]),
 "report": (1,3,"t",[("report_id","PK"),("reporter_id","FK"),("target_item_id","FK·NULL"),("target_member_id","FK·NULL"),("status",""),("handled_at","")]),
 "trade_spot": (4,0,"t",[("spot_id","PK"),("name","UQ"),("building","")]),
 "trade": (3,1,"t",[("trade_id","PK"),("item_id","FK·UQ*"),("buyer_id","FK"),("spot_id","FK"),("final_price",""),("status",""),("traded_at","")]),
 "review": (3,2,"t",[("review_id","PK"),("trade_id","FK"),("reviewer_id","FK"),("reviewee_id","FK"),("rating",""),("UQ(trade_id, reviewer_id)","")]),
 "donation_org": (3,0,"d",[("org_id","PK"),("name","UQ"),("field",""),("is_active","")]),
 "donation": (4,1,"d",[("donation_id","PK"),("trade_id","FK·UQ"),("org_id","FK"),("member_id","FK"),("amount",""),("donated_at","")]),
 "point_history": (4,2,"p",[("point_id","PK"),("member_id","FK"),("amount",""),("reason",""),("trade_id","FK·NULL"),("exchange_id","FK·NULL"),("created_at","")]),
 "reward_exchange": (5,1,"p",[("exchange_id","PK"),("member_id","FK"),("reward_id","FK"),("used_point",""),("status","")]),
 "reward": (5,0,"p",[("reward_id","PK"),("name",""),("partner_name",""),("required_point",""),("stock","")]),
}
# (자식, 부모, 관계 기호: many | one(0..1))
E = [("member","department","n"),("item","member","n"),("item","category","n"),("item","donation_org","n"),("category","category","n"),
     ("item_image","item","n"),("wishlist","member","n"),("wishlist","item","n"),("chat_room","item","n"),("chat_room","member","n"),
     ("chat_message","chat_room","n"),("chat_message","member","n"),("trade","item","1"),("trade","member","n"),("trade","trade_spot","n"),
     ("review","trade","n"),("review","member","n"),("donation","trade","1"),("donation","donation_org","n"),("donation","member","n"),
     ("report","member","n"),("report","item","n"),("point_history","member","n"),("point_history","trade","n"),("point_history","reward_exchange","1"),
     ("reward_exchange","member","n"),("reward_exchange","reward","n")]
DOM = {"m":("회원·기준정보","#3b6ea5"),"i":("상품","#2f8f6b"),"t":("소통·거래","#b26a1e"),"d":("기부","#a33b5c"),"p":("나눔 포인트","#6a4fa3")}
# FK 컬럼 → 참조 테이블 (태그에 표시, member로 가는 선은 그리지 않고 태그로만 표시)
FKT = {("member","dept_id"):"department",("category","parent_id"):"category",("item","seller_id"):"member",("item","category_id"):"category",
 ("item","org_id"):"donation_org",("item","reserved_buyer_id"):"member",("item_image","item_id"):"item",("wishlist","member_id"):"member",("wishlist","item_id"):"item",
 ("chat_room","item_id"):"item",("chat_room","buyer_id"):"member",("chat_message","room_id"):"chat_room",("chat_message","sender_id"):"member",
 ("report","reporter_id"):"member",("report","target_item_id"):"item",("report","target_member_id"):"member",("trade","item_id"):"item",
 ("trade","buyer_id"):"member",("trade","spot_id"):"trade_spot",("review","trade_id"):"trade",("review","reviewer_id"):"member",
 ("review","reviewee_id"):"member",("donation","trade_id"):"trade",("donation","org_id"):"donation_org",("donation","member_id"):"member",
 ("point_history","member_id"):"member",("point_history","trade_id"):"trade",("point_history","exchange_id"):"reward_exchange",
 ("reward_exchange","member_id"):"member",("reward_exchange","reward_id"):"reward"}
ONE = {("trade","item_id"),("donation","trade_id"),("point_history","exchange_id")}   # 0..1 관계
cols_html = {}
for name,(c,r,d,cols) in T.items():
    rows = ""
    for n,t in cols:
        tgt = FKT.get((name,n))
        tag = t if not tgt else t.replace("FK", "FK→"+("member" if tgt=="member" else tgt.split("_")[0] if False else tgt))
        if tgt == "member": tag = f'<span class="mem">{tag}</span>'
        rid = f' id="{name}.{n}"' if (tgt or "PK" in t) else ""
        rows += f'<div class="r"{rid}><span class="cn{" pk" if "PK" in t else ""}">{n}</span><span class="tg">{tag}</span></div>'
    cols_html.setdefault(c, []).append((r, f'<div class="tb" id="{name}" style="--c:{DOM[d][1]}"><div class="h">{name}</div>{rows}</div>'))
grid = "".join('<div class="col">' + "".join(h for _,h in sorted(v)) + '</div>' for _,v in sorted(cols_html.items()))
PKC = {n: cols[0][0] for n,(c,r,d,cols) in T.items()}
E = [(ch, col, par, PKC[par], "1" if (ch,col) in ONE else "n") for (ch,col),par in FKT.items() if par != "member"]
legend = "".join(f'<span class="lg" style="--c:{c}">{n}</span>' for n,c in DOM.values())
html = f"""<!doctype html><html><head><meta charset="utf-8">
<link href="https://fonts.googleapis.com/css2?family=Noto+Sans+KR:wght@400;700&family=JetBrains+Mono:wght@400;600&display=swap" rel="stylesheet">
<style>
body{{margin:0;background:#fff;font-family:'Noto Sans KR',sans-serif;color:#222}}
#wrap{{position:relative;padding:26px 30px 20px;width:max-content}}
.top{{display:flex;justify-content:space-between;align-items:baseline;margin-bottom:16px}}
.top b{{font-size:22px}} .lgs{{font-size:13px}}
.lg{{margin-left:16px}} .lg:before{{content:'';display:inline-block;width:11px;height:11px;background:var(--c);border-radius:2px;margin-right:5px;vertical-align:-1px}}
#g{{display:flex;gap:70px;align-items:flex-start}}
.col{{display:flex;flex-direction:column;gap:30px;width:240px}}
.tb{{background:#fff;border:1.5px solid var(--c);border-radius:6px;overflow:hidden;font-family:'JetBrains Mono',monospace;font-size:11.5px}}
.h{{background:var(--c);color:#fff;font-weight:600;padding:5px 9px;font-size:13px}}
.r{{display:flex;justify-content:space-between;padding:2.5px 9px;border-top:1px solid #eee;white-space:nowrap}}
.pk{{font-weight:600;text-decoration:underline}} .tg{{color:#777;font-size:9.5px;margin-left:6px}} .mem{{color:#3b6ea5}}
svg{{position:absolute;left:0;top:0;z-index:3;pointer-events:none}}
.note{{font-size:12px;color:#555;margin-top:16px;max-width:1500px}}
</style></head><body><div id="wrap">
<div class="top"><b>ReCampus ERD · 17 tables (3차 최종)</b><span class="lgs">{legend}</span></div>
<div id="g">{grid}</div>
<div class="note">선은 FK 컬럼 → 참조하는 PK 컬럼. 갈래(⋔)가 N쪽, ○| 는 0..1. member를 참조하는 FK 12개는 선 대신 파란 태그(FK→member)로 표시.
UQ* : trade.item_id는 '취소되지 않은 거래'에 대해서만 유일(부분 유니크 인덱스).</div>
<svg id="s"></svg></div>
<script>
const E={json.dumps(E)};
const wrap=document.getElementById('wrap'),s=document.getElementById('s');
function draw(){{
 const W=wrap.getBoundingClientRect();s.setAttribute('width',W.width);s.setAttribute('height',W.height);
 const R=id=>{{const r=document.getElementById(id).getBoundingClientRect();return{{l:r.left-W.left,r:r.right-W.left,t:r.top-W.top,b:r.bottom-W.top,cx:(r.left+r.right)/2-W.left,cy:(r.top+r.bottom)/2-W.top}}}};
 let out='';
 for(const [c,cc,p,pc,k] of E){{
  const A=R(c),B=R(p),a=R(c+'.'+cc),b=R(p+'.'+pc);
  const y1=a.cy,y2=b.cy; let x1,x2,d;
  if(Math.abs(A.cx-B.cx)<5){{ // 같은 열 → 왼쪽으로 돌아서 연결
    x1=A.l;x2=B.l;const bx=Math.min(x1,x2)-26-(c===p?0:8);
    d=`M${{x1}},${{y1}} C${{bx}},${{y1}} ${{bx}},${{y2}} ${{x2}},${{y2}}`;
  }} else {{
    const right=B.cx>A.cx; x1=right?A.r:A.l; x2=right?B.l:B.r; const dx=(x2-x1)/2;
    d=`M${{x1}},${{y1}} C${{x1+dx}},${{y1}} ${{x2-dx}},${{y2}} ${{x2}},${{y2}}`;
  }}
  out+=`<path d="${{d}}" fill="none" stroke="#444" stroke-width="1.3" marker-start="url(#${{k==='n'?'many':'zone'}})" marker-end="url(#one)"/>`;
 }}
 const mk=(id,body)=>`<marker id="${{id}}" viewBox="0 0 14 14" refX="13" refY="7" markerWidth="14" markerHeight="14" orient="auto-start-reverse" markerUnits="userSpaceOnUse"><g stroke="#444" stroke-width="1.3" fill="#fff">${{body}}</g></marker>`;
 s.innerHTML='<defs>'+mk('many','<path fill="none" d="M13,1 L2,7 L13,13 M0,7 L13,7"/>')+mk('one','<path d="M8,1 L8,13"/>')+mk('zone','<path d="M10,1 L10,13"/><circle cx="4" cy="7" r="2.6"/>')+'</defs>'+out;
}}
document.fonts.ready.then(draw);
</script></body></html>"""
open("erd/erd.html","w").write(html)
