#!/bin/bash
# 시나리오 11: 포화 곡선
#
# "동시 사용자 40명에서 2초" 라는 서술은 40 이라는 숫자에 의미가 있는 것처럼 읽힌다.
# 실제로 의미가 있는 것은 이 쿼리가 초당 몇 건에서 포화되는가이다.
# 동시 요청 수를 1,2,4,8,16,32,64 로 올리며 각 단계에서 처리량과 응답 시간을 잰다.
# 처리량이 평평해지기 시작하는 지점이 포화점이고, 그 이후 응답 시간 증가는 전부 대기다.
set -u
cd "$(dirname "$0")/.."
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }

for svc in lab-mysql lab-mysqld-exporter lab-prometheus lab-grafana; do
  [ "$(docker inspect -f '{{.State.Running}}' $svc 2>/dev/null)" = "true" ] || { echo "$svc 미기동"; exit 1; }
done

start_app() {
  OLD=$(lsof -tnP -iTCP:8088 -sTCP:LISTEN 2>/dev/null || true)
  [ -n "$OLD" ] && { kill $OLD; sleep 2; }
  lsof -tnP -iTCP:8088 -sTCP:LISTEN >/dev/null 2>&1 && { echo "8088 점유 중"; exit 1; }
  node app/server.js > results/app_sat.log 2>&1 &
  APP=$!; sleep 2
  kill -0 $APP 2>/dev/null || { echo "기동 실패"; cat results/app_sat.log; exit 1; }
}

run_phase() {   # $1 라벨  $2 mode  $3 출력파일
  echo
  echo "== $1 =="
  echo "   인덱스: $(docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "SELECT GROUP_CONCAT(DISTINCT INDEX_NAME) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='labdb' AND TABLE_NAME='tb_record';" 2>/dev/null)"
  echo "   시작 $(date +%T)"
  K6_PROMETHEUS_RW_SERVER_URL=http://localhost:9090/api/v1/write \
  K6_PROMETHEUS_RW_TREND_STATS='p(50),p(95),p(99),max' \
  MODE=$2 k6 run --out experimental-prometheus-rw --quiet k6/p3_saturation.js > "$3" 2>&1
  echo "   종료 $(date +%T)"
  grep -E 'api_ms|http_reqs' "$3" | sed 's/^/     /'
}

echo "== 개선 전 인덱스 구성 =="
for i in idx_status idx_tuned idx_regdt idx_range_first idx_eq_first; do M "DROP INDEX $i ON tb_record;" >/dev/null 2>&1; done
M "CREATE INDEX idx_legacy ON tb_record(reg_dt);" >/dev/null 2>&1
M "CREATE INDEX idx_refno  ON tb_record(ref_no);" >/dev/null 2>&1
M "ANALYZE TABLE tb_record;" >/dev/null
start_app
echo "$(date +%s)" > /tmp/sat_t0
run_phase "A. 개선 전 (세 원인 동시)" legacy results/13_sat_legacy.txt
echo "$(date +%s)" > /tmp/sat_t1

echo
echo "== 인덱스 재설계 적용 =="
M "DROP INDEX idx_legacy ON tb_record;" >/dev/null 2>&1
M "DROP INDEX idx_refno  ON tb_record;" >/dev/null 2>&1
M "CREATE INDEX idx_tuned ON tb_record(ref_no, status_cd, reg_dt);" >/dev/null
M "ANALYZE TABLE tb_record;" >/dev/null
sleep 10
echo "$(date +%s)" > /tmp/sat_t2
run_phase "B. 개선 후 (형변환 + 인덱스 재설계)" tuned results/13_sat_tuned.txt
echo "$(date +%s)" > /tmp/sat_t3

kill $APP 2>/dev/null || true
echo
echo "구간: A $(date -r $(cat /tmp/sat_t0) +%T)~$(date -r $(cat /tmp/sat_t1) +%T)  /  B $(date -r $(cat /tmp/sat_t2) +%T)~$(date -r $(cat /tmp/sat_t3) +%T)"
