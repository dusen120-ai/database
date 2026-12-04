import sys
from pathlib import Path
import pytest
sys.path.insert(0, str(Path(__file__).resolve().parents[2]))   # 03_final
from app import db


@pytest.fixture
def conn():
    """테스트마다 새 연결(앱 계정). 끝나면 ROLLBACK 해서 샘플 데이터는 바뀌지 않는다."""
    c = db.connect()
    yield c
    c.rollback()
    c.close()


@pytest.fixture
def people(conn):
    """판매자 1명, 구매자 2명 (서로 다른 회원)"""
    ids = [r["member_id"] for r in conn.execute("SELECT member_id FROM member WHERE member_id > 1 ORDER BY member_id LIMIT 3")]
    return dict(seller=ids[0], buyer=ids[1], other=ids[2])
