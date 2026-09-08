#!/bin/bash
# usage: ./measure.sh "<SQL>" [반복횟수]
SQL="$1"
N=${2:-5}
docker exec lab-mysql mysql -uroot -plabpass labdb -e "
EXPLAIN FORMAT=TRADITIONAL $SQL;
" 2>&1 | grep -v insecure
echo "--- 실행 시간 (${N}회) ---"
docker exec lab-mysql mysql -uroot -plabpass labdb -e "
SET SESSION profiling = 0;
SELECT BENCHMARK(1,1);
" > /dev/null 2>&1
for i in $(seq 1 $N); do
  docker exec lab-mysql mysql -uroot -plabpass labdb -e "
    SET profiling=1;
    $SQL;
    SELECT ROUND(SUM(DURATION)*1000, 2) AS ms FROM information_schema.PROFILING WHERE QUERY_ID=1;
  " 2>&1 | grep -v insecure | grep -A1 "^ms$" | tail -1
done
