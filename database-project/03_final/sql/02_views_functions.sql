-- =====================================================================
-- ReCampus · 02_views_functions.sql  (3차 최종본)
-- 뷰 3개 + 업무 함수 6개 + 무결성 트리거 3개 + 권한 분리
-- 중간 보고서 이후 변경은 [3차] 로 표시
-- =====================================================================
SET search_path TO recampus, public;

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

-- 회원 신뢰도: 받은 후기 평균과 개수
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
       i.created_at, i.category_id, c.parent_id AS parent_category_id,
       c.name AS category, pc.name AS parent_category,
       i.seller_id, m.nickname AS seller, o.name AS donation_org,
       (SELECT url FROM item_image im WHERE im.item_id = i.item_id ORDER BY sort_order LIMIT 1) AS thumbnail,
       (SELECT COUNT(*) FROM wishlist w WHERE w.item_id = i.item_id)                            AS wish_cnt
FROM item i
JOIN category c       ON c.category_id = i.category_id
LEFT JOIN category pc ON pc.category_id = c.parent_id
JOIN member m         ON m.member_id = i.seller_id
LEFT JOIN donation_org o ON o.org_id = i.org_id
WHERE i.status <> 'HIDDEN';

-- ---------------------------------------------------------------------
-- [3차] 트리거: 여러 테이블을 봐야 해서 CHECK로는 못 막던 규칙 (중간 보고서 G01~G03)
--   search_path를 함수에 고정: 처음엔 빠뜨려서, 다른 search_path로 접속한 세션에서 트리거가
--   "relation donation_org does not exist" 오류를 냈다 (쓰기 비용 측정 중 발견)
-- ---------------------------------------------------------------------
-- G01 채팅 메시지는 그 채팅방의 구매자 또는 상품 판매자만 보낼 수 있음
CREATE OR REPLACE FUNCTION trg_chat_sender_check() RETURNS TRIGGER LANGUAGE plpgsql SET search_path = recampus, public AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM chat_room cr JOIN item i ON i.item_id = cr.item_id
                   WHERE cr.room_id = NEW.room_id AND NEW.sender_id IN (cr.buyer_id, i.seller_id)) THEN
        RAISE EXCEPTION '채팅방 당사자만 메시지를 보낼 수 있습니다' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER chat_sender_check BEFORE INSERT OR UPDATE OF sender_id, room_id ON chat_message
FOR EACH ROW EXECUTE FUNCTION trg_chat_sender_check();

-- 채팅방 구매자는 판매자 자신이 될 수 없음 (G01과 같은 성격)
CREATE OR REPLACE FUNCTION trg_chat_room_check() RETURNS TRIGGER LANGUAGE plpgsql SET search_path = recampus, public AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM item WHERE item_id = NEW.item_id AND seller_id = NEW.buyer_id) THEN
        RAISE EXCEPTION '자기 상품에는 채팅방을 열 수 없습니다' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER chat_room_check BEFORE INSERT OR UPDATE OF item_id, buyer_id ON chat_room
FOR EACH ROW EXECUTE FUNCTION trg_chat_room_check();

-- G02 함수를 거치지 않고 INSERT해도 판매자 = 구매자 거래는 거부
CREATE OR REPLACE FUNCTION trg_trade_buyer_check() RETURNS TRIGGER LANGUAGE plpgsql SET search_path = recampus, public AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM item WHERE item_id = NEW.item_id AND seller_id = NEW.buyer_id) THEN
        RAISE EXCEPTION '판매자는 자신의 상품을 구매할 수 없습니다' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER trade_buyer_check BEFORE INSERT OR UPDATE OF item_id, buyer_id ON trade
FOR EACH ROW EXECUTE FUNCTION trg_trade_buyer_check();

-- G03 비활성 기부처는 새 상품(또는 기부처 변경)에 지정할 수 없음
CREATE OR REPLACE FUNCTION trg_item_org_active() RETURNS TRIGGER LANGUAGE plpgsql SET search_path = recampus, public AS $$
BEGIN
    IF NEW.org_id IS NOT NULL AND
       (TG_OP = 'INSERT' OR NEW.org_id IS DISTINCT FROM OLD.org_id) AND
       NOT EXISTS (SELECT 1 FROM donation_org WHERE org_id = NEW.org_id AND is_active) THEN
        RAISE EXCEPTION '비활성 기부처는 지정할 수 없습니다' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER item_org_active BEFORE INSERT OR UPDATE OF org_id ON item
FOR EACH ROW EXECUTE FUNCTION trg_item_org_active();

-- ---------------------------------------------------------------------
-- 함수 1. [3차] 예약 / 예약 해제  (상품 상태 ON_SALE ↔ RESERVED)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION reserve_item(p_item INT, p_seller INT, p_buyer INT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
DECLARE v_item item%ROWTYPE;
BEGIN
    SELECT * INTO v_item FROM item WHERE item_id = p_item FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '상품 %이(가) 없습니다', p_item; END IF;
    IF v_item.seller_id <> p_seller THEN RAISE EXCEPTION '판매자만 예약을 걸 수 있습니다'; END IF;
    IF v_item.status <> 'ON_SALE' THEN RAISE EXCEPTION '판매중인 상품만 예약할 수 있습니다 (status=%)', v_item.status; END IF;
    -- 대화한 적이 있는 구매자만 예약 가능 (채팅 → 예약 → 거래의 흐름을 데이터로 연결)
    IF NOT EXISTS (SELECT 1 FROM chat_room WHERE item_id = p_item AND buyer_id = p_buyer) THEN
        RAISE EXCEPTION '이 상품으로 채팅한 구매자만 예약할 수 있습니다';
    END IF;
    UPDATE item SET status = 'RESERVED', reserved_buyer_id = p_buyer WHERE item_id = p_item;
END $$;

CREATE OR REPLACE FUNCTION unreserve_item(p_item INT, p_seller INT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
BEGIN
    UPDATE item SET status = 'ON_SALE', reserved_buyer_id = NULL
    WHERE item_id = p_item AND seller_id = p_seller AND status = 'RESERVED';
    IF NOT FOUND THEN RAISE EXCEPTION '예약중인 본인 상품이 아닙니다'; END IF;
END $$;

-- ---------------------------------------------------------------------
-- 함수 2. 거래 확정  (item 상태 변경 + trade 생성 + donation 생성)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION confirm_trade(p_item INT, p_buyer INT, p_spot INT, p_final_price INT)
RETURNS INT LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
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
    IF v_item.status = 'RESERVED' AND v_item.reserved_buyer_id <> p_buyer THEN   -- [3차]
        RAISE EXCEPTION '다른 구매자에게 예약된 상품입니다';
    END IF;
    IF v_item.seller_id = p_buyer THEN
        RAISE EXCEPTION '판매자는 자신의 상품을 구매할 수 없습니다';
    END IF;
    IF v_item.trade_type = 'FREE' AND p_final_price <> 0 THEN
        RAISE EXCEPTION '무료 나눔 상품은 최종 가격이 0원이어야 합니다';
    END IF;
    IF v_item.trade_type <> 'FREE' AND p_final_price <= 0 THEN                   -- [3차]
        RAISE EXCEPTION '판매 상품의 최종 가격은 0원보다 커야 합니다';
    END IF;

    INSERT INTO trade(item_id, buyer_id, spot_id, final_price)
    VALUES (p_item, p_buyer, p_spot, p_final_price)
    RETURNING trade_id INTO v_trade;

    UPDATE item SET status = 'SOLD', reserved_buyer_id = NULL WHERE item_id = p_item;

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
-- 함수 3. 후기 작성  (구매자 후기가 등록되는 순간 판매자에게 포인트 적립)
--   [3차] 기부 연계 적립은 기부액의 10%, 단 건당 최대 1,000P (중간 보고서 P2)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION write_review(p_trade INT, p_reviewer INT, p_rating INT, p_comment TEXT)
RETURNS INT LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
DECLARE
    c_cap CONSTANT INT := 1000;
    v_seller INT; v_buyer INT; v_type VARCHAR; v_status VARCHAR;
    v_reviewee INT; v_review INT; v_don INT; v_pt INT;
BEGIN
    SELECT i.seller_id, t.buyer_id, i.trade_type, t.status
      INTO v_seller, v_buyer, v_type, v_status
    FROM trade t JOIN item i ON i.item_id = t.item_id
    WHERE t.trade_id = p_trade;
    IF NOT FOUND THEN RAISE EXCEPTION '거래 %이(가) 없습니다', p_trade; END IF;
    IF v_status <> 'DONE' THEN RAISE EXCEPTION '취소된 거래에는 후기를 쓸 수 없습니다'; END IF;

    -- 후기 대상은 거래 상대방으로 자동 결정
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
            v_pt := LEAST(v_don / 10, c_cap);
            IF v_pt > 0 THEN
                INSERT INTO point_history(member_id, amount, reason, trade_id)
                VALUES (v_seller, v_pt, 'DONATION', p_trade);
            END IF;
        END IF;
    END IF;
    RETURN v_review;
END $$;

-- ---------------------------------------------------------------------
-- 함수 4. 리워드 교환  (잔액 확인 → 교환 기록 → 포인트 차감 → 재고 감소)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION exchange_reward(p_member INT, p_reward INT)
RETURNS INT LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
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
-- 함수 5. 거래 취소  (거래 CANCELED + 상품 다시 판매중 + 기부 내역 삭제 + [3차] 포인트 회수)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cancel_trade(p_trade INT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = recampus, public AS $$
DECLARE v_item INT; v_status VARCHAR; v_seller INT; v_given INT; v_balance INT;
BEGIN
    SELECT t.item_id, t.status, i.seller_id INTO v_item, v_status, v_seller
    FROM trade t JOIN item i USING (item_id) WHERE t.trade_id = p_trade FOR UPDATE OF t;
    IF NOT FOUND THEN RAISE EXCEPTION '거래 %이(가) 없습니다', p_trade; END IF;
    IF v_status = 'CANCELED' THEN RAISE EXCEPTION '이미 취소된 거래입니다'; END IF;

    -- [3차] 이 거래로 지급된 포인트가 있으면 회수 원장(REVOKE)을 남긴다.
    -- 정책: 이미 포인트를 써서 잔액이 부족하면 잔액이 음수가 되므로 취소하지 않고 관리자 처리로 넘긴다.
    SELECT COALESCE(SUM(amount), 0) INTO v_given
    FROM point_history WHERE trade_id = p_trade AND reason IN ('DONATION', 'FREE_SHARE');
    IF v_given > 0 THEN
        PERFORM 1 FROM member WHERE member_id = v_seller FOR UPDATE;   -- 교환과 같은 잠금 순서
        SELECT COALESCE(SUM(amount), 0) INTO v_balance FROM point_history WHERE member_id = v_seller;
        IF v_balance < v_given THEN
            RAISE EXCEPTION '판매자가 포인트를 이미 사용해 회수할 수 없습니다 (잔액 %, 회수 %), 관리자 처리 필요', v_balance, v_given;
        END IF;
        INSERT INTO point_history(member_id, amount, reason, trade_id)
        VALUES (v_seller, -v_given, 'REVOKE', p_trade);
    END IF;

    UPDATE trade SET status = 'CANCELED' WHERE trade_id = p_trade;
    DELETE FROM donation WHERE trade_id = p_trade;
    UPDATE item SET status = 'ON_SALE', reserved_buyer_id = NULL WHERE item_id = v_item;
END $$;

-- ---------------------------------------------------------------------
-- [3차] 권한 분리: 웹 애플리케이션 계정은 거래·포인트 테이블에 직접 쓰지 못하고
--       위의 SECURITY DEFINER 함수를 통해서만 바꿀 수 있다 (중간 보고서 P3)
-- ---------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'recampus_app') THEN
        CREATE ROLE recampus_app NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'recampus_web') THEN
        CREATE ROLE recampus_web LOGIN PASSWORD 'local-dev-only' IN ROLE recampus_app;
    END IF;
END $$;
GRANT USAGE ON SCHEMA recampus TO recampus_app;
GRANT SELECT ON ALL TABLES IN SCHEMA recampus TO recampus_app;                 -- 조회는 전부 허용
-- 상품은 상태(status)·예약 구매자를 직접 못 바꾸도록 열 단위로만 허용 (상태 변경은 함수로만)
GRANT INSERT (seller_id, category_id, org_id, title, description, price, trade_type, donation_rate, condition) ON item TO recampus_app;
GRANT UPDATE (title, description, price, condition, view_count, category_id) ON item TO recampus_app;
GRANT DELETE ON item TO recampus_app;
GRANT INSERT, UPDATE, DELETE ON item_image, wishlist, chat_room, chat_message TO recampus_app;
GRANT INSERT ON report TO recampus_app;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA recampus TO recampus_app;
REVOKE ALL ON FUNCTION reserve_item, unreserve_item, confirm_trade, write_review, exchange_reward, cancel_trade FROM PUBLIC;
GRANT EXECUTE ON FUNCTION reserve_item, unreserve_item, confirm_trade, write_review, exchange_reward, cancel_trade TO recampus_app;
-- trade, review, donation, point_history, reward, reward_exchange 에는 INSERT/UPDATE/DELETE 권한 없음
