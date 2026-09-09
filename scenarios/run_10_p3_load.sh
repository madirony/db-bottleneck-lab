#!/bin/bash
# 시나리오 10: 실무 P3 를 동시 부하 조건에서 재현
#
# 시나리오 9는 단일 실행으로 268ms 를 얻었다. 실무 관측치는 1.72초였다.
# 차이가 나는 이유로 동시 부하를 놓고 확인한다. 피크 시간대에 타임아웃이 보고됐다는 것은
# 단일 실행이 아니라 요청이 겹친 상태였다는 뜻이다.
set -u
cd "$(dirname "$0")/.."
M() { docker exec lab-mysql mysql -uroot -plabpass labdb -e "$1" 2>&1 | grep -v insecure; }

for svc in lab-mysql lab-mysqld-exporter lab-prometheus lab-grafana; do
  [ "$(docker inspect -f '{{.State.Running}}' $svc 2>/dev/null)" = "true" ] || { echo "$svc 미기동"; exit 1; }
done

echo "== 개선 전 인덱스 구성으로 되돌린다 =="
for i in idx_status idx_tuned idx_regdt idx_range_first idx_eq_first; do M "DROP INDEX $i ON tb_record;" >/dev/null 2>&1; done
M "CREATE INDEX idx_legacy ON tb_record(reg_dt);" >/dev/null 2>&1
M "CREATE INDEX idx_refno  ON tb_record(ref_no);" >/dev/null 2>&1
M "ANALYZE TABLE tb_record;" >/dev/null
M "SELECT INDEX_NAME FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='labdb' AND TABLE_NAME='tb_record' GROUP BY INDEX_NAME;"

echo
echo "== 애플리케이션 기동 =="
OLD=$(lsof -tnP -iTCP:8088 -sTCP:LISTEN 2>/dev/null || true)
[ -n "$OLD" ] && { echo "  기존 프로세스 종료: $OLD"; kill $OLD; sleep 2; }
lsof -tnP -iTCP:8088 -sTCP:LISTEN >/dev/null 2>&1 && { echo "  8088 점유 중. 중단"; exit 1; }
node app/server.js > results/app_p3.log 2>&1 &
APP=$!; sleep 2
kill -0 $APP 2>/dev/null || { echo "  기동 실패"; cat results/app_p3.log; exit 1; }
echo "  pid $APP  ·  단건 응답 $(curl -s "http://localhost:8088/api/records?mode=legacy")"

SWITCH=$(( $(date +%s) + 165 ))   # 부하가 0으로 내려간 창 이후부터 tuned 로 전환
echo
echo "== 부하 시작 (4분 25초) =="
K6_PROMETHEUS_RW_SERVER_URL=http://localhost:9090/api/v1/write \
K6_PROMETHEUS_RW_TREND_STATS='p(50),p(95),p(99),max' \
PHASE_SWITCH_AT=$SWITCH \
k6 run --out experimental-prometheus-rw --quiet k6/p3_api.js > results/12_k6_p3.txt 2>&1 &
K6=$!

sleep 130
echo "[$(date +%T)] 인덱스 재설계 적용"
M "DROP INDEX idx_legacy ON tb_record;" >/dev/null 2>&1
M "DROP INDEX idx_refno  ON tb_record;" >/dev/null 2>&1
M "CREATE INDEX idx_tuned ON tb_record(ref_no, status_cd, reg_dt);" >/dev/null
M "ANALYZE TABLE tb_record;" >/dev/null
echo "[$(date +%T)] 적용 완료"

wait $K6
kill $APP 2>/dev/null || true
echo
tail -18 results/12_k6_p3.txt
