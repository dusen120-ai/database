"""Python 서비스 계층 ↔ DB 연동 테스트 (pytest).
DB의 실제 함수·제약조건·권한을 그대로 사용하며, 각 테스트는 끝나면 ROLLBACK 된다."""
import pytest
from psycopg import errors
from app import service as s
from app.service import BusinessError


def balance(conn, m):
    return conn.execute("SELECT balance FROM v_member_point WHERE member_id=%s", (m,)).fetchone()["balance"]


def test_full_flow_donation_sale(conn, people):
    """등록 → 채팅 → 예약 → 확정 → 구매자 후기 → 포인트 적립 → 리워드 교환 (1차 발표의 '여섯 번의 기록')"""
    se, bu = people["seller"], people["buyer"]
    before = balance(conn, se)
    item = s.register_item(conn, seller=se, category=6, title="[pytest] 미시경제학", price=20000,
                           trade_type="DONATION", org=1, rate=30)
    room = s.open_chat(conn, item, bu)
    s.send_message(conn, room, bu, "아직 있나요?")
    s.send_message(conn, room, se, "네 있어요")
    s.reserve(conn, item, se, bu)
    assert s.get_item(conn, item)["status"] == "RESERVED"
    trade = s.confirm(conn, item, bu, 1, 18000)
    don = conn.execute("SELECT amount FROM donation WHERE trade_id=%s", (trade,)).fetchone()["amount"]
    assert don == 18000 * 30 // 100 == 5400
    s.review(conn, trade, bu, 5, "좋아요")
    assert balance(conn, se) == before + 540
    s.exchange(conn, se, 1)                       # 아메리카노 300P
    assert balance(conn, se) == before + 540 - 300


def test_business_errors_become_messages(conn, people):
    item = s.register_item(conn, seller=people["seller"], category=6, title="[pytest] 책", price=10000, trade_type="SALE")
    with pytest.raises(BusinessError, match="자신의 상품"):
        s.confirm(conn, item, people["seller"], 1, 10000)
    with pytest.raises(BusinessError, match="채팅한 구매자"):
        s.reserve(conn, item, people["seller"], people["buyer"])
    # 실패한 호출 뒤에도 같은 연결로 계속 작업할 수 있어야 함 (SAVEPOINT 처리 확인)
    assert s.get_item(conn, item)["status"] == "ON_SALE"


def test_check_constraint_reaches_app(conn, people):
    with pytest.raises(BusinessError, match="ck_item_type_rule"):
        s.register_item(conn, seller=people["seller"], category=6, title="[pytest] 나눔", price=5000, trade_type="FREE")


def test_trigger_blocks_outsider_message(conn, people):
    item = s.register_item(conn, seller=people["seller"], category=6, title="[pytest] 책2", price=10000, trade_type="SALE")
    room = s.open_chat(conn, item, people["buyer"])
    with pytest.raises(BusinessError, match="당사자만"):
        s.send_message(conn, room, people["other"], "끼어들기")


def test_app_role_cannot_bypass_functions(conn, people):
    """앱 계정은 trade/point_history에 직접 쓸 수 없다 → 규칙을 우회하는 경로가 없음"""
    with pytest.raises(errors.InsufficientPrivilege):
        conn.execute("INSERT INTO point_history(member_id, amount, reason, trade_id) VALUES (%s, 99999, 'DONATION', 1)",
                     (people["seller"],))


def test_search_is_parameterized(conn):
    """검색어에 SQL을 넣어도 문자열로만 취급된다 (인젝션 불가)"""
    evil = "%' OR 1=1; DROP TABLE item; --"
    assert s.list_items(conn, q=evil, status=None) == []
    assert conn.execute("SELECT COUNT(*) AS n FROM item").fetchone()["n"] >= 700


def test_list_filters_match_sql(conn):
    """화면 필터 결과가 같은 조건의 직접 SQL 결과와 일치하는지"""
    rows = s.list_items(conn, parent=1, trade_type="FREE", status="ON_SALE", limit=1000)
    n = conn.execute("""SELECT COUNT(*) AS n FROM item i JOIN category c USING (category_id)
                        WHERE c.parent_id = 1 AND i.trade_type='FREE' AND i.status='ON_SALE'""").fetchone()["n"]
    assert len(rows) == n and all(r["trade_type"] == "FREE" for r in rows)
    prices = [r["price"] for r in s.list_items(conn, sort="price_asc", status=None, limit=50)]
    assert prices == sorted(prices)


def test_cancel_revokes_points(conn, people):
    se, bu = people["seller"], people["buyer"]
    item = s.register_item(conn, seller=se, category=17, title="[pytest] 나눔 거울", price=0, trade_type="FREE")
    trade = s.confirm(conn, item, bu, 1, 0)
    s.review(conn, trade, bu, 5)
    b = balance(conn, se)
    s.cancel(conn, trade)
    assert balance(conn, se) == b - 100
    assert s.get_item(conn, item)["status"] == "ON_SALE"
