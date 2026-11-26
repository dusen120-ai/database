-- =====================================================================
-- ReCampus · 08_index_explain.sql
-- 인덱스 효과 확인. 샘플 80건에서는 차이가 안 보이므로 복제 DB(recampus_perf)에
-- 상품 10만 건, 채팅 메시지 50만 건을 추가한 뒤 인덱스 有/無 실행 계획을 비교한다.
-- 실행: createdb -T recampus recampus_perf && psql -d recampus_perf -f 08_index_explain.sql
-- =====================================================================
SET search_path TO recampus;
\pset footer off
SELECT setseed(0.42);
INSERT INTO item(seller_id, category_id, title, price, trade_type, condition, status, created_at)
SELECT 2 + (g % 29), 6 + (g % 12), '대량 상품 ' || g, 1000 * (1 + g % 50), 'SALE', 'GOOD',
       CASE WHEN g % 10 < 7 THEN 'SOLD' ELSE 'ON_SALE' END,
       timestamp '2024-03-01' + (g || ' minutes')::interval * 10
FROM generate_series(1, 100000) g;
INSERT INTO chat_room(item_id, buyer_id)
SELECT item_id, CASE WHEN seller_id = 2 THEN 3 ELSE 2 END FROM item WHERE title LIKE '대량 상품 %' AND item_id % 20 = 0;
INSERT INTO chat_message(room_id, sender_id, content, sent_at)
SELECT 1 + (g % (SELECT max(room_id) FROM chat_room)), 2, '메시지 ' || g, timestamp '2026-01-01' + (g || ' seconds')::interval
FROM generate_series(1, 500000) g;
ANALYZE;
SELECT (SELECT COUNT(*) FROM item) AS 상품수, (SELECT COUNT(*) FROM chat_message) AS 메시지수;

\echo '##### E1. 카테고리 필터 + 판매중 + 최신순 20개 (상품 목록 화면)'
\set q1 'SELECT item_id, title, price FROM item WHERE category_id = 9 AND status = ''ON_SALE'' ORDER BY created_at DESC LIMIT 20'
\echo '--- 인덱스 있음'
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON) :q1;
BEGIN;
DROP INDEX idx_item_category_status; DROP INDEX idx_item_created_at;
\echo '--- 인덱스 없음 (트랜잭션 안에서만 삭제 후 ROLLBACK)'
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON) :q1;
ROLLBACK;
\echo '--- 개선안: (category_id, status, created_at DESC) 3열 복합 인덱스 (실험 후 ROLLBACK)'
BEGIN;
CREATE INDEX idx_item_cat_status_created ON item(category_id, status, created_at DESC);
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON) :q1;
ROLLBACK;

\echo '##### E2. 채팅방 하나의 대화를 시간순으로 (채팅 화면)'
\set q2 'SELECT sender_id, content, sent_at FROM chat_message WHERE room_id = 77 ORDER BY sent_at'
\echo '--- 인덱스 있음'
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON) :q2;
BEGIN;
DROP INDEX idx_chat_message_room;
\echo '--- 인덱스 없음'
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON) :q2;
ROLLBACK;

\echo '##### E3. 키워드 부분 검색 (ILIKE 냉장고 포함) : B-tree 인덱스를 쓸 수 없는 경우'
EXPLAIN (ANALYZE, COSTS OFF, TIMING ON, SUMMARY ON)
SELECT item_id, title FROM item WHERE title ILIKE '%냉장고%' AND status <> 'HIDDEN';
