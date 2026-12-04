"""PostgreSQL 연결.

웹 애플리케이션은 최소 권한 계정(recampus_web, 역할 recampus_app)으로 접속한다.
이 계정은 거래·포인트 테이블에 직접 쓸 수 없고, SECURITY DEFINER 함수로만 바꿀 수 있다.
접속 정보는 환경변수 RECAMPUS_DSN으로 바꿀 수 있다 (비밀번호는 로컬 개발용).
"""
import os
import psycopg
from psycopg.rows import dict_row

DEFAULT_DSN = "host=localhost dbname=recampus_final user=recampus_web password=local-dev-only"


def connect(dsn: str | None = None) -> psycopg.Connection:
    conn = psycopg.connect(dsn or os.environ.get("RECAMPUS_DSN", DEFAULT_DSN),
                           row_factory=dict_row,
                           options="-c search_path=recampus,public")
    return conn
