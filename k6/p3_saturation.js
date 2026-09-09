import http from 'k6/http';
import { check } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const errRate = new Rate('api_error_rate');
const dur = new Trend('api_ms', true);

// 동시 요청 수를 계단으로 올리며 각 단계에서 30초씩 정상 상태를 유지한다.
// 처리량이 어느 지점부터 평평해지는지(포화점)를 보기 위한 구성이다.
const STEPS = [1, 2, 4, 8, 16, 32, 64];
export const options = {
  stages: STEPS.flatMap((v) => ([
    { duration: '5s',  target: v },
    { duration: '30s', target: v },
  ])),
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const res = http.get(`http://localhost:8088/api/records?mode=${__ENV.MODE}`, { timeout: '120s' });
  dur.add(res.timings.duration);
  errRate.add(res.status !== 200);
  check(res, { 'ok': (r) => r.status === 200 });
}
