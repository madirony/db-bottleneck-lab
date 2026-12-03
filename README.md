# db-bottleneck-lab

실무에서 내린 성능 판단이 실제로 그 메커니즘이었는지를 통제된 환경에서 재현하고 계측한 기록.

운영 환경에서 겪은 문제를 그대로 재현할 수는 없으므로, **절대 수치가 아니라 조건 간 상대 비교**를 목적으로 한다. 각 실험은 하나의 원인만 바꾸고 나머지는 고정한다.

이 저장소의 모든 수치는 로컬 Docker에서 재현한 실험 값이며 운영 환경에서 잰 값이 아니다.

전체 결과와 해석은 [docs/RESULTS.md](docs/RESULTS.md).

---

## 환경

| 항목 | 값 |
|---|---|
| DBMS | MySQL 8.0 (Docker) |
| 버퍼 풀 | 256MB |
| 격리 수준 | REPEATABLE READ |
| 대상 데이터 | `tb_record` 500만 행, `tb_detail` 500만 행, `tb_ref` 300만 행 |
| 코어 | 도커 할당 10 (부하 생성기와 애플리케이션이 같은 머신) |
| 측정 | `EXPLAIN` / `EXPLAIN ANALYZE`, `performance_schema.data_locks` |
| 부하·관측 | k6 → Prometheus remote write, mysqld_exporter → Prometheus, Grafana |

데이터는 컬럼별로 서로 다른 해시를 적용해 상호 독립 분포로 생성한다.

절대 처리량은 이 머신에 종속된다. **하드웨어와 무관한 지표는 요청 한 건이 검사하는 행 수와
읽는 페이지 수이며, 주장은 그 값으로 한다.** 실험 설계에서 잡은 오류 네 건은 RESULTS.md에 남겼다.
네 건 모두 에러 없이 그럴듯한 값이 나온 경우다.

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
| 7 | 일반 SELECT가 쓰기를 막는가 | 500만 행 조회 뒤 트랜잭션이 열려 있는 동안 레코드 락 0개 |
| 8 | 부하 중 인덱스 적용 전후 (Grafana) | 요청 한 건이 훑는 행 160만 → 0.8 |
| 9 | 실무 사례 재현: 세 원인 동시 → 하나씩 제거 | 285.19ms → 11.79 → 0.69 |
| 10 | 같은 조회를 동시 부하 조건에서 | 동시 19~40에서 p95 1.53 ~ 1.97초 |
| 11 | 포화점 | 동시 16건 부근에서 처리량이 평평해짐. 포화 처리량 20.4 → 9,565 req/s |

5번과 6번을 같이 보면, **누적은 선형인데 장애는 선형이 아니다.**
임계를 넘기 전까지는 조금 느린 상태로만 보이므로 사전에 드러나지 않는다.

9번과 11번을 같이 보면, **단일 실행 0.29초 짜리 조회는 처리량이 초당 20건 안팎(동시 16건 부근)에서 멈추고
그 이후 응답 시간 증가는 전부 대기다.** 요청 한 건이 읽는 페이지가 31만으로 일정한데
동시 4건에서 64건으로 가면 p95가 9배 느려지는 것이 근거다.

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

cd app && npm install && cd ..
./scenarios/run_08_monitored.sh       # 부하 중 인덱스 적용, Grafana 타임라인
./scenarios/run_09_p3_repro.sh        # 세 원인 동시 → 하나씩 제거
./scenarios/run_10_p3_load.sh         # 같은 조회를 동시 부하 조건에서
./scenarios/run_11_saturation.sh      # 포화점 (동시 1~64 계단)
```

`run_08` 이후는 모니터링 스택이 필요하다. `docker compose up -d` 로 함께 뜬다.

| | |
|---|---|
| Grafana | http://localhost:3001 (익명 접근) |
| Prometheus | http://localhost:9090 |
| mysqld_exporter | http://localhost:9104/metrics |

대시보드 두 개가 자동 등록된다. `DB 병목 재현 실험`, `실무 P3 재현 · 레거시 코어 API`.

`results/`에는 스크립트 콘솔 출력과 k6 요약이 있다. 값마다 출처는 다음과 같다.

- 실험 7: 콘솔 출력으로 확인했다.
- 실험 8, 10: 구간별, 동시성별 값(UPDATE p95 6.56s, 실패율 55.13%, 동시 19~40의 p95, 325,437 페이지, 9,445 req/s 등)은 Grafana 패널에서 읽었다. `results/10_k6_monitored.txt`와 `results/12_k6_p3.txt`는 전 구간 k6 요약이다.
- 실험 9: 표는 `results/11_p3_repro.txt` 기준이다.

---

## 구성

```
docker-compose.yml   MySQL 8, 슬로우 쿼리 로그 0.1초, 버퍼 풀 256M
schema/              테이블 DDL
seed/                건수별 데이터 생성
scenarios/           실험 스크립트
app/                 Node + mysql2 HTTP 계층 (k6 부하 대상)
k6/                  부하 스크립트
monitoring/          Prometheus 설정, Grafana 데이터소스·대시보드 프로비저닝
results/             스크립트 출력과 k6 요약 (일부 값은 Grafana에서 읽음, 위 참고)
docs/RESULTS.md      전체 결과와 해석
```

> `docker-compose.yml`의 계정 정보는 로컬 실험 전용이다.
