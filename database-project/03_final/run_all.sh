#!/usr/bin/env bash
# ReCampus 3차 최종: 스키마 생성부터 SQL 테스트, Python 테스트, 분석까지 한 번에 실행하고 logs/에 결과를 저장한다.
# 사용법: DB=recampus_final bash run_all.sh   (DB가 없으면 먼저 createdb recampus_final)
# 필요: PostgreSQL 16 (+ pg_trgm), Python 3 + psycopg, pandas, matplotlib, flask, pytest
set -e
cd "$(dirname "$0")"
DB=${DB:-recampus_final}
P="psql -X -d $DB"
python3 tools/gen_seed.py                               > logs/03_seed_gen.log
$P -q -v ON_ERROR_STOP=1 -f sql/01_schema.sql          > logs/01_schema.log 2>&1
$P -q -v ON_ERROR_STOP=1 -f sql/02_views_functions.sql > logs/02_views_functions.log 2>&1
$P -q -v ON_ERROR_STOP=1 -f sql/03_seed.sql            > /dev/null 2>logs/03_seed.log
$P -q -c "ANALYZE"
$P -c "SET search_path TO recampus" -c "SELECT relname AS 테이블, n_live_tup AS 행수 FROM pg_stat_user_tables WHERE schemaname='recampus' ORDER BY relname" > logs/03_row_counts.log
$P -f sql/04_core_queries.sql       > logs/04_core_queries.log 2>&1
$P -q -f sql/05_integrity_tests.sql > logs/05_integrity_tests.log 2>&1
$P -f sql/06_transaction_tests.sql  > logs/06_transaction_tests.log 2>&1
DB=$DB bash tests/07_concurrency.sh > logs/07_concurrency.log 2>&1
dropdb --if-exists ${DB}_perf; createdb -T $DB ${DB}_perf
psql -X -d ${DB}_perf -f sql/08_index_explain.sql > logs/08_index_explain.log 2>&1; dropdb ${DB}_perf
bash tests/11_write_cost.sh 2>/dev/null > logs/11_write_cost.log
python3 -m pytest -v app/tests      > logs/09_pytest.log 2>&1
python3 analysis/analyze.py         > /dev/null
grep -h "PASS\|FAIL" logs/05_integrity_tests.log | tail -2
tail -1 logs/09_pytest.log
tail -1 logs/10_analysis.log
echo "완료: logs/ 확인"
