#!/bin/bash
# 시나리오 5: 보조 인덱스 유무에 따른 DML 락 범위
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }
MT() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }

run_case() {
  local LABEL="$1"; local SETUP="$2"
  echo
  echo "######## $LABEL ########"
  MT "$SETUP" >/dev/null 2>&1
  MT "ANALYZE TABLE tb_record;" >/dev/null

  echo "--- 대상 UPDATE 의 실행 계획 ---"
  MT "EXPLAIN UPDATE tb_record SET content = CONCAT(content,'!') WHERE status_cd = 'S01' AND user_id = 500;" | sed 's/\t/ | /g'

  # 세션 A: 트랜잭션 열고 UPDATE 후 대기
  docker exec -d lab-mysql mysql -uroot -plabpass labdb -e "
    START TRANSACTION;
    UPDATE tb_record SET content = CONCAT(content,'!') WHERE status_cd = 'S01' AND user_id = 500;
    SELECT SLEEP(25);
    ROLLBACK;"
  sleep 6

  echo "--- 보유 중인 레코드 락 수 ---"
  MT "SELECT OBJECT_NAME, LOCK_TYPE, LOCK_MODE, COUNT(*) AS cnt
      FROM performance_schema.data_locks
      WHERE OBJECT_NAME='tb_record'
      GROUP BY OBJECT_NAME, LOCK_TYPE, LOCK_MODE ORDER BY cnt DESC;" | sed 's/\t/ | /g'

  echo "--- 무관한 행(user_id=900, S05) 갱신 시도, 대기 한도 3초 ---"
  START=$(date +%s%N)
  RES=$(docker exec lab-mysql mysql -uroot -plabpass labdb -e "
    SET SESSION innodb_lock_wait_timeout=3;
    UPDATE tb_record SET content = CONCAT(content,'?') WHERE user_id = 900 AND status_cd='S05' LIMIT 1;" 2>&1 | grep -v insecure)
  END=$(date +%s%N)
  MS=$(( (END-START)/1000000 ))
  if echo "$RES" | grep -qi "lock wait timeout"; then
    echo "  결과: 차단됨 (lock wait timeout, ${MS}ms 대기)"
  else
    echo "  결과: 정상 갱신 (${MS}ms)"
  fi
  sleep 22
}

MT "DROP INDEX idx_eq_first ON tb_record;" >/dev/null 2>&1
MT "DROP INDEX idx_status ON tb_record;"   >/dev/null 2>&1

run_case "[A] 보조 인덱스 없음 (PK만)" "SELECT 1;"
run_case "[B] 보조 인덱스 있음 (user_id, status_cd)" "CREATE INDEX idx_status ON tb_record(user_id, status_cd);"
