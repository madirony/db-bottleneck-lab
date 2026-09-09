#!/bin/bash
# 시나리오 8: 부하를 건 상태에서 인덱스를 적용하고, 그 전후를 Grafana 타임라인으로 관측
#
# 앞선 시나리오들은 조건별 단일 실행 시간을 쟀다. 이 시나리오는 시간축을 남긴다.
# 같은 요청이 무인덱스 구간에서 어떻게 무너지고 인덱스 적용 후 어떻게 회복되는지를
# 애플리케이션 지표(k6)와 DB 지표(mysqld_exporter)로 나란히 본다.
set -e
cd "$(dirname "$0")/.."

M() { docker exec lab-mysql mysql -uroot -plabpass labdb -N -e "$1" 2>&1 | grep -v insecure; }

echo "== 모니터링 스택 확인 =="
for svc in lab-mysql lab-mysqld-exporter lab-prometheus lab-grafana; do
  if [ "$(docker inspect -f '{{.State.Running}}' $svc 2>/dev/null)" != "true" ]; then
    echo "  $svc 가 떠 있지 않다. docker compose up -d 먼저 실행할 것"; exit 1
  fi
  echo "  $svc  ok"
done

echo
echo "== 초기 상태로 되돌린다 (보조 인덱스 제거) =="
M "ALTER TABLE tb_growth DROP INDEX idx_growth;" 2>/dev/null || echo "  이미 없음"
M "SELECT CONCAT('  행 수 ', FORMAT(COUNT(*),0)) FROM tb_growth;"
echo "  인덱스: $(M "SELECT IFNULL(GROUP_CONCAT(DISTINCT INDEX_NAME),'PRIMARY 뿐') FROM information_schema.STATISTICS WHERE TABLE_SCHEMA='labdb' AND TABLE_NAME='tb_growth';")"

echo
echo "== 애플리케이션 기동 =="
# 포트를 잡고 있는 프로세스를 먼저 확실히 정리한다.
# 이전 실행에서 남은 서버가 다른 테이블을 보고 응답하면 측정이 조용히 무효가 된다.
OLD=$(lsof -tnP -iTCP:8088 -sTCP:LISTEN 2>/dev/null || true)
if [ -n "$OLD" ]; then echo "  8088 을 잡고 있던 프로세스 종료: $OLD"; kill $OLD; sleep 2; fi
if lsof -tnP -iTCP:8088 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "  8088 이 여전히 점유되어 있다. 중단한다."; exit 1
fi

TABLE=tb_growth node app/server.js > results/app_monitored.log 2>&1 &
APP_PID=$!
sleep 2
if ! kill -0 $APP_PID 2>/dev/null; then
  echo "  애플리케이션 기동 실패:"; cat results/app_monitored.log; exit 1
fi

# 기동 직후 한 번 호출해 실제로 tb_growth 를 보고 있는지 확인한다
PROBE=$(curl -s -X POST "http://localhost:8088/update?user=500")
echo "  pid $APP_PID  ·  대상 테이블 tb_growth  ·  응답 $PROBE"

echo
echo "== 부하 시작 (4분 20초) =="
echo "   Grafana  http://localhost:3001/d/db-bottleneck"
echo
K6_PROMETHEUS_RW_SERVER_URL=http://localhost:9090/api/v1/write \
K6_PROMETHEUS_RW_TREND_STATS='p(50),p(95),p(99),max' \
k6 run --out experimental-prometheus-rw --quiet \
  k6/monitored_run.js > results/10_k6_monitored.txt 2>&1 &
K6_PID=$!

# 부하가 0으로 내려간 창에서 인덱스를 적용한다
sleep 128
echo "[$(date +%T)] 인덱스 적용 시작  ALTER TABLE tb_growth ADD INDEX idx_growth (user_id, status_cd)"
DDL_START=$(date +%s)
M "SET SESSION lock_wait_timeout=60; ALTER TABLE tb_growth ADD INDEX idx_growth (user_id, status_cd), ALGORITHM=INPLACE, LOCK=NONE;"
DDL_END=$(date +%s)
echo "[$(date +%T)] 인덱스 적용 완료  $((DDL_END-DDL_START))초"
M "ANALYZE TABLE tb_growth;" > /dev/null

wait $K6_PID
kill $APP_PID 2>/dev/null || true

echo
echo "== k6 요약 =="
tail -30 results/10_k6_monitored.txt
echo
echo "== 결과 =="
echo "  Grafana 대시보드에서 최근 10분 구간을 보면 된다"
echo "  http://localhost:3001/d/db-bottleneck"
