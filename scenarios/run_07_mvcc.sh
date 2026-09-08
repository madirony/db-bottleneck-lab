#!/bin/bash
# 실험 7: 일반 SELECT가 쓰기를 막는가 (MVCC 확인)
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }
MN() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }

run_case() {
  echo
  echo "######## $1 ########"
  docker exec -d lab-mysql mysql -uroot -plabpass labdb -e "START TRANSACTION; $2 SELECT SLEEP(15); COMMIT;"
  sleep 3
  echo "  세션 A 보유 레코드 락: $(MN "SELECT COUNT(*) FROM performance_schema.data_locks WHERE OBJECT_NAME='tb_growth' AND LOCK_TYPE='RECORD';")"
  S=$(date +%s%N)
  R=$(M "SET SESSION innodb_lock_wait_timeout=3; UPDATE tb_growth SET upd_cnt=upd_cnt+1 WHERE id=12345;")
  E=$(date +%s%N)
  echo "  세션 B UPDATE: $(echo "$R" | grep -qi 'timeout' && echo '차단됨' || echo '정상 처리') ($(( (E-S)/1000000 ))ms)"
  sleep 13
}

run_case "[A] 일반 SELECT" "SELECT COUNT(*) FROM tb_growth WHERE content LIKE '%c%';"
run_case "[B] SELECT ... FOR UPDATE" "SELECT * FROM tb_growth WHERE id BETWEEN 12000 AND 13000 FOR UPDATE;"
