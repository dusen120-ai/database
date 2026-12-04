"""ReCampus 웹 화면 (Flask) — DB 연동 시연용 최소 구현

로그인은 구현하지 않았고, 화면 오른쪽 위에서 '현재 사용자'를 고르는 방식(?as=회원번호)으로 대신한다.
요청 1건 = 트랜잭션 1건: 성공하면 COMMIT, 업무 규칙 위반(BusinessError)이면 ROLLBACK 후 메시지 표시.
실행: python3 -m app.web  (03_final 폴더에서) → http://127.0.0.1:5000
"""
from pathlib import Path
from flask import Flask, g, render_template, request, redirect, url_for, flash, send_from_directory
from . import db, service as s

app = Flask(__name__)
app.secret_key = "local-demo"
FIG = Path(__file__).resolve().parents[1] / "analysis" / "figures"
TYPE_KO = {"SALE": "판매", "FREE": "나눔", "DONATION": "기부 연계"}
STATUS_KO = {"ON_SALE": "판매중", "RESERVED": "예약중", "SOLD": "거래완료", "HIDDEN": "숨김"}
REASON_KO = {"DONATION": "기부 적립", "FREE_SHARE": "나눔 적립", "EXCHANGE": "리워드 교환", "REVOKE": "취소 회수", "REFUND": "교환 환불"}
app.jinja_env.globals.update(TYPE_KO=TYPE_KO, STATUS_KO=STATUS_KO, REASON_KO=REASON_KO)


@app.before_request
def open_conn():
    g.conn = db.connect()
    g.me = int(request.args.get("as") or request.form.get("as") or 2)
    g.me_info = s.member(g.conn, g.me)


@app.teardown_request
def close_conn(exc):
    conn = g.pop("conn", None)
    if conn:
        conn.rollback() if exc else conn.commit()
        conn.close()


def act(fn, ok_msg, *args):
    """업무 함수 실행: 실패하면 그 요청에서 바뀐 것을 되돌리고 DB가 보낸 이유를 보여 준다."""
    try:
        r = fn(g.conn, *args)
        flash(ok_msg.format(r=r), "ok")
    except s.BusinessError as e:
        g.conn.rollback()
        flash(f"처리하지 못했습니다: {e}", "err")


@app.get("/")
def index():
    a = request.args
    items = s.list_items(g.conn, q=a.get("q", ""), parent=int(a["parent"]) if a.get("parent") else None,
                         trade_type=a.get("type") or None, status=a.get("status", "ON_SALE") or None,
                         sort=a.get("sort", "latest"))
    return render_template("index.html", items=items, cats=s.categories(g.conn), a=a)


@app.get("/items/<int:item_id>")
def item(item_id):
    it = s.get_item(g.conn, item_id)
    rooms = g.conn.execute("""SELECT cr.room_id, cr.buyer_id, m.nickname,
                                     (SELECT COUNT(*) FROM chat_message WHERE room_id = cr.room_id) AS msgs
                              FROM chat_room cr JOIN member m ON m.member_id = cr.buyer_id
                              WHERE cr.item_id = %s ORDER BY cr.room_id""", (item_id,)).fetchall()
    trades = g.conn.execute("SELECT trade_id, buyer_id, final_price, status, traded_at FROM trade WHERE item_id=%s ORDER BY trade_id",
                            (item_id,)).fetchall()
    reviewed = {r["trade_id"] for r in g.conn.execute(
        "SELECT trade_id FROM review WHERE reviewer_id = %s", (g.me,)).fetchall()}
    return render_template("item.html", it=it, rooms=rooms, trades=trades, reviewed=reviewed)


@app.post("/items/<int:item_id>/chat")
def chat(item_id):
    def go(conn):
        room = s.open_chat(conn, item_id, g.me)
        return s.send_message(conn, room, g.me, request.form["content"])
    act(go, "메시지를 보냈습니다")
    return redirect(url_for("item", item_id=item_id, **{"as": g.me}))


@app.post("/items/<int:item_id>/reserve")
def reserve(item_id):
    act(s.reserve, "예약했습니다", item_id, g.me, int(request.form["buyer"]))
    return redirect(url_for("item", item_id=item_id, **{"as": g.me}))


@app.post("/items/<int:item_id>/confirm")
def confirm(item_id):
    act(s.confirm, "거래가 확정되었습니다 (거래 번호 {r})", item_id, g.me, int(request.form["spot"]), int(request.form["price"]))
    return redirect(url_for("item", item_id=item_id, **{"as": g.me}))


@app.post("/trades/<int:trade_id>/review")
def review(trade_id):
    act(s.review, "후기를 등록했습니다", trade_id, g.me, int(request.form["rating"]), request.form.get("comment", ""))
    return redirect(request.form.get("back") or url_for("me", **{"as": g.me}))


@app.get("/me")
def me():
    return render_template("me.html", items=s.my_items(g.conn, g.me), hist=s.point_history(g.conn, g.me),
                           rewards=s.rewards(g.conn))


@app.post("/rewards/<int:reward_id>/exchange")
def exchange(reward_id):
    act(s.exchange, "교환했습니다 (교환 번호 {r})", g.me, reward_id)
    return redirect(url_for("me", **{"as": g.me}))


@app.get("/dashboard")
def dashboard():
    return render_template("dashboard.html", d=s.dashboard(g.conn))


@app.get("/fig/<name>")
def fig(name):
    return send_from_directory(FIG, name)


if __name__ == "__main__":
    app.run(debug=False)
