#!/usr/bin/env bash
# ReCampus · 07_concurrency.sh
# 두 개의 psql 세션을 동시에 띄워 리워드 교환의 동시성 문제를 재현하고, 잠금(FOR UPDATE)으로 막히는지 확인한다.
# 원본 DB를 건드리지 않도록 recampus를 복제한 recampus_conc에서 실행한다.
# 실행: bash tests/07_concurrency.sh > logs/07_concurrency.log 2>&1
set -u
DB=${DB:-recampus_final}_conc
dropdb --if-exists $DB; createdb -T ${DB%_conc} $DB
P="psql -X -q -d $DB -v ON_ERROR_STOP=0"
ts() { date +%H:%M:%S.%2N; }

$P <<'SQL'
SET search_path TO recampus, public;
-- 실험용 리워드: 재고 1개, 300P
INSERT INTO reward(reward_id, name, partner_name, required_point, stock) VALUES (100, '[실험] 한정판 굿즈', '총학생회', 300, 1);
-- 비교용: 잠금 없이 "조회 → 잠깐 대기 → 차감"하는 순진한 교환 함수
CREATE FUNCTION naive_exchange(p_member INT, p_reward INT) RETURNS INT LANGUAGE plpgsql AS $$
DECLARE v_need INT; v_stock INT; v_balance INT; v_ex INT;
BEGIN
  SELECT required_point, stock INTO v_need, v_stock FROM reward WHERE reward_id = p_reward;   -- 잠금 없음
  SELECT COALESCE(SUM(amount),0) INTO v_balance FROM point_history WHERE member_id = p_member;
  IF v_stock <= 0 THEN RAISE EXCEPTION '재고 없음'; END IF;
  IF v_balance < v_need THEN RAISE EXCEPTION '포인트 부족 (잔액 %)', v_balance; END IF;
  PERFORM pg_sleep(2);                                   -- 다른 세션이 끼어들 시간
  INSERT INTO reward_exchange(member_id, reward_id, used_point) VALUES (p_member, p_reward, v_need) RETURNING exchange_id INTO v_ex;
  INSERT INTO point_history(member_id, amount, reason, exchange_id) VALUES (p_member, -v_need, 'EXCHANGE', v_ex);
  UPDATE reward SET stock = v_stock - 1 WHERE reward_id = p_reward;   -- 읽어 둔 값으로 덮어씀
  RETURN v_ex;
END $$;
SQL

# 실험 대상 회원을 데이터에서 고른다: 잔액 300P 이상 2명(A, B), 잔액 150~299P 1명(C)
read A B <<<"$($P -At -c "SELECT string_agg(member_id::text,' ') FROM (SELECT member_id FROM recampus.v_member_point WHERE balance >= 300 ORDER BY member_id LIMIT 2) x")"
C=$($P -At -c "SELECT member_id FROM recampus.v_member_point WHERE balance BETWEEN 150 AND 299 ORDER BY member_id LIMIT 1")
echo "대상 회원: A=$A, B=$B (잔액 300P 이상), C=$C (잔액 150~299P)"
$P -c "SELECT member_id, balance FROM recampus.v_member_point WHERE member_id IN ($A,$B,$C) ORDER BY member_id"

state() {  # $1: 리워드 id, $2: 회원 id 목록
  $P -c "SET search_path TO recampus" \
     -c "SELECT reward_id, stock AS 남은재고, (SELECT COUNT(*) FROM reward_exchange e WHERE e.reward_id=r.reward_id) AS 교환건수 FROM reward r WHERE reward_id=$1" \
     -c "SELECT member_id, balance AS 잔액 FROM v_member_point WHERE member_id IN ($2) ORDER BY member_id"
}
session() {  # $1 이름, $2 SQL, $3 시작 지연(초)
  sleep $3; echo "[$(ts)] $1 시작"
  out=$($P -c "SET search_path TO recampus" -c "BEGIN" -c "$2" -c "SELECT pg_sleep(2)" -c "COMMIT" 2>&1 | grep -E 'ERROR|exchange|^ +[0-9]+$' | tr '\n' ' ')
  echo "[$(ts)] $1 종료 → ${out:-성공}"
}

echo "################ C1. 재고 1개 리워드를 두 회원이 동시에 교환 ################"
echo "--- (a) 잠금 없는 naive_exchange"
$P -c "UPDATE recampus.reward SET stock=1 WHERE reward_id=100"
session "세션A(회원$A)" "SELECT naive_exchange($A,100) AS exchange_id" 0 &
session "세션B(회원$B)" "SELECT naive_exchange($B,100) AS exchange_id" 0.5 &
wait; state 100 "$A,$B"

$P -c "DELETE FROM recampus.point_history WHERE exchange_id IN (SELECT exchange_id FROM recampus.reward_exchange WHERE reward_id=100)" \
   -c "DELETE FROM recampus.reward_exchange WHERE reward_id=100" -c "UPDATE recampus.reward SET stock=1 WHERE reward_id=100"
echo "--- (b) FOR UPDATE 잠금을 쓰는 exchange_reward (실제 구현)"
session "세션A(회원$A)" "SELECT exchange_reward($A,100) AS exchange_id" 0 &
session "세션B(회원$B)" "SELECT exchange_reward($B,100) AS exchange_id" 0.5 &
wait; state 100 "$A,$B"

echo
echo "################ C2. 잔액 150~299P인 회원 C가 150P 쿠폰을 두 기기에서 동시에 교환 ################"
echo "--- (a) 잠금 없는 naive_exchange"
EX0=$($P -At -c "SELECT COALESCE(max(exchange_id),0) FROM recampus.reward_exchange"); ST0=$($P -At -c "SELECT stock FROM recampus.reward WHERE reward_id=2")
session "세션A(회원$C)" "SELECT naive_exchange($C,2) AS exchange_id" 0 &
session "세션B(회원$C)" "SELECT naive_exchange($C,2) AS exchange_id" 0.5 &
wait; state 2 "$C"

# (a)에서 만들어진 교환 2건만 되돌림 (기존 교환 기록은 유지)
$P -c "DELETE FROM recampus.point_history WHERE exchange_id > $EX0" \
   -c "DELETE FROM recampus.reward_exchange WHERE exchange_id > $EX0" -c "UPDATE recampus.reward SET stock=$ST0 WHERE reward_id=2"
echo "--- (b) exchange_reward (회원 행 FOR UPDATE)"
session "세션A(회원$C)" "SELECT exchange_reward($C,2) AS exchange_id" 0 &
session "세션B(회원$C)" "SELECT exchange_reward($C,2) AS exchange_id" 0.5 &
wait; state 2 "$C"


echo
echo "################ C3. [3차] 같은 상품을 두 구매자가 동시에 거래 확정 ################"
ITEM=$($P -At -c "SELECT item_id FROM recampus.item WHERE status='ON_SALE' AND trade_type='SALE' AND seller_id NOT IN ($A,$B) ORDER BY item_id LIMIT 1")
PRICE=$($P -At -c "SELECT price FROM recampus.item WHERE item_id=$ITEM")
echo "대상 상품: $ITEM ($PRICE원)"
session "세션A(회원$A)" "SELECT confirm_trade($ITEM,$A,1,$PRICE) AS trade_id" 0 &
session "세션B(회원$B)" "SELECT confirm_trade($ITEM,$B,1,$PRICE) AS trade_id" 0.5 &
wait
$P -c "SELECT item_id, status FROM recampus.item WHERE item_id=$ITEM" -c "SELECT trade_id, buyer_id, status FROM recampus.trade WHERE item_id=$ITEM"

dropdb $DB
