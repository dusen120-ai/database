-- =====================================================================
-- ReCampus · 08_index_explain.sql  (3차)
-- 인덱스 효과 확인. 복제 DB(recampus_final_perf)에 상품 10만 건, 채팅 메시지 50만 건을 추가한 뒤
-- 인덱스 有/無 실행 계획을 비교한다. 중간 보고서 이후 교체한 3열 인덱스와 trigram 인덱스를 함께 검증한다.
-- 실행: createdb -T recampus_final recampus_final_perf && psql -d recampus_final_perf -f 08_index_explain.sql
-- =====================================================================
SET search_path TO recampus, public;
\pset footer off
INSERT INTO item(seller_id, category_id, title, price, trade_type, condition, status, created_at)
SELECT 2 + (g % 149), 6 + (g % 12),
       (ARRAY['경제원론','미니 냉장고','전공서 묶음','원룸 의자','무선 키보드','패딩 점퍼','전기포트','스탠드 조명'])[1 + g % 8] || ' ' || g,
       1000 * (1 + g % 50), 'SALE', 'GOOD',
       CASE WHEN g % 10 < 7 THEN 'SOLD' ELSE 'ON_SALE' END,
       timestamp '2024-03-01' + (g || ' minutes')::interval * 10
FROM generate_series(1, 100000) g;
INSERT INTO chat_room(item_id, buyer_id)
SELECT item_id, CASE WHEN seller_id = 2 THEN 3 ELSE 2 END FROM item WHERE item_id > 700 AND item_id % 20 = 0;
ALTER TABLE chat_message DISABLE TRIGGER chat_sender_check;          -- 대량 적재 속도를 위해 잠시 끔 (발신자는 모두 방의 구매자 2번)
INSERT INTO chat_message(room_id, sender_id, content, sent_at)
SELECT r.room_id, r.buyer_id, '메시지 ' || g, timestamp '2026-01-01' + (g || ' seconds')::interval
FROM generate_series(1, 500000) g
JOIN (SELECT room_id, buyer_id, row_number() OVER (ORDER BY room_id) AS rn FROM chat_room) r
  ON r.rn = 1 + (g % (SELECT COUNT(*) FROM chat_room));
ALTER TABLE chat_message ENABLE TRIGGER chat_sender_check;
ANALYZE;
SELECT (SELECT COUNT(*) FROM item) AS 상품수, (SELECT COUNT(*) FROM chat_message) AS 메시지수;

\echo '##### E1. 카테고리 필터 + 판매중 + 최신순 20개 (상품 목록 화면)'
\set q1 'SELECT item_id, title, price FROM item WHERE category_id = 9 AND status = ''ON_SALE'' ORDER BY created_at DESC LIMIT 20'
\echo '--- (a) 3차 인덱스 (category_id, status, created_at DESC)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON) :q1;
BEGIN;
DROP INDEX idx_item_cat_status_created;
CREATE INDEX idx_item_category_status ON item(category_id, status);
\echo '--- (b) 중간 보고서 시점 인덱스 (category_id, status) + (created_at)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON) :q1;
DROP INDEX idx_item_category_status; DROP INDEX idx_item_created_at;
\echo '--- (c) 인덱스 없음'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON) :q1;
ROLLBACK;

\echo '##### E2. 채팅방 하나의 대화를 시간순으로 (채팅 화면)'
SELECT room_id AS r FROM chat_room WHERE item_id > 700 ORDER BY room_id LIMIT 1 OFFSET 50 \gset
\set q2 'SELECT sender_id, content, sent_at FROM chat_message WHERE room_id = :r ORDER BY sent_at'
\echo '--- (a) 인덱스 (room_id, sent_at)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON) :q2;
BEGIN;
DROP INDEX idx_chat_message_room;
\echo '--- (b) 인덱스 없음'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON) :q2;
ROLLBACK;

\echo '##### E3. 제목 부분 검색 ILIKE : 3차에 추가한 trigram GIN 인덱스 (예상 행 수를 보기 위해 COSTS 표시)'
\echo '--- (a) 결과가 적은 검색어: 냉장고 4242'
EXPLAIN (ANALYZE, SUMMARY ON) SELECT item_id, title FROM item WHERE title ILIKE '%냉장고 4242%';
\echo '--- (b) 결과가 많은 검색어: 냉장고 9 (약 1,400건)'
EXPLAIN (ANALYZE, SUMMARY ON) SELECT item_id, title FROM item WHERE title ILIKE '%냉장고 9%';
BEGIN;
DROP INDEX idx_item_title_trgm;
\echo '--- (c) 인덱스 없음: 냉장고 4242'
EXPLAIN (ANALYZE, SUMMARY ON) SELECT item_id, title FROM item WHERE title ILIKE '%냉장고 4242%';
ROLLBACK;
BEGIN;
SET LOCAL enable_seqscan = off;
\echo '--- (d) 참고: (b)에서 순차 스캔을 막고 인덱스를 강제로 쓰게 한 경우'
EXPLAIN (ANALYZE, SUMMARY ON) SELECT item_id, title FROM item WHERE title ILIKE '%냉장고 9%';
ROLLBACK;

\echo '##### E4. 인덱스의 비용: 상품 1만 건 INSERT 시간 (인덱스 전체 vs 인덱스 최소)'
\timing on
BEGIN;
INSERT INTO item(seller_id, category_id, title, price, trade_type, condition)
SELECT 2 + (g % 149), 6 + (g % 12), '쓰기비용 테스트 ' || g, 5000, 'SALE', 'GOOD' FROM generate_series(1, 10000) g;
ROLLBACK;
BEGIN;
DROP INDEX idx_item_title_trgm; DROP INDEX idx_item_cat_status_created; DROP INDEX idx_item_created_at; DROP INDEX idx_item_seller;
INSERT INTO item(seller_id, category_id, title, price, trade_type, condition)
SELECT 2 + (g % 149), 6 + (g % 12), '쓰기비용 테스트 ' || g, 5000, 'SALE', 'GOOD' FROM generate_series(1, 10000) g;
ROLLBACK;
\timing off
SELECT indexrelname AS 인덱스, pg_size_pretty(pg_relation_size(indexrelid)) AS 크기
FROM pg_stat_user_indexes WHERE schemaname = 'recampus' AND relname = 'item' ORDER BY pg_relation_size(indexrelid) DESC;
