# db-bottleneck-lab

실무에서 내린 성능 판단이 실제로 그 메커니즘이었는지를 통제된 환경에서 재현하고 계측한 기록.

운영 환경에서 겪은 문제를 그대로 재현할 수는 없으므로, **절대 수치가 아니라 조건 간 상대 비교**를 목적으로 한다. 각 실험은 하나의 원인만 바꾸고 나머지는 고정한다.

전체 결과와 해석은 [docs/RESULTS.md](docs/RESULTS.md).

---

## 환경

| 항목 | 값 |
|---|---|
| DBMS | MySQL 8.0 (Docker) |
| 버퍼 풀 | 256MB |
| 격리 수준 | REPEATABLE READ |
| 대상 데이터 | `tb_record` 500만 행, `tb_detail` 500만 행, `tb_ref` 300만 행 |
| 측정 | `EXPLAIN` / `EXPLAIN ANALYZE`, `performance_schema.data_locks`, k6 |

데이터는 컬럼별로 서로 다른 해시를 적용해 상호 독립 분포로 생성한다.
초기 설계에서 컬럼 간 종속이 생겨 실험이 무의미해졌던 기록은 RESULTS.md에 남겼다.

---

## 실험 목록

| | 확인한 것 | 결과 |
|---|---|---|
| 1 | 복합 인덱스 컬럼 순서 | 컬럼 구성이 같고 순서만 달라도 30.8ms → 0.33ms |
| 2 | 파라미터 타입 불일치 | `possible_keys`에 남되 `key=NULL`. 304ms → 0.017ms |
| 3 | 상관 서브쿼리 대 JOIN | `loops=49762`로 반복 실행 확인. 424ms → 74.9ms |
| 4 | 보조 인덱스 유무의 락 범위 | 대상 278행 UPDATE가 레코드 락 5,019,822개 보유 |
| 5 | 데이터 누적별 락 보유 시간 | 10만 → 500만 행에서 18.8ms → 888.6ms (선형) |
| 6 | 동시 부하에서의 임계 | 같은 부하에서 데이터량만 50배 차이인데 실패율 0% → 44% |
| 7 | 일반 SELECT가 쓰기를 막는가 | 500만 행 스캔 중에도 레코드 락 0개 |

5번과 6번을 같이 보면, **누적은 선형인데 장애는 선형이 아니다.**
임계를 넘기 전까지는 조금 느린 상태로만 보이므로 사전에 드러나지 않는다.

---

## 실행

```bash
docker compose up -d
docker exec -i lab-mysql mysql -uroot -plabpass labdb < schema/01_schema.sql
docker exec -i lab-mysql mysql -uroot -plabpass labdb < seed/10_seed_base.sql
./seed/20_insert_batch.sh 50          # 500만 행

./scenarios/run_01.sh                 # 인덱스 구성 4종 비교
./scenarios/run_03_04.sh              # 형변환, 서브쿼리 대 조인
./scenarios/run_05_lock.sh            # 락 범위
./scenarios/run_06_growth.sh          # 데이터 누적별 락 보유 시간
./scenarios/run_07_mvcc.sh            # 일반 SELECT의 락 범위

cd app && npm install && node server.js &
k6 run k6/lock_contention.js          # 동시 부하
```

각 실행의 원본 출력은 `results/`에 있다.

---

## 구성

```
docker-compose.yml   MySQL 8, 슬로우 쿼리 로그 0.1초, 버퍼 풀 256M
schema/              테이블 DDL
seed/                건수별 데이터 생성
scenarios/           실험 스크립트
app/                 Node + mysql2 HTTP 계층 (k6 부하 대상)
k6/                  부하 스크립트
results/             각 실행의 원본 출력
docs/RESULTS.md      전체 결과와 해석
```

> `docker-compose.yml`의 계정 정보는 로컬 실험 전용이다.
