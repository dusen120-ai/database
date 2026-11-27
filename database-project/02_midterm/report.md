# 다시, 캠퍼스 (ReCampus) 중간 보고서

**기부 연계형 캠퍼스 중고·나눔 거래 플랫폼의 데이터베이스 설계와 검증**

이연주 · 경제학부 2024-14911 · 2026-2학기 데이터베이스 프로젝트 2차 · 2026.11.29

---

## 1. 프로젝트 개요와 목적

ReCampus는 같은 학교 학생끼리 물건을 **판매·무료 나눔·기부 연계 판매**하고, 나눔과 기부에 참여한 학생에게 **나눔 포인트**를 주어 제휴 매장 쿠폰으로 교환하게 하는 서비스이다. 1차 기획 발표에서는 문제 정의, 비즈니스 모델, 17개 테이블의 예상 구조, "거래 한 건, 여섯 번의 기록"이라는 데이터 흐름(상품 등록 → 구매 문의 → 거래 확정 → 후기 작성 → 포인트 적립 → 리워드 교환)을 제시했다. 2차에서는 이 기획을 그대로 이어받아 **PostgreSQL 16 데이터베이스로 구현했고, 발표에서 말로만 설명했던 규칙과 트랜잭션이 실제로 지켜지는지 테스트로 검증했다.**

| 구분 | 1차 기획 발표 (10월) | 2차 중간 점검 (현재) |
|---|---|---|
| 테이블 | 17개 예상 구조, 5개 영역 | 17개 DDL 구현: PK 17 · FK 29 · UNIQUE 11 · CHECK 27, 부분 유니크 인덱스 3 |
| 데이터 | 없음 | 샘플 약 1,150행 (회원 30, 상품 80, 거래 35 등) 생성 스크립트 |
| 업무 로직 | 거래 확정·리워드 교환 트랜잭션을 개념으로 제시 | 뷰 3개 + 트랜잭션 함수 4개로 구현 |
| SQL | 통계·검색 활용 계획 6개 | 핵심 쿼리 12개 실행, 결과 확인 |
| 검증 | 없음 | 무결성 테스트 36건, 트랜잭션 5건, 동시성 2건, 실행 계획 3건 |

보고서는 **왜 이렇게 설계했는지 → 무엇을 구현했는지 → 어떻게 검증했는지 → 무엇이 남았는지** 순서로 정리했다. 모든 SQL과 실행 로그는 GitHub `database-project/02_midterm/` 폴더에 올렸고, `run_all.sh` 한 번으로 처음부터 다시 실행할 수 있게 했다.

## 2. 해결하려는 문제와 요구사항

1차 발표에서 정의한 문제는 네 가지였다. ① 졸업·휴학·기숙사 퇴사·이사철마다 책, 가전, 가구가 대량으로 버려진다. ② 기존 중고 앱은 지역 단위라 같은 학교 학생을 찾기 어렵고, 전공서처럼 교내 수요만 있는 물건은 거래가 잘 이뤄지지 않는다. ③ 커뮤니티·단톡방의 나눔 글은 흩어져 있어 찾기 어렵고 기록이 남지 않는다. ④ 기부는 번거롭고, 판매자가 손해를 보는 구조라 자발적인 동기만으로는 참여가 이어지기 어렵다. 이를 **학교 인증 거래 + 나눔 + 기부를 하나의 데이터 흐름으로 연결**해 해결하는 것이 목표이다.

2차에서는 요구사항을 **기능 요구사항**과, 데이터베이스가 반드시 지켜야 하는 **데이터 규칙**으로 나누었다. 데이터 규칙은 설계와 테스트의 기준이 되므로 각 규칙을 어디에서 강제할지까지 정했다.

| 기능 요구사항 | 내용 |
|---|---|
| F1 회원 | 학교 이메일 인증 가입, 학과, 거래 신뢰도(후기 평점) 표시 |
| F2 상품 | 판매/나눔/기부 연계 등록, 사진 여러 장, 상태(판매중→예약중→판매완료) |
| F3 탐색 | 카테고리·가격대·거래 방식 필터, 키워드 검색, 최신순·가격순 정렬, 찜 |
| F4 거래 | 상품별 1:1 채팅, 거래 확정(최종가·교내 장소), 취소 |
| F5 기부·포인트 | 거래 확정 시 기부 자동 기록, 구매자 후기 후 포인트 적립, 리워드 교환 |
| F6 통계 | 기부처별 기부액, 카테고리별 거래가, 학과별 참여, 포인트 랭킹 |

| 데이터 규칙 | 강제 위치 |
|---|---|
| R1 학교 메일(@snu.ac.kr)만 가입, 이메일·닉네임·학번은 중복 불가 | CHECK, UNIQUE |
| R2 거래 유형별 규칙: 나눔은 0원·기부처 없음, 기부 연계는 기부처 필수·비율 1~100% | CHECK (한 행 안) |
| R3 한 상품은 동시에 하나의 유효한 거래만 가짐 (취소 후 재거래는 가능) | 부분 UNIQUE 인덱스 |
| R4 판매자는 자기 상품을 살 수 없고, 후기는 거래 당사자만 상대방에게 1번 | 함수 + UNIQUE |
| R5 기부액은 거래 시점의 `최종가 × 기부비율`로 고정 | 함수 (스냅샷 저장) |
| R6 포인트는 구매자 후기가 있어야 지급되고, 같은 거래로 두 번 지급되지 않음 | 함수 + 부분 UNIQUE |
| R7 포인트 잔액과 리워드 재고는 음수가 될 수 없음 (동시 요청 포함) | 함수 + 행 잠금 + CHECK |
| R8 포인트 변동은 근거(거래 또는 교환)가 있어야 함 | CHECK |

## 3. 데이터베이스 설계 방향

1차 발표의 "이렇게 설계한 이유" 세 가지(희망가와 거래가 분리, 기부액은 거래 시점 값으로 저장, 포인트는 원장 방식)를 유지하고, 구현 과정에서 원칙 두 가지를 더해 다섯 가지 원칙으로 설계했다.

1. **사실은 한 곳에만 저장했다.** 회원 신뢰도와 포인트 잔액은 후기·포인트 내역에서 계산할 수 있는 값이므로 `member`에 컬럼으로 두지 않고 뷰(`v_member_trust`, `v_member_point`)로 계산했다. 1차에서는 `trust_score`를 저장할지 정하지 않았는데, 저장하면 후기가 바뀔 때마다 갱신을 놓칠 위험이 있고 현재 규모에서는 계산 비용이 작아 **계산 방식으로 결정했다.**
2. **포인트는 원장(ledger)으로 기록했다.** 잔액만 저장하면 언제 왜 바뀌었는지 알 수 없다. 그래서 `point_history`에 +적립/−사용을 모두 쌓고, 행마다 근거(`trade_id` 또는 `exchange_id`)를 반드시 남기도록 했다.
3. **시간이 지나면 바뀌는 값은 거래 시점에 스냅샷으로 남겼다.** 희망가(`item.price`)와 실제 거래가(`trade.final_price`)를 분리했고, 기부액(`donation.amount`)은 거래 순간에 계산해 저장했다. 그래서 나중에 판매자가 기부 비율을 바꿔도 이미 발생한 기부 기록은 변하지 않는다.
4. **한 행 안에서 판단할 수 있는 규칙은 CHECK로, 여러 테이블을 봐야 하는 규칙은 함수로 강제했다.** "나눔이면 가격 0원"은 `item` 한 행만 보면 되므로 CHECK로 막았고, "판매자 ≠ 구매자"는 `item`과 `trade`를 함께 봐야 하므로 `confirm_trade` 함수에서 검사했다.
5. **여러 테이블을 함께 바꾸는 업무는 하나의 트랜잭션 함수로 묶었다.** 1차 발표에서 제시한 거래 확정 트랜잭션과 리워드 교환 트랜잭션에 후기 작성(review + 포인트 적립)과 거래 취소를 더해 함수 4개로 만들었고, 중간에 하나라도 실패하면 전부 취소되게 했다.

**정규화.** 상품 사진은 개수가 상품마다 달라 `item_image`로 분리했고(1NF), 찜·리워드 교환 같은 M:N 관계는 `wishlist`, `reward_exchange`로 풀었다. 학과·거래 장소·기부처·카테고리는 별도 테이블로 두어 이름이 바뀌어도 한 곳만 고치면 되게 했다(3NF). 정규화를 깨는 대신, 목록 화면처럼 여러 테이블을 자주 조인하는 곳은 뷰(`v_item_list`)로 묶었다.

## 4. 주요 엔터티와 관계 (ERD)

![](erd/erd.png)

*그림 1. ReCampus ERD (17개 테이블, 5개 영역). member를 참조하는 FK 11개는 선 대신 파란 태그로 표시했다. 고해상도 그림은 별첨 `erd/erd.png`.*

| 관계 | 카디널리티 | 설계 이유 |
|---|---|---|
| member – item | 1 : N | 한 회원이 여러 상품을 등록 (`seller_id`) |
| category – category | 1 : N (자기참조) | 대분류(도서) > 소분류(전공서) 계층 |
| member ↔ item (찜) | M : N → `wishlist` | 복합 PK `(member_id, item_id)`로 중복 찜 방지 |
| item – chat_room – chat_message | 1 : N : N | 한 상품에 여러 구매 희망자가 각각 채팅, `UNIQUE(item_id, buyer_id)` |
| item – trade | 1 : 0..1 (유효 거래 기준) | 취소된 거래는 이력으로 남기고, 유효 거래는 상품당 1건 (1차의 1:0..1에서 수정) |
| trade – review | 1 : 0..2 | 판매자·구매자가 서로 1개씩 |
| trade – donation | 1 : 0..1 | 기부 연계 상품의 거래일 때만 기부 발생 |
| member ↔ reward (교환) | M : N → `reward_exchange` | 교환 1건당 포인트 차감 원장 1건 (`point_history.exchange_id`) |

## 5. 테이블 구조와 주요 제약조건

| 영역 | 테이블 (PK) | 주요 FK | 주요 UNIQUE / CHECK |
|---|---|---|---|
| 회원·기준 | department (dept_id) | – | dept_name UQ |
| | member (member_id) | dept_id | email·nickname·student_no UQ, email LIKE '%@snu.ac.kr', role IN (USER, ADMIN) |
| | trade_spot (spot_id), donation_org (org_id) | – | name UQ |
| 상품 | category (category_id) | parent_id → category | (parent_id, name) UQ, 자기 자신을 부모로 금지 |
| | item (item_id) | seller_id, category_id, org_id(NULL) | **ck_item_type_rule**(R2), price ≥ 0, status·condition 값 목록 |
| | item_image (image_id) | item_id (CASCADE) | (item_id, sort_order) UQ |
| | wishlist (member_id, item_id) | 둘 다 FK (CASCADE) | 복합 PK |
| 소통·거래 | chat_room (room_id) | item_id, buyer_id | (item_id, buyer_id) UQ |
| | chat_message (message_id) | room_id (CASCADE), sender_id | 공백만 있는 메시지 금지 |
| | trade (trade_id) | item_id, buyer_id, spot_id | **uq_trade_item_active**: 취소 아닌 거래만 item_id 유일 |
| | review (review_id) | trade_id, reviewer_id, reviewee_id | (trade_id, reviewer_id) UQ, rating 1~5, 자기 자신 평가 금지 |
| | report (report_id) | reporter_id, target_item_id, target_member_id | 대상 최소 1개, 처리 상태 ↔ 처리 시각 일치 |
| 기부 | donation (donation_id) | trade_id (UQ), org_id, member_id | amount > 0 |
| 포인트 | reward (reward_id) | – | required_point > 0, **stock ≥ 0** |
| | reward_exchange (exchange_id) | member_id, reward_id | used_point > 0 |
| | point_history (point_id) | member_id, trade_id, exchange_id | **ck_point_source**(R8, 부호 규칙), (trade_id, reason)·(exchange_id, reason) 부분 UQ |

가장 중요한 두 CHECK는 다음과 같다. 거래 유형별 규칙을 한 제약으로 묶어, 애플리케이션 코드가 실수해도 DB가 잘못된 상품을 거부하도록 했다.

```sql
CONSTRAINT ck_item_type_rule CHECK (
  (trade_type = 'SALE'     AND org_id IS NULL     AND donation_rate = 0 AND price > 0) OR
  (trade_type = 'FREE'     AND org_id IS NULL     AND donation_rate = 0 AND price = 0) OR
  (trade_type = 'DONATION' AND org_id IS NOT NULL AND donation_rate BETWEEN 1 AND 100 AND price > 0))

CONSTRAINT ck_point_source CHECK (   -- 적립은 +와 거래 근거, 사용은 −와 교환 근거
  (reason IN ('DONATION','FREE_SHARE') AND amount > 0 AND trade_id IS NOT NULL AND exchange_id IS NULL) OR
  (reason = 'EXCHANGE' AND amount < 0 AND exchange_id IS NOT NULL AND trade_id IS NULL) OR
  (reason = 'REFUND'   AND amount > 0 AND exchange_id IS NOT NULL AND trade_id IS NULL))
```

**인덱스.** PostgreSQL은 FK에 인덱스를 자동으로 만들지 않으므로, 화면에서 자주 쓰는 조회 조건에 맞춰 7개를 추가했다: `item(category_id, status)`, `item(created_at DESC)`, `item(seller_id)`, `chat_message(room_id, sent_at)`, `point_history(member_id)`, `wishlist(item_id)`, `review(reviewee_id)`.

## 6. 현재까지 구현한 기능과 주요 SQL

| 파일 | 구현 내용 |
|---|---|
| `sql/01_schema.sql` | 17개 테이블, PK/FK/UNIQUE/CHECK, 부분 유니크 인덱스 3개, 조회용 인덱스 7개 |
| `sql/02_views_functions.sql` | 뷰 3개(포인트 잔액, 신뢰도, 상품 목록), 함수 4개(거래 확정·후기 작성·리워드 교환·거래 취소) |
| `sql/03_seed.sql` | 샘플 데이터. `tools/gen_seed.py`가 고정 시드로 생성하며, **거래·후기·교환은 위 함수를 그대로 호출**해 기부·포인트가 실제 규칙대로 생기게 했다 |
| `sql/04_core_queries.sql` | 화면용 쿼리 6개(목록·검색·상세·채팅·마이페이지 2개), 통계 쿼리 6개 |
| `sql/05`~`08`, `tests/07` | 무결성·트랜잭션·동시성·실행 계획 테스트 (7장) |

1차 발표의 6단계 계획 중 **DB 설계, 샘플 데이터, SQL 구현 단계까지 진행했다.** 웹 애플리케이션(Node.js + React)은 아직 시작하지 않았고, 이번 단계에서는 DB 계층을 먼저 완성하고 검증하는 데 집중했다. 화면 기능을 각각 SQL로 먼저 확인해 두었기 때문에, 이후 API는 이 쿼리와 함수를 호출하는 형태로 만들 계획이다.

**① 거래 확정 함수 (핵심 부분).** 같은 상품을 두 사람이 동시에 확정하지 못하도록 상품 행을 잠근 뒤, 상태·판매자·가격을 검사하고 세 테이블을 함께 바꾸도록 했다.

```sql
SELECT * INTO v_item FROM item WHERE item_id = p_item FOR UPDATE;      -- 상품 행 잠금
IF v_item.status NOT IN ('ON_SALE','RESERVED') THEN RAISE EXCEPTION '이미 거래가 끝난 상품입니다'; END IF;
IF v_item.seller_id = p_buyer THEN RAISE EXCEPTION '판매자는 자신의 상품을 구매할 수 없습니다'; END IF;
INSERT INTO trade(item_id, buyer_id, spot_id, final_price) VALUES (...) RETURNING trade_id INTO v_trade;
UPDATE item SET status = 'SOLD' WHERE item_id = p_item;
IF v_item.trade_type = 'DONATION' THEN                                  -- 기부액 스냅샷
  INSERT INTO donation(trade_id, org_id, member_id, amount)
  VALUES (v_trade, v_item.org_id, v_item.seller_id, p_final_price * v_item.donation_rate / 100);
END IF;
```

**② 리워드 교환 함수.** 잔액을 확인하고 차감하는 사이에 다른 요청이 끼어들면 잔액이 음수가 되거나 재고보다 많이 교환될 수 있다. 그래서 회원 행과 리워드 행을 먼저 잠그고 나서 잔액·재고를 확인하도록 했다(7-4에서 효과를 검증했다).

```sql
PERFORM 1 FROM member WHERE member_id = p_member FOR UPDATE;            -- 같은 회원의 동시 교환 직렬화
SELECT required_point, stock INTO v_need, v_stock FROM reward WHERE reward_id = p_reward FOR UPDATE;
SELECT COALESCE(SUM(amount),0) INTO v_balance FROM point_history WHERE member_id = p_member;
IF v_stock <= 0 OR v_balance < v_need THEN RAISE EXCEPTION ...; END IF;
INSERT INTO reward_exchange ... ;  INSERT INTO point_history(..., -v_need, 'EXCHANGE', v_ex);
UPDATE reward SET stock = stock - 1 WHERE reward_id = p_reward;
```

**③ 통계 쿼리 예: 대분류별 평균 거래가와 희망가 대비 할인율.** 1차 발표의 "카테고리별 평균 거래가(다중 JOIN + AVG)"를 구현했다. 자기참조 카테고리를 두 번 조인해 소분류 상품을 대분류로 묶었고, 희망가와 최종가를 분리 저장했기 때문에 흥정 정도까지 계산할 수 있었다.

```sql
SELECT pc.name AS 대분류, COUNT(*) AS 거래수, ROUND(AVG(t.final_price)) AS 평균거래가,
       ROUND(AVG(1 - t.final_price::numeric / NULLIF(i.price, 0)) * 100, 1) AS 평균할인율
FROM trade t JOIN item i USING (item_id)
JOIN category c ON c.category_id = i.category_id JOIN category pc ON pc.category_id = c.parent_id
WHERE t.status = 'DONE' AND i.trade_type <> 'FREE'
GROUP BY pc.category_id, pc.name ORDER BY 거래수 DESC;
```

| 대분류 | 거래수 | 평균거래가 | 평균할인율 |
|---|---|---|---|
| 도서 | 9 | 11,333 | 10.9% |
| 가구·생활 | 8 | 14,625 | 11.4% |
| 의류·잡화 | 6 | 11,333 | 20.7% |
| 전자기기 | 4 | 80,250 | 15.6% |

1차 발표에서 계획한 나머지 통계(기부처별 누적 기부액, 찜은 많은데 안 팔린 상품, 학과별 참여, 평균보다 평점 높은 판매자, 포인트 랭킹)도 모두 실행했고, 결과는 별첨 `logs/04_core_queries.log`에 정리했다.

## 7. 테스트 결과

**환경.** PostgreSQL 16.15에서 별도 스키마 `recampus`를 만들어 테스트했다. 샘플 데이터는 학과 8, 회원 30, 카테고리 17(대 5·소 12), 상품 80, 사진 209, 찜 267, 채팅방 55, 메시지 344, 거래 35, 후기 51, 기부 8, 포인트 내역 18, 리워드 교환 6, 신고 4건이다.

### 7-1. 무결성·업무 규칙 테스트 (36건)

잘못된 데이터를 일부러 넣어 보고, **기대한 오류 코드로 거부되는지** 자동으로 판정하는 테스트를 만들었다(`expect_fail(이름, SQL, 기대 SQLSTATE)`). 테스트는 실행 후 모두 되돌려 데이터에 영향이 없게 했다.

| 분류 | 건수 | 대표 사례 | 결과 |
|---|---|---|---|
| 회원 (UNIQUE·CHECK·FK) | 3 | gmail 가입 → 23514, 이메일 중복 → 23505 | 3 PASS |
| 상품 규칙 | 8 | 나눔인데 5,000원 / 기부 연계인데 기부처 없음 / 기부율 120% → 모두 ck_item_type_rule로 거부 | 8 PASS |
| 찜·채팅·삭제 | 5 | 중복 찜, 같은 구매자 채팅방 2개, 상품 삭제 시 사진·찜 CASCADE, 거래 기록 있는 상품 삭제 거부 | 5 PASS |
| 거래·후기·기부·신고 | 8 | 같은 상품 유효 거래 2건, 별점 6점, 자기 자신 후기, 거래 1건에 기부 2건 | 8 PASS |
| 포인트 원장 | 4 | 근거 없는 적립, 사용인데 + 금액, 같은 거래로 2번 적립, 재고 −1 | 4 PASS |
| 함수 업무 규칙 | 5 | 판매자가 자기 상품 구매, 팔린 상품 재확정, 나눔을 3,000원에 거래, 제3자 후기, 잔액 부족 교환 | 5 PASS |
| **아직 못 막는 경우** | 3 | G01 채팅 당사자가 아닌 회원의 메시지, G02 함수를 거치지 않은 판매자=구매자 거래, G03 비활성 기부처 지정 | **3 GAP** |

**33건이 PASS, 3건이 GAP으로 나왔다.** GAP은 실패를 숨기지 않고 "막혀야 하지만 현재는 통과됨"으로 기록한 항목이며, 해결 방안은 8장에 정리했다.

### 7-2. 거래 전체 흐름 시나리오 (T1)

1차 발표의 "거래 한 건, 여섯 번의 기록" 흐름을 실제 데이터로 따라가 보았다. 기부 연계 상품(희망가 20,000원, 기부율 30%)을 18,000원에 거래하는 과정을 단계별로 확인했다.

| 단계 | 기대 | 실제 |
|---|---|---|
| 거래 확정 | 상품 SOLD, 기부액 18,000 × 30% = 5,400원 | SOLD, 5,400원 (관악 푸드뱅크) |
| 판매자 후기만 작성 | 포인트 미지급 | 적립 0건 |
| 구매자 후기 작성 | 판매자에게 기부액의 10% = 540P | 540P (DONATION) |
| 아메리카노 쿠폰(300P) 교환 | 잔액 640 → 340, 재고 14 → 13 | 640 → 340, 14 → 13 |

### 7-3. 원자성과 취소 시나리오 (T2~T5)

- **T2 원자성:** 거래 확정의 마지막 단계(기부 INSERT)가 실패하도록 임시 CHECK를 걸고 실행했다. 앞에서 이미 실행된 trade INSERT와 item UPDATE까지 모두 취소되어 **상품은 ON_SALE, 거래 0건, 기부 0건**으로 남았다. 1차 발표에서 말한 "상품은 팔렸는데 기부 기록이 없는 상태"가 생기지 않음을 확인했다.
- **T3 취소 후 재거래:** 거래 취소 후 다른 구매자와 재거래하는 흐름이 정상 동작했다(취소 거래 1건 + 유효 거래 1건, 기부는 유효 거래에만 2,800원). 같은 시나리오를 1차 설계(`trade.item_id UNIQUE`)로 돌리면 `duplicate key ... trade_item_id_key` 오류가 났다(8장 P1).
- **T4:** 포인트가 이미 지급된 거래의 취소는 함수에서 거부되도록 했다(임시 방어, 8장 P4).
- **T5 정합성 점검 쿼리 6종**(팔렸는데 유효 거래 없음, 기부 누락, 기부액 계산 불일치, 음수 잔액, 교환-차감 불일치, 후기 없는 포인트)을 실행했고 **모두 0건이 나왔다.**

### 7-4. 동시성 테스트 (두 세션 동시 실행)

`tests/07_concurrency.sh`로 psql 세션 두 개를 0.5초 간격으로 띄워, 잠금이 없는 비교용 함수(`naive_exchange`: 조회 → 2초 대기 → 차감)와 실제 구현(`exchange_reward`)을 비교했다. 원본 DB를 복제한 DB에서 실행했다.

| 시나리오 | 잠금 없는 버전 | 실제 구현 (FOR UPDATE) |
|---|---|---|
| C1. 재고 1개 리워드를 회원 2명이 동시 교환 | **두 명 모두 성공 → 재고 1개인데 2건 교환** (재고는 0으로 덮어써져 문제가 숨겨짐) | 세션 B가 A의 커밋까지 대기한 뒤 "재고가 없습니다"로 실패, 1건만 교환 |
| C2. 잔액 200P 회원이 150P 쿠폰을 두 기기에서 동시 교환 | **두 번 모두 성공 → 잔액 −100P** | B는 대기한 뒤 "잔액 50, 필요 150"으로 실패, 잔액 50P |

단일 세션 테스트만으로는 보이지 않는 **갱신 손실(lost update)** 문제를 실제로 재현했고, 행 잠금으로 해결되는 것을 확인했다.

### 7-5. 인덱스 효과 (실행 계획 비교)

샘플 80건으로는 차이가 보이지 않아, 복제 DB에 상품 10만 건과 메시지 50만 건을 추가하고 `EXPLAIN ANALYZE`로 비교했다.

| 쿼리 | 인덱스 없음 | 현재 인덱스 | 비고 |
|---|---|---|---|
| E1 카테고리+판매중 최신 20개 | Seq Scan + 정렬, 6.26 ms | `item(created_at)` 사용, 0.34 ms (542행을 읽고 버림) | 3열 인덱스 `(category_id, status, created_at DESC)` 실험 시 **0.06 ms**, 버리는 행 0 |
| E2 채팅방 대화 시간순 | Parallel Seq Scan, 14.16 ms | Bitmap Index Scan, **0.20 ms** | 약 70배 |
| E3 제목 부분 검색 `ILIKE '%냉장고%'` | – | Seq Scan, 32.4 ms | B-tree로는 개선 불가 (8장 P6) |

E1에서는 미리 만든 `(category_id, status)` 인덱스를 옵티마이저가 고르지 않았다. 정렬 기준(`created_at`)까지 포함한 3열 인덱스로 바꿔야 한다는 점을 실행 계획을 통해 알게 되었다.

## 8. 발견한 문제점과 개선할 부분

| # | 문제 | 발견 경로 | 상태 / 개선 방안 |
|---|---|---|---|
| P1 | 1차 설계의 `trade.item_id UNIQUE` 때문에 **거래를 취소하면 그 상품을 다시 팔 수 없었다** | T3 시나리오 | **해결했다.** 취소되지 않은 거래만 유일하게 하는 부분 유니크 인덱스로 바꿨다 |
| P2 | 기부 1건(39,000원)으로 **3,900P가 적립**되어 텀블러(800P) 4개를 바꿀 수 있었다. 고가 상품 몇 건이 포인트 랭킹을 독점한다 | 통계 S6 결과 검토 | 미해결. 1차 발표의 적립률(기부액의 10%)은 유지하되 건당 상한(예: 1,000P) 또는 월 상한을 둘 예정이다 |
| P3 | G01~G03: 채팅 당사자 확인, 함수 밖에서 직접 INSERT한 거래, 비활성 기부처 지정을 DB가 막지 못했다 | 무결성 테스트 GAP | 트리거로 보완하거나, 애플리케이션 계정에는 테이블 INSERT 권한 대신 함수 실행 권한만 줄 예정이다 |
| P4 | 포인트가 지급된 거래를 취소할 때 **포인트 회수 로직이 없다** (현재는 취소 자체를 막았다) | T4 설계 중 | `reason = 'REVOKE'`(음수, trade_id 근거)를 추가해 취소 시 회수 원장을 남길 예정이다. 회수 후 잔액이 음수가 되는 경우의 정책도 정해야 한다 |
| P5 | `(category_id, status)` 인덱스가 실제로는 쓰이지 않았다 | E1 실행 계획 | 3열 복합 인덱스로 교체한다 (0.34 → 0.06 ms 확인) |
| P6 | 제목 부분 검색은 B-tree 인덱스를 쓸 수 없어 전체 스캔이 일어났다 | E3 실행 계획 | `pg_trgm` 확장과 GIN 인덱스를 적용한 뒤 다시 측정한다 |
| P7 | 샘플 데이터의 가격 범위를 소분류 단위로 잡아 "마우스 87,000원" 같은 비현실적인 값이 생겼다 | 통계 결과 검토 | 상품명별 가격 범위로 생성기를 고치고, 데이터 양도 늘려 통계의 의미를 확보한다 |
| P8 | 상품을 예약중(RESERVED)으로 바꾸는 흐름과, 채팅방과 거래를 잇는 정보가 없다 | 기능 점검 | `reserve_item` 함수를 추가하고, trade에 `room_id`를 기록할지 결정한다 |

## 9. 남은 작업과 최종 프로젝트까지의 계획

1차 발표의 6단계 중 남은 단계는 **웹 앱 구현**과 **테스트·발표**이다. 그 전에 테스트로 드러난 문제를 먼저 고치기로 했다.

| 단계 | 시기 | 작업 | 완료 기준 |
|---|---|---|---|
| ① DB 보완 | 12월 1주 | P2 포인트 상한, P3 트리거·권한 분리, P4 포인트 회수, P5 인덱스 교체, P8 예약 흐름 | 무결성 테스트 GAP 0건, 회수 시나리오 테스트 추가 |
| ② 데이터·검색 | 12월 1주 | P6 trigram 검색, P7 생성기 수정, 데이터 규모 확대(상품 1,000건 이상) | 검색 실행 계획 비교, 통계 결과 재검토 |
| ③ 웹 앱 구현 | 12월 2주 | Node.js(Express) API와 화면: 목록·상세·등록, 채팅, 거래 확정, 마이페이지, 통계 대시보드. API는 02의 함수·뷰만 호출 | 주요 화면 6개가 DB와 연동되어 동작 |
| ④ 테스트·발표 | 12월 3주 | 시나리오 기반 화면 테스트, 실행 화면 캡처, 최종 보고서·발표 | `run_all.sh` 전체 재실행 통과, 최종 보고서 |

지금까지 DB 계층의 핵심인 스키마, 업무 규칙, 트랜잭션, 테스트 자동화는 구현과 검증을 마쳤다. 남은 기간에는 테스트로 드러난 문제를 먼저 고치고, 그 위에 화면을 올려 1차 발표에서 그린 "버려질 물건을 다음 학생에게" 전달하는 서비스를 실제로 쓸 수 있는 형태로 마무리할 계획이다.

---

### 별첨 (GitHub `database-project/02_midterm/`)

| 별첨 | 파일 |
|---|---|
| A. 전체 ERD (고해상도) | `erd/erd.png`, `erd/erd.html` |
| B. DDL · 뷰 · 함수 | `sql/01_schema.sql`, `sql/02_views_functions.sql` |
| C. 샘플 데이터(DML)와 생성기 | `sql/03_seed.sql`, `tools/gen_seed.py`, `logs/03_row_counts.log` |
| D. 핵심·통계 쿼리와 실행 결과 | `sql/04_core_queries.sql`, `logs/04_core_queries.log` |
| E. 무결성 테스트 | `sql/05_integrity_tests.sql`, `logs/05_integrity_tests.log` |
| F. 트랜잭션 시나리오 | `sql/06_transaction_tests.sql`, `logs/06_transaction_tests.log` |
| G. 동시성 테스트 | `tests/07_concurrency.sh`, `logs/07_concurrency.log` |
| H. 인덱스 실행 계획 | `sql/08_index_explain.sql`, `logs/08_index_explain.log` |
| I. 전체 재실행 스크립트 | `run_all.sh` |
| J. 1차 기획안 · 발표자료 | `../01_proposal/proposal.md`, `../01_proposal/ReCampus_1차기획_발표_v3.pptx` |
