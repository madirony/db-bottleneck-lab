#!/bin/bash
# 데이터 누적에 따른 락 보유 시간과 락 범위 변화
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }
MN() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }

M "DROP TABLE IF EXISTS tb_growth;
CREATE TABLE tb_growth (
  id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  user_id BIGINT NOT NULL,
  status_cd VARCHAR(10) NOT NULL,
  reg_dt DATETIME NOT NULL,
  content VARCHAR(200) NOT NULL
) ENGINE=InnoDB;" >/dev/null

add_rows() {
  local B=$1
  for i in $(seq 1 $B); do
    M "INSERT INTO tb_growth (user_id, status_cd, reg_dt, content)
       SELECT (CRC32(CONCAT('u',n,'-',RAND()))%1000)+1,
              ELT(CASE WHEN CRC32(CONCAT('s',n,'-',RAND()))%100 < 5 THEN 1
                       WHEN CRC32(CONCAT('s',n,'-',RAND()))%100 < 15 THEN 2
                       WHEN CRC32(CONCAT('s',n,'-',RAND()))%100 < 75 THEN 3
                       WHEN CRC32(CONCAT('s',n,'-',RAND()))%100 < 95 THEN 4
                       ELSE 5 END,'S01','S02','S03','S04','S05'),
              DATE_ADD('2024-01-01', INTERVAL (CRC32(CONCAT('d',n,'-',RAND()))%730) DAY),
              CONCAT('c-', n)
       FROM tb_num;" >/dev/null
  done
}

printf "%-12s %-14s %-16s %-14s\n" "행수" "UPDATE(ms)" "보유 레코드락" "대상 행수"
printf "%s\n" "--------------------------------------------------------------"

CUR=0
for TARGET in 100000 500000 1000000 3000000 5000000; do
  NEED=$(( (TARGET - CUR) / 100000 ))
  [ $NEED -gt 0 ] && add_rows $NEED
  CUR=$TARGET
  M "ANALYZE TABLE tb_growth;" >/dev/null

  MATCH=$(MN "SELECT COUNT(*) FROM tb_growth WHERE status_cd='S01' AND user_id=500;")

  # 락 보유 시간 측정: UPDATE 자체 소요
  MS=$(MN "SET profiling=1;
           START TRANSACTION;
           UPDATE tb_growth SET content=CONCAT(content,'!') WHERE status_cd='S01' AND user_id=500;
           ROLLBACK;
           SELECT ROUND(SUM(DURATION)*1000,1) FROM information_schema.PROFILING WHERE QUERY_ID=2;" | tail -1)

  # 락 개수 측정: 트랜잭션 열어둔 채 관측
  docker exec -d lab-mysql mysql -uroot -plabpass labdb -e "
    START TRANSACTION;
    UPDATE tb_growth SET content=CONCAT(content,'!') WHERE status_cd='S01' AND user_id=500;
    SELECT SLEEP(12); ROLLBACK;"
  sleep 5
  LOCKS=$(MN "SELECT COUNT(*) FROM performance_schema.data_locks WHERE OBJECT_NAME='tb_growth' AND LOCK_TYPE='RECORD';")
  sleep 9

  printf "%-12s %-14s %-16s %-14s\n" "$(printf "%'d" $TARGET)" "$MS" "$(printf "%'d" ${LOCKS:-0})" "$MATCH"
done
