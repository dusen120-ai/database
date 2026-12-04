-- =====================================================================
-- 다시, 캠퍼스 (ReCampus) · 01_schema.sql  (3차 최종본)
-- PostgreSQL 16 기준. 17개 테이블 + 제약조건 + 인덱스
-- 중간 보고서 이후 변경: [3차] 표시 (예약 구매자, 포인트 회수 REVOKE, 3열 인덱스, trigram 검색 인덱스)
-- 실행: psql -d recampus -f 01_schema.sql   (여러 번 실행해도 처음부터 다시 만듦)
-- =====================================================================

DROP SCHEMA IF EXISTS recampus CASCADE;
CREATE SCHEMA recampus;
CREATE EXTENSION IF NOT EXISTS pg_trgm;               -- [3차] 부분 문자열 검색용 (public 스키마)
SET search_path TO recampus, public;

-- ---------------------------------------------------------------------
-- 1. 회원 · 기준정보
-- ---------------------------------------------------------------------
CREATE TABLE department (
    dept_id    SERIAL PRIMARY KEY,
    dept_name  VARCHAR(50) NOT NULL UNIQUE,
    college    VARCHAR(50) NOT NULL
);

CREATE TABLE member (
    member_id   SERIAL PRIMARY KEY,
    dept_id     INT          NOT NULL REFERENCES department(dept_id),
    email       VARCHAR(100) NOT NULL UNIQUE
                CHECK (email LIKE '%@snu.ac.kr'),          -- 학교 메일만 가입
    nickname    VARCHAR(30)  NOT NULL UNIQUE,
    student_no  CHAR(10)     NOT NULL UNIQUE,
    role        VARCHAR(10)  NOT NULL DEFAULT 'USER'
                CHECK (role IN ('USER', 'ADMIN')),
    created_at  TIMESTAMP    NOT NULL DEFAULT now()
    -- trust_score 컬럼은 두지 않음 → v_member_trust 뷰로 계산 (보고서 3-3 참고)
);

CREATE TABLE trade_spot (
    spot_id     SERIAL PRIMARY KEY,
    name        VARCHAR(50) NOT NULL UNIQUE,
    building    VARCHAR(30) NOT NULL,
    description TEXT
);

CREATE TABLE donation_org (
    org_id      SERIAL PRIMARY KEY,
    name        VARCHAR(50) NOT NULL UNIQUE,
    field       VARCHAR(30) NOT NULL,
    description TEXT,
    is_active   BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE category (
    category_id SERIAL PRIMARY KEY,
    parent_id   INT REFERENCES category(category_id),   -- NULL이면 대분류
    name        VARCHAR(30) NOT NULL,
    UNIQUE (parent_id, name),
    CHECK (parent_id IS NULL OR parent_id <> category_id)
);

-- ---------------------------------------------------------------------
-- 2. 상품
-- ---------------------------------------------------------------------
CREATE TABLE item (
    item_id       SERIAL PRIMARY KEY,
    seller_id     INT NOT NULL REFERENCES member(member_id),
    category_id   INT NOT NULL REFERENCES category(category_id),
    org_id        INT REFERENCES donation_org(org_id),     -- 기부 연계 판매일 때만
    title         VARCHAR(100) NOT NULL,
    description   TEXT,
    price         INT NOT NULL CHECK (price >= 0),
    trade_type    VARCHAR(10) NOT NULL
                  CHECK (trade_type IN ('SALE', 'FREE', 'DONATION')),
    donation_rate SMALLINT NOT NULL DEFAULT 0
                  CHECK (donation_rate BETWEEN 0 AND 100),
    condition     VARCHAR(10) NOT NULL
                  CHECK (condition IN ('NEW', 'GOOD', 'FAIR', 'POOR')),
    status        VARCHAR(10) NOT NULL DEFAULT 'ON_SALE'
                  CHECK (status IN ('ON_SALE', 'RESERVED', 'SOLD', 'HIDDEN')),
    view_count    INT NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    reserved_buyer_id INT REFERENCES member(member_id),  -- [3차] 예약중일 때 예약한 구매자
    created_at    TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT ck_item_reserved CHECK ((status = 'RESERVED') = (reserved_buyer_id IS NOT NULL)),
    -- 거래 유형별 규칙: 한 행 안에서 판단할 수 있는 업무 규칙은 CHECK로 강제
    CONSTRAINT ck_item_type_rule CHECK (
        (trade_type = 'SALE'     AND org_id IS NULL     AND donation_rate = 0 AND price > 0) OR
        (trade_type = 'FREE'     AND org_id IS NULL     AND donation_rate = 0 AND price = 0) OR
        (trade_type = 'DONATION' AND org_id IS NOT NULL AND donation_rate BETWEEN 1 AND 100 AND price > 0)
    )
);

CREATE TABLE item_image (
    image_id   SERIAL PRIMARY KEY,
    item_id    INT NOT NULL REFERENCES item(item_id) ON DELETE CASCADE,
    url        VARCHAR(300) NOT NULL,
    sort_order SMALLINT NOT NULL DEFAULT 1 CHECK (sort_order >= 1),
    UNIQUE (item_id, sort_order)
);

CREATE TABLE wishlist (
    member_id  INT NOT NULL REFERENCES member(member_id) ON DELETE CASCADE,
    item_id    INT NOT NULL REFERENCES item(item_id)     ON DELETE CASCADE,
    created_at TIMESTAMP NOT NULL DEFAULT now(),
    PRIMARY KEY (member_id, item_id)                     -- 같은 상품 중복 찜 방지
);

-- ---------------------------------------------------------------------
-- 3. 소통 · 거래
-- ---------------------------------------------------------------------
CREATE TABLE chat_room (
    room_id    SERIAL PRIMARY KEY,
    item_id    INT NOT NULL REFERENCES item(item_id),
    buyer_id   INT NOT NULL REFERENCES member(member_id),
    created_at TIMESTAMP NOT NULL DEFAULT now(),
    UNIQUE (item_id, buyer_id)                           -- 상품당 구매자별 방 1개
);

CREATE TABLE chat_message (
    message_id SERIAL PRIMARY KEY,
    room_id    INT NOT NULL REFERENCES chat_room(room_id) ON DELETE CASCADE,
    sender_id  INT NOT NULL REFERENCES member(member_id),
    content    TEXT NOT NULL CHECK (length(trim(content)) > 0),
    sent_at    TIMESTAMP NOT NULL DEFAULT now(),
    is_read    BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE trade (
    trade_id    SERIAL PRIMARY KEY,
    item_id     INT NOT NULL REFERENCES item(item_id),
    buyer_id    INT NOT NULL REFERENCES member(member_id),
    spot_id     INT NOT NULL REFERENCES trade_spot(spot_id),
    final_price INT NOT NULL CHECK (final_price >= 0),
    status      VARCHAR(10) NOT NULL DEFAULT 'DONE'
                CHECK (status IN ('DONE', 'CANCELED')),
    traded_at   TIMESTAMP NOT NULL DEFAULT now()
);
-- 1차 설계: item_id UNIQUE → 테스트 중 "취소 후 재거래 불가" 문제 발견 (보고서 6장)
-- 수정: 취소되지 않은 거래만 상품당 1건 (부분 유니크 인덱스)
CREATE UNIQUE INDEX uq_trade_item_active ON trade(item_id) WHERE status <> 'CANCELED';

CREATE TABLE review (
    review_id   SERIAL PRIMARY KEY,
    trade_id    INT NOT NULL REFERENCES trade(trade_id),
    reviewer_id INT NOT NULL REFERENCES member(member_id),
    reviewee_id INT NOT NULL REFERENCES member(member_id),
    rating      SMALLINT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment     TEXT,
    created_at  TIMESTAMP NOT NULL DEFAULT now(),
    UNIQUE (trade_id, reviewer_id),                      -- 거래당 1인 1후기
    CHECK (reviewer_id <> reviewee_id)
);

CREATE TABLE donation (
    donation_id SERIAL PRIMARY KEY,
    trade_id    INT NOT NULL UNIQUE REFERENCES trade(trade_id),
    org_id      INT NOT NULL REFERENCES donation_org(org_id),
    member_id   INT NOT NULL REFERENCES member(member_id),   -- 기부한 판매자
    amount      INT NOT NULL CHECK (amount > 0),             -- 거래 시점 스냅샷
    donated_at  TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE report (
    report_id        SERIAL PRIMARY KEY,
    reporter_id      INT NOT NULL REFERENCES member(member_id),
    target_item_id   INT REFERENCES item(item_id),
    target_member_id INT REFERENCES member(member_id),
    reason           TEXT NOT NULL,
    status           VARCHAR(10) NOT NULL DEFAULT 'PENDING'
                     CHECK (status IN ('PENDING', 'ACCEPTED', 'REJECTED')),
    created_at       TIMESTAMP NOT NULL DEFAULT now(),
    handled_at       TIMESTAMP,
    CHECK (target_item_id IS NOT NULL OR target_member_id IS NOT NULL),   -- 대상은 최소 1개
    CHECK ((status = 'PENDING') = (handled_at IS NULL))                    -- 처리 상태와 처리 시각 일치
);

-- ---------------------------------------------------------------------
-- 4. 나눔 포인트
-- ---------------------------------------------------------------------
CREATE TABLE reward (
    reward_id      SERIAL PRIMARY KEY,
    name           VARCHAR(50) NOT NULL,
    partner_name   VARCHAR(50) NOT NULL,
    required_point INT NOT NULL CHECK (required_point > 0),
    stock          INT NOT NULL CHECK (stock >= 0),          -- 재고 음수 금지
    is_active      BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE reward_exchange (
    exchange_id  SERIAL PRIMARY KEY,
    member_id    INT NOT NULL REFERENCES member(member_id),
    reward_id    INT NOT NULL REFERENCES reward(reward_id),
    used_point   INT NOT NULL CHECK (used_point > 0),
    status       VARCHAR(10) NOT NULL DEFAULT 'ISSUED'
                 CHECK (status IN ('ISSUED', 'USED', 'CANCELED')),
    exchanged_at TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE point_history (
    point_id    SERIAL PRIMARY KEY,
    member_id   INT NOT NULL REFERENCES member(member_id),
    amount      INT NOT NULL CHECK (amount <> 0),
    reason      VARCHAR(12) NOT NULL
                CHECK (reason IN ('DONATION', 'FREE_SHARE', 'EXCHANGE', 'REFUND', 'REVOKE')),
    trade_id    INT REFERENCES trade(trade_id),
    exchange_id INT REFERENCES reward_exchange(exchange_id),
    created_at  TIMESTAMP NOT NULL DEFAULT now(),
    -- 적립은 +, 사용은 −, 그리고 근거(거래 또는 교환)가 반드시 하나 있어야 함
    CONSTRAINT ck_point_source CHECK (
        (reason IN ('DONATION', 'FREE_SHARE') AND amount > 0 AND trade_id IS NOT NULL AND exchange_id IS NULL) OR
        (reason = 'EXCHANGE' AND amount < 0 AND exchange_id IS NOT NULL AND trade_id IS NULL) OR
        (reason = 'REFUND'   AND amount > 0 AND exchange_id IS NOT NULL AND trade_id IS NULL) OR
        (reason = 'REVOKE'   AND amount < 0 AND trade_id IS NOT NULL AND exchange_id IS NULL)   -- [3차] 거래 취소 시 회수
    )
);
-- 같은 거래로 같은 사유의 포인트가 두 번 적립되지 않도록
CREATE UNIQUE INDEX uq_point_trade_once ON point_history(trade_id, reason) WHERE trade_id IS NOT NULL;
CREATE UNIQUE INDEX uq_point_exchange_once ON point_history(exchange_id, reason) WHERE exchange_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- 5. 인덱스 (PostgreSQL은 FK에 인덱스를 자동으로 만들지 않음)
-- ---------------------------------------------------------------------
-- [3차] (category_id, status) → 정렬 열까지 포함한 3열 인덱스로 교체 (중간 보고서 E1 실행 계획 근거)
CREATE INDEX idx_item_cat_status_created ON item(category_id, status, created_at DESC);
CREATE INDEX idx_item_created_at      ON item(created_at DESC);        -- 최신순 목록
CREATE INDEX idx_item_seller          ON item(seller_id);              -- 마이페이지 내 상품
CREATE INDEX idx_chat_message_room    ON chat_message(room_id, sent_at); -- 채팅방 대화 순서대로
CREATE INDEX idx_point_member         ON point_history(member_id);     -- 잔액 계산
CREATE INDEX idx_wishlist_item        ON wishlist(item_id);            -- 상품별 찜 수 (PK는 member_id가 앞)
CREATE INDEX idx_review_reviewee      ON review(reviewee_id);          -- 회원 신뢰도
CREATE INDEX idx_item_title_trgm      ON item USING gin (title gin_trgm_ops);  -- [3차] ILIKE '%키워드%' 검색
