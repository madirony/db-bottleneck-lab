#!/bin/bash
# 시나리오 9: 실무 P3(레거시 코어 API) 재현
#
# 앞선 시나리오들은 세 원인을 하나씩 분리해 쟀다. 실무에서는 셋이 동시에 걸려 있었고,
# 그래서 분리 측정치(30.8ms / 304ms / 424ms)는 당시 관측치와 직접 대응되지 않는다.
# 여기서는 셋을 동시에 건 상태에서 출발해 하나씩 제거하며 누적 측정한다.
# 각 원인이 얼마씩 기여했는지, 셋이 겹칠 때 어디까지 가는지를 본다.
set -u
cd "$(dirname "$0")/.."
M()  { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }
MN() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }

DROP_ALL() {
  for i in idx_status idx_legacy idx_refno idx_tuned idx_regdt idx_range_first idx_eq_first; do
    M "DROP INDEX $i ON tb_record;" >/dev/null 2>&1
  done
}

# 상관 서브쿼리 버전 (개선 전): SELECT 절에서 매 행마다 tb_detail 을 다시 센다
Q_SUB="SELECT r.record_id, r.reg_dt, r.content, u.user_name,
       (SELECT COUNT(*) FROM tb_detail d WHERE d.record_id = r.record_id) AS detail_cnt
FROM tb_record r
JOIN tb_user u ON u.user_id = r.user_id
WHERE r.ref_no = %s AND r.status_cd = 'S03'
  AND r.reg_dt BETWEEN '2024-06-01' AND '2025-06-01'
ORDER BY r.reg_dt DESC LIMIT 50"

# JOIN 버전 (개선 후): 집계를 조인으로 옮긴다
Q_JOIN="SELECT r.record_id, r.reg_dt, r.content, u.user_name, COUNT(d.detail_id) AS detail_cnt
FROM tb_record r
JOIN tb_user u ON u.user_id = r.user_id
LEFT JOIN tb_detail d ON d.record_id = r.record_id
WHERE r.ref_no = %s AND r.status_cd = 'S03'
  AND r.reg_dt BETWEEN '2024-06-01' AND '2025-06-01'
GROUP BY r.record_id, r.reg_dt, r.content, u.user_name
ORDER BY r.reg_dt DESC LIMIT 50"

# 캐시가 더워진 뒤 3회를 재고 중앙값을 취한다. 1회만 재면 첫 실행의 디스크 읽기가 섞인다
measure() {
  local SQL="$1"
  MN "$SQL;" >/dev/null 2>&1
  local T=()
  for i in 1 2 3; do
    local MS
    MS=$(MN "SET profiling=1; $SQL; SELECT ROUND(SUM(DURATION)*1000,2) FROM information_schema.PROFILING WHERE QUERY_ID=1;" | tail -1)
    T+=("$MS")
  done
  printf '%s\n' "${T[@]}" | sort -n | sed -n '2p'
}

sub_loops() {   # 상관 서브쿼리가 실제로 몇 번 실행됐는지
  MN "EXPLAIN ANALYZE $1;" | tr '\\' '\n' | grep -o 'idx_detail_record.*loops=[0-9]*' \
    | grep -o 'loops=[0-9]*$' | tail -1 | cut -d= -f2
}

plan_line() {
  MN "EXPLAIN $1;" | head -1 | awk -F'\t' '{printf "type=%s key=%s rows=%s filtered=%s%%", $5, $7, $10, $11}'
}

report() {   # $1 라벨  $2 SQL  $3 설명
  echo
  echo "######## $1 ########"
  echo "  $3"
  echo "  실행 계획   $(plan_line "$2")"
  local MS; MS=$(measure "$2")
  local LP; LP=$(sub_loops "$2")
  echo "  실측        ${MS} ms"
  [ -n "$LP" ] && echo "  tb_detail 접근 횟수  ${LP}회"
  echo "$1|$MS" >> /tmp/p3_repro_results
}

rm -f /tmp/p3_repro_results
echo "===== 실무 P3 재현: 세 원인을 동시에 건 뒤 하나씩 제거 ====="
M "SELECT COUNT(*) AS tb_record, (SELECT COUNT(*) FROM tb_detail) AS tb_detail FROM tb_record;"
M "SELECT COUNT(*) AS matched FROM tb_record WHERE user_id=500 AND status_cd='S03' AND reg_dt BETWEEN '2024-06-01' AND '2025-06-01';"

# ── A: 세 원인 동시 ────────────────────────────────────────────
DROP_ALL
M "CREATE INDEX idx_legacy ON tb_record(reg_dt);" >/dev/null
M "CREATE INDEX idx_refno  ON tb_record(ref_no);" >/dev/null
M "ANALYZE TABLE tb_record;" >/dev/null
report "A. 세 원인 동시" "$(printf "$Q_SUB" 500)" \
  "단일 컬럼 인덱스 2종(reg_dt, ref_no) + 숫자 파라미터로 ref_no 인덱스 무효화 + 상관 서브쿼리"

# ── B: 형변환만 제거 ───────────────────────────────────────────
report "B. 형변환 제거" "$(printf "$Q_SUB" "'500'")" \
  "파라미터 타입을 컬럼과 일치시켜 ref_no 인덱스를 되살림. 인덱스 구성과 서브쿼리는 그대로"

# ── C: + 복합 인덱스 재설계 ────────────────────────────────────
DROP_ALL
M "CREATE INDEX idx_tuned ON tb_record(ref_no, status_cd, reg_dt);" >/dev/null
M "ANALYZE TABLE tb_record;" >/dev/null
report "C. + 인덱스 재설계" "$(printf "$Q_SUB" "'500'")" \
  "동등 조건을 선두에 범위 조건을 뒤에 둔 복합 인덱스. 서브쿼리는 그대로"

# ── D: + 서브쿼리를 조인으로 ───────────────────────────────────
report "D. + 서브쿼리를 조인으로" "$(printf "$Q_JOIN" "'500'")" \
  "세 원인을 모두 제거한 상태"

echo
echo "===== 정리 ====="
awk -F'|' 'NR==1{base=$2} {printf "  %-26s %10s ms   기준 대비 %6.1f배\n", $1, $2, base/$2}' /tmp/p3_repro_results

cat <<'NOTE'

===== 읽는 법 =====
  A → B → C 는 각 원인을 제거했을 때의 누적 효과다. 인덱스 재설계가 지배적이다.

  D 는 서브쿼리를 조인으로 바꾼 상태이고, C 보다 느리다.
  C 에서는 복합 인덱스의 컬럼 순서가 ORDER BY reg_dt DESC 와 맞아 역방향 인덱스 스캔으로
  LIMIT 50 에서 조기 종료된다. 그래서 서브쿼리가 50번만 돈다.
  조인으로 바꾸면 GROUP BY 때문에 매칭 1,478행을 모두 모은 뒤에야 정렬과 LIMIT 이 적용되어
  tb_detail 접근이 50회에서 1,478회로 늘고 임시 테이블과 filesort 가 추가된다.

  즉 상관 서브쿼리의 비용은 구문이 아니라 몇 번 도는가에 달려 있다.
  목록 전체를 집계해 조기 종료가 성립하지 않는 조회에서는 반대가 된다.
  시나리오 4에서 같은 전환을 약 5만 행 집계 조회에 적용했을 때는 424ms 에서 74.9ms 로 줄었다.

===== D 상태의 실행 계획 전문 =====
NOTE
M "EXPLAIN $(printf "$Q_JOIN" "'500'");" | sed 's/\t/ | /g'
