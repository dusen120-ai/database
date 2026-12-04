-- =====================================================================
-- ReCampus · 05_integrity_tests.sql  (3차: 트리거·예약·회수·권한 테스트 추가, 중간의 GAP 3건은 이제 거부되어야 함)
-- 제약조건이 "잘못된 데이터를 실제로 막는지" 검증. 테스트는 모두 되돌리므로 데이터는 변하지 않음.
--   expect_fail(이름, SQL, 기대 SQLSTATE) : 그 오류로 거부되면 PASS
--   expect_ok(이름, SQL)                  : 오류 없이 실행되면 PASS (실행 후 되돌림)
-- SQLSTATE: 23505 UNIQUE, 23503 FK, 23514 CHECK, 23502 NOT NULL, P0001 함수 안의 RAISE
-- 실행 결과: logs/05_integrity_tests.log
-- =====================================================================
SET search_path TO recampus, public;

CREATE TEMP TABLE test_result (no SERIAL, name TEXT, expected TEXT, got TEXT, result TEXT);

CREATE OR REPLACE FUNCTION pg_temp.expect_fail(p_name TEXT, p_sql TEXT, p_state TEXT) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION USING ERRCODE = 'XX999';       -- 실행돼 버렸다면 되돌리면서 FAIL 기록
EXCEPTION WHEN OTHERS THEN
    INSERT INTO test_result(name, expected, got, result)
    VALUES (p_name, p_state,
            CASE WHEN SQLSTATE = 'XX999' THEN '통과됨(막히지 않음)' ELSE SQLSTATE || ' ' || left(SQLERRM, 60) END,
            CASE WHEN SQLSTATE = p_state THEN 'PASS' ELSE 'FAIL' END);
END $$;

CREATE OR REPLACE FUNCTION pg_temp.expect_ok(p_name TEXT, p_sql TEXT) RETURNS VOID
LANGUAGE plpgsql AS $$
BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION USING ERRCODE = 'XX000', MESSAGE = 'ok';   -- 성공 → 되돌리기 위해 일부러 예외
EXCEPTION WHEN OTHERS THEN
    INSERT INTO test_result(name, expected, got, result)
    VALUES (p_name, '성공', CASE WHEN SQLERRM = 'ok' THEN '성공' ELSE SQLSTATE || ' ' || left(SQLERRM, 60) END,
            CASE WHEN SQLERRM = 'ok' THEN 'PASS' ELSE 'FAIL' END);
END $$;



-- ---------- 회원 ----------
\o /dev/null
SELECT pg_temp.expect_fail('I01 학교 메일이 아닌 가입',
  $$INSERT INTO member(dept_id,email,nickname,student_no) VALUES (1,'a@gmail.com','외부인','2026000001')$$, '23514');
SELECT pg_temp.expect_fail('I02 이메일 중복 가입',
  $$INSERT INTO member(dept_id,email,nickname,student_no) VALUES (1,'user002@snu.ac.kr','중복','2026000002')$$, '23505');
SELECT pg_temp.expect_fail('I03 없는 학과로 가입',
  $$INSERT INTO member(dept_id,email,nickname,student_no) VALUES (99,'new@snu.ac.kr','새내기','2026000003')$$, '23503');

-- ---------- 상품: 거래 유형별 규칙 (ck_item_type_rule) ----------
SELECT pg_temp.expect_fail('I04 무료 나눔인데 가격 5000원',
  $$INSERT INTO item(seller_id,category_id,title,price,trade_type,condition) VALUES (2,6,'t',5000,'FREE','GOOD')$$, '23514');
SELECT pg_temp.expect_fail('I05 기부 연계인데 기부처 없음',
  $$INSERT INTO item(seller_id,category_id,title,price,trade_type,donation_rate,condition) VALUES (2,6,'t',5000,'DONATION',20,'GOOD')$$, '23514');
SELECT pg_temp.expect_fail('I06 기부 비율 120%',
  $$INSERT INTO item(seller_id,category_id,org_id,title,price,trade_type,donation_rate,condition) VALUES (2,6,1,'t',5000,'DONATION',120,'GOOD')$$, '23514');
SELECT pg_temp.expect_fail('I07 일반 판매인데 기부처 지정',
  $$INSERT INTO item(seller_id,category_id,org_id,title,price,trade_type,condition) VALUES (2,6,1,'t',5000,'SALE','GOOD')$$, '23514');
SELECT pg_temp.expect_fail('I08 음수 가격',
  $$INSERT INTO item(seller_id,category_id,title,price,trade_type,condition) VALUES (2,6,'t',-100,'SALE','GOOD')$$, '23514');
SELECT pg_temp.expect_fail('I09 정의되지 않은 상태값 DELETED',
  $$UPDATE item SET status='DELETED' WHERE item_id=1$$, '23514');
SELECT pg_temp.expect_ok('I10 정상: 기부 연계 30%',
  $$INSERT INTO item(seller_id,category_id,org_id,title,price,trade_type,donation_rate,condition) VALUES (2,6,1,'t',5000,'DONATION',30,'GOOD')$$);
SELECT pg_temp.expect_fail('I11 카테고리가 자기 자신을 부모로',
  $$UPDATE category SET parent_id = category_id WHERE category_id = 6$$, '23514');

-- ---------- 찜 · 채팅 ----------
SELECT pg_temp.expect_fail('I12 같은 상품 중복 찜',
  $$INSERT INTO wishlist(member_id,item_id) SELECT member_id,item_id FROM wishlist LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I13 같은 상품·구매자로 채팅방 2개',
  $$INSERT INTO chat_room(item_id,buyer_id) SELECT item_id,buyer_id FROM chat_room LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I14 빈 메시지(공백만)',
  $$INSERT INTO chat_message(room_id,sender_id,content) VALUES (1,2,'   ')$$, '23514');
SELECT pg_temp.expect_ok('I15 상품 삭제 시 이미지·찜 함께 삭제(CASCADE)',
  $$DELETE FROM chat_message WHERE room_id IN (SELECT room_id FROM chat_room WHERE item_id=1);
    DELETE FROM chat_room WHERE item_id=1; DELETE FROM report WHERE target_item_id=1;
    DELETE FROM item WHERE item_id=1;
    SELECT 1 / (CASE WHEN EXISTS (SELECT 1 FROM item_image WHERE item_id=1)
                       OR EXISTS (SELECT 1 FROM wishlist WHERE item_id=1) THEN 0 ELSE 1 END)$$);
SELECT pg_temp.expect_fail('I16 거래 기록이 있는 상품 삭제',
  $$DELETE FROM item WHERE item_id = (SELECT item_id FROM trade LIMIT 1)$$, '23503');

-- ---------- 거래 · 후기 · 기부 ----------
SELECT pg_temp.expect_fail('I17 같은 상품에 진행중 거래 2건',
  $$INSERT INTO trade(item_id,buyer_id,spot_id,final_price) SELECT item_id,buyer_id,spot_id,final_price FROM trade WHERE status='DONE' LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I18 별점 6점',
  $$INSERT INTO review(trade_id,reviewer_id,reviewee_id,rating) VALUES (1,2,3,6)$$, '23514');
SELECT pg_temp.expect_fail('I19 자기 자신에게 후기',
  $$INSERT INTO review(trade_id,reviewer_id,reviewee_id,rating) VALUES (1,2,2,5)$$, '23514');
SELECT pg_temp.expect_fail('I20 같은 거래에 같은 사람이 후기 2번',
  $$INSERT INTO review(trade_id,reviewer_id,reviewee_id,rating) SELECT trade_id,reviewer_id,reviewee_id,5 FROM review LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I21 거래 1건에 기부 2건',
  $$INSERT INTO donation(trade_id,org_id,member_id,amount) SELECT trade_id,org_id,member_id,amount FROM donation LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I22 기부액 0원',
  $$INSERT INTO donation(trade_id,org_id,member_id,amount) VALUES (2,1,2,0)$$, '23514');

-- ---------- 신고 ----------
SELECT pg_temp.expect_fail('I23 대상 없는 신고',
  $$INSERT INTO report(reporter_id,reason) VALUES (2,'그냥')$$, '23514');
SELECT pg_temp.expect_fail('I24 처리완료인데 처리시각 없음',
  $$INSERT INTO report(reporter_id,target_item_id,reason,status) VALUES (2,3,'x','ACCEPTED')$$, '23514');

-- ---------- 포인트 원장 ----------
SELECT pg_temp.expect_fail('I25 근거(거래) 없는 적립',
  $$INSERT INTO point_history(member_id,amount,reason) VALUES (2,1000,'FREE_SHARE')$$, '23514');
SELECT pg_temp.expect_fail('I26 사용인데 + 금액',
  $$INSERT INTO point_history(member_id,amount,reason,exchange_id) VALUES (2,300,'EXCHANGE',1)$$, '23514');
SELECT pg_temp.expect_fail('I27 같은 거래로 같은 적립 2번',
  $$INSERT INTO point_history(member_id,amount,reason,trade_id) SELECT member_id,amount,reason,trade_id FROM point_history WHERE trade_id IS NOT NULL LIMIT 1$$, '23505');
SELECT pg_temp.expect_fail('I28 리워드 재고 음수',
  $$UPDATE reward SET stock = -1 WHERE reward_id = 4$$, '23514');

-- ---------- 함수(업무 규칙) ----------
SELECT pg_temp.expect_fail('F01 판매자가 자기 상품 구매',
  $$SELECT confirm_trade(i.item_id, i.seller_id, 1, i.price) FROM item i WHERE status='ON_SALE' AND trade_type='SALE' LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F02 이미 팔린 상품 재확정',
  $$SELECT confirm_trade(t.item_id, 2, 1, 1000) FROM trade t WHERE status='DONE' LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F03 무료 나눔을 3000원에 거래',
  $$SELECT confirm_trade(i.item_id, CASE WHEN i.seller_id=2 THEN 3 ELSE 2 END, 1, 3000) FROM item i WHERE status='ON_SALE' AND trade_type='FREE' LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F04 거래 당사자가 아닌 사람이 후기',
  $$SELECT write_review(t.trade_id, m.member_id, 5, 'x') FROM trade t JOIN item i USING (item_id), member m
    WHERE m.member_id NOT IN (t.buyer_id, i.seller_id) LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F05 포인트 부족한 회원의 교환',
  $$SELECT exchange_reward(member_id, 3) FROM v_member_point WHERE balance < 800 LIMIT 1$$, 'P0001');

-- ---------- [3차] 중간 보고서 GAP 3건 → 트리거로 거부되어야 함 ----------
SELECT pg_temp.expect_fail('G01 채팅방 당사자가 아닌 회원이 메시지 작성',
  $$INSERT INTO chat_message(room_id,sender_id,content)
    SELECT cr.room_id, m.member_id, '끼어들기' FROM chat_room cr JOIN item i USING (item_id), member m
    WHERE m.member_id NOT IN (cr.buyer_id, i.seller_id) LIMIT 1$$, '23514');
SELECT pg_temp.expect_fail('G02 함수를 거치지 않고 판매자=구매자 거래 INSERT',
  $$INSERT INTO trade(item_id,buyer_id,spot_id,final_price)
    SELECT item_id, seller_id, 1, price FROM item WHERE status='ON_SALE' AND trade_type='SALE' LIMIT 1$$, '23514');
SELECT pg_temp.expect_fail('G03 비활성 기부처를 새 상품에 지정',
  $$INSERT INTO item(seller_id,category_id,org_id,title,price,trade_type,donation_rate,condition) VALUES (2,6,5,'t',5000,'DONATION',10,'GOOD')$$, '23514');
SELECT pg_temp.expect_ok('G04 정상: 비활성 기부처의 기존 상품 제목 수정은 허용',
  $$UPDATE item SET title = title || ' (수정)' WHERE item_id = (SELECT item_id FROM item WHERE org_id = 5 LIMIT 1)$$);
SELECT pg_temp.expect_fail('G05 판매자가 자기 상품에 채팅방 개설',
  $$INSERT INTO chat_room(item_id,buyer_id) SELECT item_id, seller_id FROM item WHERE status='ON_SALE' LIMIT 1$$, '23514');

-- ---------- [3차] 예약 · 포인트 회수 ----------
SELECT pg_temp.expect_fail('R01 예약중인데 예약 구매자 없음',
  $$UPDATE item SET status='RESERVED' WHERE item_id = (SELECT item_id FROM item WHERE status='ON_SALE' LIMIT 1)$$, '23514');
SELECT pg_temp.expect_fail('R02 판매완료인데 예약 구매자가 남아 있음',
  $$UPDATE item SET reserved_buyer_id = 2 WHERE item_id = (SELECT item_id FROM item WHERE status='SOLD' AND seller_id <> 2 LIMIT 1)$$, '23514');
SELECT pg_temp.expect_fail('R03 회수(REVOKE)인데 + 금액',
  $$INSERT INTO point_history(member_id,amount,reason,trade_id) VALUES (2,100,'REVOKE',1)$$, '23514');
SELECT pg_temp.expect_fail('F06 판매자가 아닌 회원이 예약',
  $$SELECT reserve_item(i.item_id, cr.buyer_id, cr.buyer_id) FROM item i JOIN chat_room cr USING (item_id) WHERE i.status='ON_SALE' LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F07 채팅한 적 없는 회원에게 예약',
  $$SELECT reserve_item(i.item_id, i.seller_id, m.member_id) FROM item i, member m
    WHERE i.status='ON_SALE' AND m.member_id <> i.seller_id
      AND NOT EXISTS (SELECT 1 FROM chat_room c WHERE c.item_id=i.item_id AND c.buyer_id=m.member_id) LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_fail('F08 다른 구매자에게 예약된 상품을 확정',
  $$SELECT confirm_trade(i.item_id, m.member_id, 1, GREATEST(i.price,1)) FROM item i, member m
    WHERE i.status='RESERVED' AND i.trade_type <> 'FREE' AND m.member_id NOT IN (i.seller_id, i.reserved_buyer_id) LIMIT 1$$, 'P0001');
SELECT pg_temp.expect_ok('F09 정상: 예약한 구매자가 확정',
  $$SELECT confirm_trade(i.item_id, i.reserved_buyer_id, 1, CASE WHEN i.trade_type='FREE' THEN 0 ELSE i.price END)
    FROM item i WHERE i.status='RESERVED' LIMIT 1$$);
SELECT pg_temp.expect_fail('F10 판매 상품을 0원에 확정',
  $$SELECT confirm_trade(i.item_id, CASE WHEN i.seller_id=2 THEN 3 ELSE 2 END, 1, 0) FROM item i WHERE status='ON_SALE' AND trade_type='SALE' LIMIT 1$$, 'P0001');

-- ---------- [3차] 권한 분리: 웹 애플리케이션 역할(recampus_app)로 실행 ----------
SELECT pg_temp.expect_fail('P01 앱 계정이 trade에 직접 INSERT',
  $$SET LOCAL ROLE recampus_app;
    INSERT INTO trade(item_id,buyer_id,spot_id,final_price) SELECT item_id, CASE WHEN seller_id=2 THEN 3 ELSE 2 END, 1, price FROM item WHERE status='ON_SALE' LIMIT 1$$, '42501');
SELECT pg_temp.expect_fail('P02 앱 계정이 포인트를 직접 적립',
  $$SET LOCAL ROLE recampus_app; INSERT INTO point_history(member_id,amount,reason,trade_id) VALUES (2,100000,'DONATION',1)$$, '42501');
SELECT pg_temp.expect_fail('P03 앱 계정이 상품 상태를 SOLD로 직접 변경',
  $$SET LOCAL ROLE recampus_app; UPDATE item SET status='SOLD' WHERE item_id=1$$, '42501');
SELECT pg_temp.expect_fail('P04 앱 계정이 리워드 재고 변경',
  $$SET LOCAL ROLE recampus_app; UPDATE reward SET stock = 999 WHERE reward_id=1$$, '42501');
SELECT pg_temp.expect_ok('P05 정상: 앱 계정이 함수로 거래 확정',
  $$SET LOCAL ROLE recampus_app;
    SELECT confirm_trade(i.item_id, CASE WHEN i.seller_id=2 THEN 3 ELSE 2 END, 1, CASE WHEN i.trade_type='FREE' THEN 0 ELSE i.price END)
    FROM item i WHERE i.status='ON_SALE' LIMIT 1$$);
SELECT pg_temp.expect_ok('P06 정상: 앱 계정이 상품 등록(상태는 기본값 ON_SALE)',
  $$SET LOCAL ROLE recampus_app;
    INSERT INTO item(seller_id,category_id,title,price,trade_type,condition) VALUES (2,6,'앱에서 등록',10000,'SALE','GOOD')$$);
\o

\pset footer off
\echo '=== 무결성·업무 규칙 테스트 결과'
SELECT no, result, name, expected AS 기대, got AS 실제 FROM test_result ORDER BY no;
SELECT result, COUNT(*) FROM test_result GROUP BY result ORDER BY result;
