-- =====================================================================
-- ReCampus · 04_core_queries.sql  (3차: 확대된 데이터에 맞춰 조회 대상 회원을 쿼리로 선택)
-- 화면별 핵심 쿼리 (Q1~Q6) + 통계 쿼리 (S1~S6)
-- 실행 결과: logs/04_core_queries.log
-- =====================================================================
SET search_path TO recampus, public;
\pset footer off

\echo '=== Q1. 상품 목록: 판매중인 "도서" 대분류 상품, 기부 상품만, 최신순 10개'
SELECT item_id, title, price, donation_rate || '%' AS 기부비율, donation_org, wish_cnt,
       to_char(created_at, 'MM-DD HH24:MI') AS 등록
FROM v_item_list
WHERE status = 'ON_SALE' AND parent_category = '도서' AND trade_type = 'DONATION'
ORDER BY created_at DESC
LIMIT 10;

\echo '=== Q2. 키워드 검색 + 가격대 필터: "냉장고|전자레인지", 3만원 이하, 가격 낮은 순'
SELECT item_id, title, price, trade_type, status
FROM item
WHERE (title ILIKE '%냉장고%' OR title ILIKE '%전자레인지%')
  AND price <= 30000 AND status <> 'HIDDEN'
ORDER BY price, item_id;

\echo '=== Q3. 상품 상세: 상품 정보 + 판매자 신뢰도 + 이미지 수 (item_id = 3)'
SELECT i.item_id, i.title, i.price, i.trade_type, i.status, m.nickname AS 판매자,
       COALESCE(t.avg_rating::text, '신규') AS 판매자평점, t.review_cnt AS 받은후기,
       (SELECT COUNT(*) FROM item_image im WHERE im.item_id = i.item_id) AS 사진수
FROM item i
JOIN member m          ON m.member_id = i.seller_id
JOIN v_member_trust t  ON t.member_id = i.seller_id
WHERE i.item_id = 3;

\echo '=== Q4. 채팅방 대화 (room_id = 1), 보낸 사람이 판매자인지 구매자인지 표시'
SELECT cm.sent_at::time(0) AS 시각,
       CASE WHEN cm.sender_id = cr.buyer_id THEN '구매자' ELSE '판매자' END AS 보낸사람,
       cm.content, cm.is_read
FROM chat_message cm
JOIN chat_room cr ON cr.room_id = cm.room_id
WHERE cm.room_id = 1
ORDER BY cm.sent_at;

-- 마이페이지 예시 회원: 상품을 가장 많이 올린 회원
SELECT seller_id AS me FROM item GROUP BY seller_id ORDER BY COUNT(*) DESC, seller_id LIMIT 1 \gset
\echo '=== Q5. 마이페이지: 상품을 가장 많이 올린 회원의 판매 현황 (상태별 개수)'
SELECT :me AS member_id, status, COUNT(*) AS 상품수
FROM item WHERE seller_id = :me
GROUP BY status ORDER BY status;

SELECT member_id AS pm FROM v_member_point ORDER BY total_earned DESC, member_id LIMIT 1 \gset
\echo '=== Q6. 마이페이지: 누적 적립 1위 회원의 포인트 잔액과 최근 내역'
SELECT * FROM v_member_point WHERE member_id = :pm;
SELECT created_at::date AS 날짜, reason, amount, trade_id, exchange_id
FROM point_history WHERE member_id = :pm ORDER BY created_at DESC LIMIT 6;

-- ---------------------------------------------------------------------
-- 통계 대시보드
-- ---------------------------------------------------------------------
\echo '=== S1. 기부처별 누적 기부액 (LEFT JOIN: 기부 0건인 기부처도 표시)'
SELECT o.name AS 기부처, COUNT(d.donation_id) AS 기부건수, COALESCE(SUM(d.amount), 0) AS 누적기부액
FROM donation_org o
LEFT JOIN donation d ON d.org_id = o.org_id
GROUP BY o.org_id, o.name
ORDER BY 누적기부액 DESC;

\echo '=== S2. 대분류별 거래 건수, 평균 거래가, 희망가 대비 평균 할인율 (나눔 제외)'
SELECT pc.name AS 대분류, COUNT(*) AS 거래수,
       ROUND(AVG(t.final_price)) AS 평균거래가,
       ROUND(AVG(1 - t.final_price::numeric / NULLIF(i.price, 0)) * 100, 1) AS 평균할인율
FROM trade t
JOIN item i      ON i.item_id = t.item_id
JOIN category c  ON c.category_id = i.category_id
JOIN category pc ON pc.category_id = c.parent_id
WHERE t.status = 'DONE' AND i.trade_type <> 'FREE'
GROUP BY pc.category_id, pc.name
ORDER BY 거래수 DESC;

\echo '=== S3. 찜 6개 이상인데 아직 거래되지 않은 상품 상위 10 (NOT EXISTS + HAVING)'
SELECT i.item_id, i.title, i.trade_type, COUNT(w.member_id) AS 찜수
FROM item i
JOIN wishlist w ON w.item_id = i.item_id
WHERE NOT EXISTS (SELECT 1 FROM trade t WHERE t.item_id = i.item_id AND t.status = 'DONE')
GROUP BY i.item_id, i.title, i.trade_type
HAVING COUNT(w.member_id) >= 6
ORDER BY 찜수 DESC, i.item_id
LIMIT 10;

\echo '=== S4. 학과별 나눔·기부 참여 (무료 나눔 등록 수, 기부 연계 등록 수, 실제 기부액)'
SELECT dp.dept_name AS 학과,
       COUNT(*) FILTER (WHERE i.trade_type = 'FREE')     AS 나눔등록,
       COUNT(*) FILTER (WHERE i.trade_type = 'DONATION') AS 기부연계등록,
       COALESCE(SUM(d.amount), 0)                        AS 실제기부액
FROM department dp
JOIN member m      ON m.dept_id = dp.dept_id
LEFT JOIN item i   ON i.seller_id = m.member_id
LEFT JOIN trade t  ON t.item_id = i.item_id AND t.status = 'DONE'
LEFT JOIN donation d ON d.trade_id = t.trade_id
GROUP BY dp.dept_id, dp.dept_name
ORDER BY COUNT(*) FILTER (WHERE i.trade_type IN ('FREE','DONATION')) DESC, 학과;

\echo '=== S5. 평균 평점이 전체 평균보다 높은 회원 TOP 10 (후기 5개 이상, 스칼라 서브쿼리)'
SELECT nickname, avg_rating AS 평균평점, review_cnt AS 후기수
FROM v_member_trust
WHERE review_cnt >= 5
  AND avg_rating > (SELECT AVG(rating) FROM review)
ORDER BY avg_rating DESC, review_cnt DESC
LIMIT 10;

\echo '=== S6. 나눔 포인트 랭킹 TOP 5 (적립 기준) + 리워드별 교환 현황'
SELECT nickname, total_earned AS 누적적립, total_used AS 사용, balance AS 잔액
FROM v_member_point WHERE total_earned > 0
ORDER BY total_earned DESC, nickname LIMIT 5;

SELECT r.name AS 리워드, r.required_point AS 필요P, r.stock AS 남은재고,
       COUNT(e.exchange_id) AS 교환횟수
FROM reward r LEFT JOIN reward_exchange e ON e.reward_id = r.reward_id
GROUP BY r.reward_id ORDER BY r.reward_id;

\echo '=== S7. [3차] 월별 등록·거래·기부 추이'
SELECT to_char(m, 'YYYY-MM') AS 월,
       (SELECT COUNT(*) FROM item WHERE date_trunc('month', created_at) = m)                     AS 등록,
       (SELECT COUNT(*) FROM trade WHERE status = 'DONE' AND date_trunc('month', traded_at) = m) AS 거래,
       (SELECT COALESCE(SUM(amount), 0) FROM donation WHERE date_trunc('month', donated_at) = m) AS 기부액
FROM generate_series(date '2026-09-01', date '2026-12-01', interval '1 month') AS m;

\echo '=== S8. [3차] 거래 유형별 거래 성사율과 등록→거래 평균 소요일'
SELECT i.trade_type AS 유형, COUNT(*) AS 등록,
       COUNT(t.trade_id) AS 거래,
       ROUND(100.0 * COUNT(t.trade_id) / COUNT(*), 1) AS 성사율,
       ROUND(AVG(EXTRACT(EPOCH FROM t.traded_at - i.created_at) / 86400)::numeric, 1) AS 평균소요일
FROM item i LEFT JOIN trade t ON t.item_id = i.item_id AND t.status = 'DONE'
GROUP BY i.trade_type ORDER BY 성사율 DESC;
