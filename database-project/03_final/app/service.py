"""ReCampus 서비스 계층: 화면(웹)과 DB 사이에서 SQL을 실행한다.

원칙
- 모든 값은 %s 자리표시자로 넘긴다 (문자열 이어 붙이기 금지 → SQL 인젝션 방지).
- 여러 테이블을 바꾸는 업무는 DB 함수(confirm_trade 등)를 호출만 하고, 규칙 검사는 DB가 한다.
- 커밋/롤백은 호출한 쪽(웹 요청 단위, 테스트)이 정한다.
- DB 함수가 RAISE EXCEPTION으로 거부하면 BusinessError로 바꿔 화면에 메시지를 보여 준다.
"""
from __future__ import annotations
import psycopg
from psycopg import errors

SORTS = {"latest": "created_at DESC", "price_asc": "price ASC, item_id", "price_desc": "price DESC, item_id",
         "wish": "wish_cnt DESC, created_at DESC"}


class BusinessError(Exception):
    """DB의 업무 규칙(함수 RAISE, CHECK, UNIQUE, 트리거)에 의해 거부된 요청"""


def _call(conn: psycopg.Connection, sql: str, params: tuple):
    """DB 함수 호출 + 오류 변환. 실패하면 이 요청 안의 변경은 SAVEPOINT까지 되돌린다."""
    try:
        with conn.transaction():                       # SAVEPOINT: 실패해도 바깥 트랜잭션은 계속 사용 가능
            row = conn.execute(sql, params).fetchone()
            return None if row is None else next(iter(row.values()))
    except (errors.RaiseException, errors.CheckViolation, errors.UniqueViolation,
            errors.ForeignKeyViolation) as e:
        raise BusinessError(e.diag.message_primary) from e


# ---------------- 조회 ----------------
def list_items(conn, *, q: str = "", parent: int | None = None, trade_type: str | None = None,
               status: str | None = "ON_SALE", max_price: int | None = None,
               sort: str = "latest", limit: int = 30) -> list[dict]:
    where, params = ["TRUE"], []
    if q:
        where.append("title ILIKE %s"); params.append(f"%{q}%")          # trigram GIN 인덱스 사용
    if parent:
        where.append("parent_category_id = %s"); params.append(parent)
    if trade_type:
        where.append("trade_type = %s"); params.append(trade_type)
    if status:
        where.append("status = %s"); params.append(status)
    if max_price is not None:
        where.append("price <= %s"); params.append(max_price)
    order = SORTS.get(sort, SORTS["latest"])                              # 정렬은 허용 목록에서만 선택
    sql = f"SELECT * FROM v_item_list WHERE {' AND '.join(where)} ORDER BY {order} LIMIT %s"
    return conn.execute(sql, (*params, limit)).fetchall()


def get_item(conn, item_id: int) -> dict | None:
    return conn.execute("""
        SELECT v.*, i.description, i.condition, i.view_count, i.reserved_buyer_id,
               COALESCE(t.avg_rating::text, '신규') AS seller_rating, t.review_cnt AS seller_reviews,
               (SELECT array_agg(url ORDER BY sort_order) FROM item_image WHERE item_id = i.item_id) AS images
        FROM v_item_list v JOIN item i USING (item_id)
        JOIN v_member_trust t ON t.member_id = i.seller_id
        WHERE item_id = %s""", (item_id,)).fetchone()


def categories(conn) -> list[dict]:
    return conn.execute("SELECT category_id, name FROM category WHERE parent_id IS NULL ORDER BY category_id").fetchall()


def member(conn, member_id: int) -> dict | None:
    return conn.execute("""
        SELECT m.member_id, m.nickname, d.dept_name, p.balance, p.total_earned, p.total_used, t.avg_rating, t.review_cnt
        FROM member m JOIN department d USING (dept_id)
        JOIN v_member_point p USING (member_id) JOIN v_member_trust t USING (member_id)
        WHERE m.member_id = %s""", (member_id,)).fetchone()


def my_items(conn, member_id: int) -> list[dict]:
    return conn.execute("SELECT item_id, title, price, trade_type, status FROM item WHERE seller_id = %s "
                        "ORDER BY created_at DESC", (member_id,)).fetchall()


def point_history(conn, member_id: int, limit: int = 10) -> list[dict]:
    return conn.execute("""SELECT created_at, reason, amount, trade_id, exchange_id FROM point_history
                           WHERE member_id = %s ORDER BY created_at DESC, point_id DESC LIMIT %s""",
                        (member_id, limit)).fetchall()


def rewards(conn) -> list[dict]:
    return conn.execute("SELECT * FROM reward WHERE is_active ORDER BY required_point").fetchall()


# ---------------- 등록·채팅 (앱 계정에 열 단위 INSERT 권한만 있음) ----------------
def register_item(conn, *, seller: int, category: int, title: str, price: int, trade_type: str,
                  condition: str = "GOOD", org: int | None = None, rate: int = 0, description: str = "") -> int:
    return _call(conn, """INSERT INTO item(seller_id, category_id, org_id, title, description, price,
                                           trade_type, donation_rate, condition)
                          VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s) RETURNING item_id""",
                 (seller, category, org, title, description, price, trade_type, rate, condition))


def open_chat(conn, item_id: int, buyer: int) -> int:
    row = conn.execute("SELECT room_id FROM chat_room WHERE item_id = %s AND buyer_id = %s", (item_id, buyer)).fetchone()
    if row:
        return row["room_id"]
    return _call(conn, "INSERT INTO chat_room(item_id, buyer_id) VALUES (%s,%s) RETURNING room_id", (item_id, buyer))


def send_message(conn, room_id: int, sender: int, content: str) -> int:
    return _call(conn, "INSERT INTO chat_message(room_id, sender_id, content) VALUES (%s,%s,%s) RETURNING message_id",
                 (room_id, sender, content))


# ---------------- 업무 함수 호출 ----------------
def reserve(conn, item_id, seller, buyer):       _call(conn, "SELECT reserve_item(%s,%s,%s)", (item_id, seller, buyer))
def confirm(conn, item_id, buyer, spot, price):  return _call(conn, "SELECT confirm_trade(%s,%s,%s,%s)", (item_id, buyer, spot, price))
def review(conn, trade_id, reviewer, rating, comment=""):
    return _call(conn, "SELECT write_review(%s,%s,%s,%s)", (trade_id, reviewer, rating, comment))
def exchange(conn, member_id, reward_id):        return _call(conn, "SELECT exchange_reward(%s,%s)", (member_id, reward_id))
def cancel(conn, trade_id):                      _call(conn, "SELECT cancel_trade(%s)", (trade_id,))


# ---------------- 통계 대시보드 ----------------
DASHBOARD_SQL = {
    "donation_by_org": """SELECT o.name AS org, COUNT(d.donation_id) AS cnt, COALESCE(SUM(d.amount),0) AS amount
                          FROM donation_org o LEFT JOIN donation d ON d.org_id = o.org_id
                          GROUP BY o.org_id, o.name ORDER BY amount DESC""",
    "monthly": """SELECT to_char(m,'YYYY-MM') AS month,
                         (SELECT COUNT(*) FROM item WHERE date_trunc('month',created_at)=m) AS listed,
                         (SELECT COUNT(*) FROM trade WHERE status='DONE' AND date_trunc('month',traded_at)=m) AS traded,
                         (SELECT COALESCE(SUM(amount),0) FROM donation WHERE date_trunc('month',donated_at)=m) AS donated
                  FROM generate_series(date '2026-09-01', date '2026-12-01', interval '1 month') m""",
    "type_rate": """SELECT i.trade_type, COUNT(*) AS listed, COUNT(t.trade_id) AS traded,
                           ROUND(100.0*COUNT(t.trade_id)/COUNT(*),1) AS rate
                    FROM item i LEFT JOIN trade t ON t.item_id=i.item_id AND t.status='DONE'
                    GROUP BY i.trade_type ORDER BY rate DESC""",
    "point_rank": """SELECT nickname, total_earned, total_used, balance FROM v_member_point
                     WHERE total_earned > 0 ORDER BY total_earned DESC, nickname LIMIT 5""",
}


def dashboard(conn) -> dict[str, list[dict]]:
    return {k: conn.execute(sql).fetchall() for k, sql in DASHBOARD_SQL.items()}
