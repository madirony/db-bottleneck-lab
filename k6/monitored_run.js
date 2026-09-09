import http from 'k6/http';
import { check } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const errRate = new Rate('lock_timeout_rate');
const dur = new Trend('update_ms', true);

// 2:05 ~ 3:00 구간은 부하를 0으로 내린다. 그 창에서 인덱스를 적용한다.
// ALTER 가 메타데이터 락을 기다리며 뒤따르는 쿼리를 줄세우는 상황을 피하기 위함이고,
// 부하를 건 채로 DDL 을 넣으면 회복이 아니라 정지로 관측된다.
export const options = {
  stages: [
    { duration: '20s', target: 1 },
    { duration: '20s', target: 5 },
    { duration: '20s', target: 20 },
    { duration: '60s', target: 20 },   // 무인덱스 · 부하 유지
    { duration: '5s',  target: 0 },
    { duration: '55s', target: 0 },    // 인덱스 적용 창
    { duration: '20s', target: 20 },
    { duration: '60s', target: 20 },   // 인덱스 · 부하 유지
  ],
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const res = http.post('http://localhost:8088/update?user=500', null, { timeout: '30s' });
  dur.add(res.timings.duration);
  errRate.add(res.status !== 200);
  check(res, { 'ok': (r) => r.status === 200 });
}
