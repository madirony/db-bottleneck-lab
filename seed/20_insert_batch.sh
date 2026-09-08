#!/bin/bash
# usage: ./20_insert_batch.sh <배치수>  (1배치 = 10만 건)
# 각 컬럼을 서로 다른 해시로 흩어 상호 독립적인 분포를 만든다.
BATCHES=${1:-1}
for i in $(seq 1 $BATCHES); do
docker exec lab-mysql mysql -uroot -plabpass labdb -e "
INSERT INTO tb_record (user_id, status_cd, reg_dt, content)
SELECT
  (CRC32(CONCAT('u', n, '-', $i)) % 1000) + 1,
  ELT(
    CASE
      WHEN CRC32(CONCAT('s', n, '-', $i)) % 100 < 5  THEN 1
      WHEN CRC32(CONCAT('s', n, '-', $i)) % 100 < 15 THEN 2
      WHEN CRC32(CONCAT('s', n, '-', $i)) % 100 < 75 THEN 3
      WHEN CRC32(CONCAT('s', n, '-', $i)) % 100 < 95 THEN 4
      ELSE 5
    END, 'S01','S02','S03','S04','S05'),
  DATE_ADD('2024-01-01', INTERVAL (CRC32(CONCAT('d', n, '-', $i)) % 730) DAY)
    + INTERVAL (CRC32(CONCAT('t', n, '-', $i)) % 86400) SECOND,
  CONCAT('content-', $i, '-', n)
FROM tb_num;
" 2>&1 | grep -v insecure
done
