#!/bin/bash
# 시나리오 1&2: 인덱스 구성에 따른 실행 계획과 실측 시간
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }
MN() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }

Q="SELECT record_id, reg_dt, content FROM tb_record WHERE user_id = 500 AND status_cd = 'S03' AND reg_dt BETWEEN '2024-06-01' AND '2025-06-01' ORDER BY reg_dt DESC LIMIT 50"

report() {
  echo "--- EXPLAIN ---"
  M "EXPLAIN $Q;" | sed 's/\t/ | /g'
  echo "--- 실측 (3회 실행, 캐시 워밍 후 마지막 값) ---"
  for i in 1 2 3; do
    R=$(MN "EXPLAIN ANALYZE $Q;" | grep -o 'actual time=[0-9.]*\.\.[0-9.]*' | head -1)
    T=$(MN "EXPLAIN ANALYZE $Q;" | head -1 | grep -oE '\(actual time=[0-9.]+\.\.[0-9.]+ rows=[0-9]+' | head -1)
  done
  MN "EXPLAIN ANALYZE $Q;" | head -2 | sed 's/^/    /'
}

echo "######## 총 건수 / 매칭 건수 ########"
M "SELECT COUNT(*) AS total FROM tb_record;"
M "SELECT COUNT(*) AS matched FROM tb_record WHERE user_id=500 AND status_cd='S03' AND reg_dt BETWEEN '2024-06-01' AND '2025-06-01';"

for IDX in NONE REGDT RANGE_FIRST EQ_FIRST; do
  M "DROP INDEX idx_regdt ON tb_record;"        >/dev/null 2>&1
  M "DROP INDEX idx_range_first ON tb_record;"  >/dev/null 2>&1
  M "DROP INDEX idx_eq_first ON tb_record;"     >/dev/null 2>&1
  case $IDX in
    NONE)        LABEL="[A] PK 외 인덱스 없음" ;;
    REGDT)       LABEL="[B] 범위 컬럼 단일 인덱스 (reg_dt)";        M "CREATE INDEX idx_regdt ON tb_record(reg_dt);" >/dev/null ;;
    RANGE_FIRST) LABEL="[C] 복합, 범위 선두 (reg_dt, user_id, status_cd)"; M "CREATE INDEX idx_range_first ON tb_record(reg_dt, user_id, status_cd);" >/dev/null ;;
    EQ_FIRST)    LABEL="[D] 복합, 동등 선두 (user_id, status_cd, reg_dt)"; M "CREATE INDEX idx_eq_first ON tb_record(user_id, status_cd, reg_dt);" >/dev/null ;;
  esac
  M "ANALYZE TABLE tb_record;" >/dev/null
  echo
  echo "######## $LABEL ########"
  report
done
