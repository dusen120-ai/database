#!/usr/bin/env bash
# ReCampus 2차 중간 점검: 스키마 생성부터 모든 테스트까지 한 번에 실행하고 logs/에 결과를 저장한다.
# 사용법: DB=recampus bash run_all.sh   (DB가 없으면 먼저 createdb recampus)
set -e
cd "$(dirname "$0")"
DB=${DB:-recampus}
P="psql -X -d $DB"
$P -q -v ON_ERROR_STOP=1 -f sql/01_schema.sql          > logs/01_schema.log 2>&1
$P -q -v ON_ERROR_STOP=1 -f sql/02_views_functions.sql > logs/02_views_functions.log 2>&1
$P -q -v ON_ERROR_STOP=1 -f sql/03_seed.sql            > logs/03_seed.log 2>&1
$P -q -c "ANALYZE"
$P -c "SET search_path TO recampus" -c "SELECT relname AS 테이블, n_live_tup AS 행수 FROM pg_stat_user_tables WHERE schemaname='recampus' ORDER BY relname" > logs/03_row_counts.log
$P -f sql/04_core_queries.sql      > logs/04_core_queries.log 2>&1
$P -q -f sql/05_integrity_tests.sql > logs/05_integrity_tests.log 2>&1
$P -f sql/06_transaction_tests.sql > logs/06_transaction_tests.log 2>&1
bash tests/07_concurrency.sh       > logs/07_concurrency.log 2>&1
dropdb --if-exists ${DB}_perf; createdb -T $DB ${DB}_perf
psql -X -d ${DB}_perf -f sql/08_index_explain.sql > logs/08_index_explain.log 2>&1; dropdb ${DB}_perf
grep -h "PASS\|GAP\|FAIL" logs/05_integrity_tests.log | tail -3
echo "완료: logs/ 확인"
