-- =====================================================================
-- ReCampus · 06_transaction_tests.sql
-- 여러 테이블을 함께 바꾸는 업무가 "전부 반영되거나 전부 안 되는지" 시나리오로 검증
-- 모든 시나리오는 마지막에 ROLLBACK 하므로 샘플 데이터는 변하지 않음
-- 실행 결과: logs/06_transaction_tests.log
-- =====================================================================
SET search_path TO recampus;
\pset footer off
\set ON_ERROR_STOP off

-- ---------------------------------------------------------------------
\echo '=== T1. 기부 연계 판매 전체 흐름: 등록 → 거래 확정 → 구매자 후기 → 포인트 적립 → 리워드 교환'
BEGIN;
INSERT INTO item(seller_id, category_id, org_id, title, price, trade_type, donation_rate, condition)
VALUES (5, 6, 1, '[T1] 계량경제학 교재', 20000, 'DONATION', 30, 'GOOD');
\echo '-- (1) 18,000원에 거래 확정 → 기부액 = 18000 × 30% = 5,400원이어야 함'
SELECT confirm_trade(currval('item_item_id_seq')::int, 6, 1, 18000) AS trade_id \gset
SELECT i.status AS 상품상태, t.final_price, d.amount AS 기부액, o.name AS 기부처
FROM item i JOIN trade t USING (item_id) JOIN donation d USING (trade_id) JOIN donation_org o ON o.org_id = d.org_id
WHERE t.trade_id = :trade_id;
\echo '-- (2) 판매자 후기만 있을 때는 포인트가 생기면 안 됨'
SELECT write_review(:trade_id, 5, 5, '좋은 구매자') AS review_id;
SELECT COUNT(*) AS 적립건수 FROM point_history WHERE trade_id = :trade_id;
\echo '-- (3) 구매자 후기 등록 → 판매자에게 기부액의 10% = 540P 적립'
SELECT write_review(:trade_id, 6, 5, '책 상태 좋아요') AS review_id;
SELECT member_id, amount, reason FROM point_history WHERE trade_id = :trade_id;
\echo '-- (4) 판매자 잔액 확인 후 아메리카노 쿠폰(300P) 교환 → 잔액 −300, 재고 −1'
SELECT balance AS 교환전잔액 FROM v_member_point WHERE member_id = 5;
SELECT stock AS 교환전재고 FROM reward WHERE reward_id = 1;
SELECT exchange_reward(5, 1) AS exchange_id;
SELECT balance AS 교환후잔액 FROM v_member_point WHERE member_id = 5;
SELECT stock AS 교환후재고 FROM reward WHERE reward_id = 1;
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '=== T2. 원자성: 거래 확정의 "마지막 단계"(기부 INSERT)에서 오류가 나면 앞 단계(trade INSERT, item UPDATE)도 취소되는가'
\echo '-- 실험용으로 기부액 1,000원 미만만 허용하는 임시 CHECK를 걸고, 기부액 2,000원이 나오는 거래를 확정'
BEGIN;
INSERT INTO item(seller_id, category_id, org_id, title, price, trade_type, donation_rate, condition)
VALUES (5, 6, 1, '[T2] 원자성 테스트', 10000, 'DONATION', 20, 'GOOD');
ALTER TABLE donation ADD CONSTRAINT tmp_force_fail CHECK (amount < 1000) NOT VALID;  -- 기존 행은 검사 안 함
SAVEPOINT before_confirm;
SELECT confirm_trade(currval('item_item_id_seq')::int, 6, 1, 10000);
ROLLBACK TO SAVEPOINT before_confirm;
\echo '-- 결과: 상품은 ON_SALE 그대로, 거래·기부 0건이어야 함'
SELECT title, status,
       (SELECT COUNT(*) FROM trade t WHERE t.item_id = i.item_id) AS 거래건수,
       (SELECT COUNT(*) FROM donation d JOIN trade t USING (trade_id) WHERE t.item_id = i.item_id) AS 기부건수
FROM item i WHERE item_id = currval('item_item_id_seq');
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '=== T3. 거래 취소 후 다른 구매자와 재거래 (1차 설계의 trade.item_id UNIQUE로는 실패하던 시나리오)'
BEGIN;
INSERT INTO item(seller_id, category_id, org_id, title, price, trade_type, donation_rate, condition)
VALUES (5, 10, 2, '[T3] 전자레인지', 30000, 'DONATION', 10, 'FAIR');
SELECT confirm_trade(currval('item_item_id_seq')::int, 6, 2, 30000) AS first_trade \gset
SELECT cancel_trade(:first_trade);
SELECT confirm_trade(currval('item_item_id_seq')::int, 7, 2, 28000) AS second_trade \gset
SELECT t.trade_id, t.buyer_id, t.final_price, t.status, d.amount AS 기부액
FROM trade t LEFT JOIN donation d USING (trade_id)
WHERE t.item_id = currval('item_item_id_seq') ORDER BY t.trade_id;
ROLLBACK;

\echo '-- [비교] 1차 설계(item_id UNIQUE)로 되돌려 같은 시나리오 실행 → 재거래에서 오류'
BEGIN;
DROP INDEX uq_trade_item_active;
ALTER TABLE trade ADD CONSTRAINT trade_item_id_key UNIQUE (item_id);
INSERT INTO item(seller_id, category_id, org_id, title, price, trade_type, donation_rate, condition)
VALUES (5, 10, 2, '[T3-v1] 전자레인지', 30000, 'DONATION', 10, 'FAIR');
SELECT confirm_trade(currval('item_item_id_seq')::int, 6, 2, 30000) AS first_trade \gset
SELECT cancel_trade(:first_trade);
SELECT confirm_trade(currval('item_item_id_seq')::int, 7, 2, 28000);
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '=== T4. 포인트가 지급된 거래는 취소 차단 (포인트 회수 로직이 아직 없으므로 임시 방어)'
BEGIN;
SELECT trade_id FROM point_history WHERE trade_id IS NOT NULL ORDER BY trade_id LIMIT 1 \gset
SELECT cancel_trade(:trade_id);
ROLLBACK;

-- ---------------------------------------------------------------------
\echo '=== T5. 데이터 정합성 점검 쿼리 (0건이어야 정상)'
SELECT '판매완료인데 유효 거래가 없는 상품' AS 점검, COUNT(*) AS 건수
FROM item i WHERE status = 'SOLD' AND NOT EXISTS (SELECT 1 FROM trade t WHERE t.item_id = i.item_id AND t.status = 'DONE')
UNION ALL
SELECT '기부 연계 거래인데 기부 내역 없음', COUNT(*)
FROM trade t JOIN item i USING (item_id)
WHERE t.status = 'DONE' AND i.trade_type = 'DONATION' AND t.final_price * i.donation_rate / 100 > 0
  AND NOT EXISTS (SELECT 1 FROM donation d WHERE d.trade_id = t.trade_id)
UNION ALL
SELECT '기부액 ≠ 최종가 × 기부비율', COUNT(*)
FROM donation d JOIN trade t USING (trade_id) JOIN item i USING (item_id)
WHERE d.amount <> t.final_price * i.donation_rate / 100
UNION ALL
SELECT '잔액이 음수인 회원', COUNT(*) FROM v_member_point WHERE balance < 0
UNION ALL
SELECT '교환 기록과 차감 기록 불일치', COUNT(*)
FROM reward_exchange e LEFT JOIN point_history p ON p.exchange_id = e.exchange_id AND p.reason = 'EXCHANGE'
WHERE p.point_id IS NULL OR p.amount <> -e.used_point
UNION ALL
SELECT '구매자 후기 없이 지급된 포인트', COUNT(*)
FROM point_history p JOIN trade t USING (trade_id)
WHERE NOT EXISTS (SELECT 1 FROM review r WHERE r.trade_id = t.trade_id AND r.reviewer_id = t.buyer_id);
