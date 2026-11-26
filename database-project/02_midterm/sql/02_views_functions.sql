-- =====================================================================
-- ReCampus · 02_views_functions.sql
-- 뷰 3개 + 여러 테이블을 함께 바꾸는 업무 4개를 함수(트랜잭션 단위)로 구현
-- =====================================================================
SET search_path TO recampus;

-- ---------------------------------------------------------------------
-- 뷰
-- ---------------------------------------------------------------------
-- 회원 포인트 잔액: 잔액 컬럼 없이 원장 합계로 계산
CREATE OR REPLACE VIEW v_member_point AS
SELECT m.member_id, m.nickname,
       COALESCE(SUM(p.amount), 0)                               AS balance,
       COALESCE(SUM(p.amount) FILTER (WHERE p.amount > 0), 0)   AS total_earned,
       COALESCE(-SUM(p.amount) FILTER (WHERE p.amount < 0), 0)  AS total_used
FROM member m
LEFT JOIN point_history p ON p.member_id = m.member_id
GROUP BY m.member_id, m.nickname;

-- 회원 신뢰도: 받은 후기 평균 (후기 3개 미만이면 '신규'로 표시하기 위해 개수도 함께)
CREATE OR REPLACE VIEW v_member_trust AS
SELECT m.member_id, m.nickname,
       COUNT(r.review_id)          AS review_cnt,
       ROUND(AVG(r.rating), 2)     AS avg_rating
FROM member m
LEFT JOIN review r ON r.reviewee_id = m.member_id
GROUP BY m.member_id, m.nickname;

-- 상품 목록 화면: 목록에 필요한 값을 한 번에 (대표 이미지, 찜 수, 기부처)
CREATE OR REPLACE VIEW v_item_list AS
SELECT i.item_id, i.title, i.price, i.trade_type, i.donation_rate, i.status,
       i.created_at, c.name AS category, pc.name AS parent_category,
       m.nickname AS seller, o.name AS donation_org,
       (SELECT url FROM item_image im WHERE im.item_id = i.item_id ORDER BY sort_order LIMIT 1) AS thumbnail,
       (SELECT COUNT(*) FROM wishlist w WHERE w.item_id = i.item_id)                            AS wish_cnt
FROM item i
JOIN category c       ON c.category_id = i.category_id
LEFT JOIN category pc ON pc.category_id = c.parent_id
JOIN member m         ON m.member_id = i.seller_id
LEFT JOIN donation_org o ON o.org_id = i.org_id
WHERE i.status <> 'HIDDEN';

-- ---------------------------------------------------------------------
-- 함수 1. 거래 확정  (item 상태 변경 + trade 생성 + donation 생성)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION confirm_trade(p_item INT, p_buyer INT, p_spot INT, p_final_price INT)
RETURNS INT LANGUAGE plpgsql AS $$
DECLARE
    v_item  item%ROWTYPE;
    v_trade INT;
    v_amt   INT;
BEGIN
    -- 같은 상품을 두 사람이 동시에 확정하지 못하도록 상품 행을 잠금
    SELECT * INTO v_item FROM item WHERE item_id = p_item FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '상품 %이(가) 없습니다', p_item; END IF;
    IF v_item.status NOT IN ('ON_SALE', 'RESERVED') THEN
        RAISE EXCEPTION '이미 거래가 끝난 상품입니다 (status=%)', v_item.status;
    END IF;
    IF v_item.seller_id = p_buyer THEN
        RAISE EXCEPTION '판매자는 자신의 상품을 구매할 수 없습니다';
    END IF;
    IF v_item.trade_type = 'FREE' AND p_final_price <> 0 THEN
        RAISE EXCEPTION '무료 나눔 상품은 최종 가격이 0원이어야 합니다';
    END IF;

    INSERT INTO trade(item_id, buyer_id, spot_id, final_price)
    VALUES (p_item, p_buyer, p_spot, p_final_price)
    RETURNING trade_id INTO v_trade;

    UPDATE item SET status = 'SOLD' WHERE item_id = p_item;

    -- 기부 연계 상품이면 거래 시점의 금액으로 기부 내역을 스냅샷 저장
    IF v_item.trade_type = 'DONATION' THEN
        v_amt := (p_final_price * v_item.donation_rate) / 100;
        IF v_amt > 0 THEN
            INSERT INTO donation(trade_id, org_id, member_id, amount)
            VALUES (v_trade, v_item.org_id, v_item.seller_id, v_amt);
        END IF;
    END IF;
    RETURN v_trade;
END $$;

-- ---------------------------------------------------------------------
-- 함수 2. 후기 작성  (구매자 후기가 등록되는 순간 판매자에게 포인트 적립)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION write_review(p_trade INT, p_reviewer INT, p_rating INT, p_comment TEXT)
RETURNS INT LANGUAGE plpgsql AS $$
DECLARE
    v_seller INT; v_buyer INT; v_type VARCHAR; v_status VARCHAR;
    v_reviewee INT; v_review INT; v_don INT;
BEGIN
    SELECT i.seller_id, t.buyer_id, i.trade_type, t.status
      INTO v_seller, v_buyer, v_type, v_status
    FROM trade t JOIN item i ON i.item_id = t.item_id
    WHERE t.trade_id = p_trade;
    IF NOT FOUND THEN RAISE EXCEPTION '거래 %이(가) 없습니다', p_trade; END IF;
    IF v_status <> 'DONE' THEN RAISE EXCEPTION '취소된 거래에는 후기를 쓸 수 없습니다'; END IF;

    -- 후기 대상은 거래 상대방으로 자동 결정 (아무나 아무에게 쓰지 못하게)
    IF    p_reviewer = v_buyer  THEN v_reviewee := v_seller;
    ELSIF p_reviewer = v_seller THEN v_reviewee := v_buyer;
    ELSE  RAISE EXCEPTION '거래 당사자만 후기를 쓸 수 있습니다';
    END IF;

    INSERT INTO review(trade_id, reviewer_id, reviewee_id, rating, comment)
    VALUES (p_trade, p_reviewer, v_reviewee, p_rating, p_comment)
    RETURNING review_id INTO v_review;

    -- 포인트는 "구매자 후기"가 있어야 지급 → 허위 거래로 포인트 쌓기 방지
    IF p_reviewer = v_buyer THEN
        IF v_type = 'FREE' THEN
            INSERT INTO point_history(member_id, amount, reason, trade_id)
            VALUES (v_seller, 100, 'FREE_SHARE', p_trade);
        ELSIF v_type = 'DONATION' THEN
            SELECT amount INTO v_don FROM donation WHERE trade_id = p_trade;
            IF v_don / 10 > 0 THEN
                INSERT INTO point_history(member_id, amount, reason, trade_id)
                VALUES (v_seller, v_don / 10, 'DONATION', p_trade);
            END IF;
        END IF;
    END IF;
    RETURN v_review;
END $$;

-- ---------------------------------------------------------------------
-- 함수 3. 리워드 교환  (잔액 확인 → 교환 기록 → 포인트 차감 → 재고 감소)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION exchange_reward(p_member INT, p_reward INT)
RETURNS INT LANGUAGE plpgsql AS $$
DECLARE
    v_need INT; v_stock INT; v_active BOOLEAN; v_balance INT; v_ex INT;
BEGIN
    -- ① 같은 회원의 동시 교환을 직렬화 (회원 행 잠금)
    PERFORM 1 FROM member WHERE member_id = p_member FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '회원 %이(가) 없습니다', p_member; END IF;
    -- ② 같은 리워드의 동시 교환을 직렬화 (리워드 행 잠금)
    SELECT required_point, stock, is_active INTO v_need, v_stock, v_active
    FROM reward WHERE reward_id = p_reward FOR UPDATE;
    IF NOT FOUND OR NOT v_active THEN RAISE EXCEPTION '교환할 수 없는 리워드입니다'; END IF;
    IF v_stock <= 0 THEN RAISE EXCEPTION '리워드 재고가 없습니다'; END IF;

    SELECT COALESCE(SUM(amount), 0) INTO v_balance FROM point_history WHERE member_id = p_member;
    IF v_balance < v_need THEN
        RAISE EXCEPTION '포인트가 부족합니다 (잔액 %, 필요 %)', v_balance, v_need;
    END IF;

    INSERT INTO reward_exchange(member_id, reward_id, used_point)
    VALUES (p_member, p_reward, v_need) RETURNING exchange_id INTO v_ex;
    INSERT INTO point_history(member_id, amount, reason, exchange_id)
    VALUES (p_member, -v_need, 'EXCHANGE', v_ex);
    UPDATE reward SET stock = stock - 1 WHERE reward_id = p_reward;
    RETURN v_ex;
END $$;

-- ---------------------------------------------------------------------
-- 함수 4. 거래 취소  (거래 CANCELED + 상품 다시 판매중 + 기부 내역 삭제)
--   ※ 이미 지급된 포인트 회수는 아직 미구현 → 보고서 6장 "남은 문제"
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cancel_trade(p_trade INT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE v_item INT; v_status VARCHAR;
BEGIN
    SELECT item_id, status INTO v_item, v_status FROM trade WHERE trade_id = p_trade FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '거래 %이(가) 없습니다', p_trade; END IF;
    IF v_status = 'CANCELED' THEN RAISE EXCEPTION '이미 취소된 거래입니다'; END IF;
    IF EXISTS (SELECT 1 FROM point_history WHERE trade_id = p_trade) THEN
        RAISE EXCEPTION '포인트가 이미 지급된 거래는 취소할 수 없습니다 (관리자 처리 필요)';
    END IF;
    UPDATE trade SET status = 'CANCELED' WHERE trade_id = p_trade;
    DELETE FROM donation WHERE trade_id = p_trade;
    UPDATE item SET status = 'ON_SALE' WHERE item_id = v_item;
END $$;
