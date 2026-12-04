#!/usr/bin/env bash
# 인덱스 쓰기 비용 반복 측정: 상품 1만 건 INSERT를 인덱스 전체/최소 상태에서 각 5회 (매번 ROLLBACK)
set -u
DB=${DB:-recampus_final}_w; dropdb --if-exists $DB; createdb -T ${DB%_w} $DB
INS="INSERT INTO recampus.item(seller_id, category_id, title, price, trade_type, condition) SELECT 2 + (g % 149), 6 + (g % 12), '쓰기비용 ' || g, 5000, 'SALE', 'GOOD' FROM generate_series(1, 10000) g;"
DROP="DROP INDEX recampus.idx_item_title_trgm, recampus.idx_item_cat_status_created, recampus.idx_item_created_at, recampus.idx_item_seller;"
for mode in 전체 최소; do
  for i in 1 2 3 4 5; do
    pre=""; [ $mode = 최소 ] && pre="$DROP"
    t=$(psql -X -q -d $DB -c '\timing on' -c "BEGIN; $pre" -c "$INS" -c "ROLLBACK" 2>&1 | grep "^Time" | sed -n 2p | awk '{print $2}')
    echo "$mode $i $t"
  done
done
dropdb $DB
