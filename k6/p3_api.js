import http from 'k6/http';
import { check } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const errRate = new Rate('api_error_rate');
const dur = new Trend('api_ms', true);

// 전반 2분은 세 원인이 걸린 상태(legacy), 후반 2분은 고친 상태(tuned).
// 중간 40초는 인덱스를 바꾸는 창이라 부하를 0으로 내린다.
export const options = {
  stages: [
    { duration: '20s', target: 5 },
    { duration: '20s', target: 20 },
    { duration: '80s', target: 40 },
    { duration: '5s',  target: 0 },
    { duration: '40s', target: 0 },
    { duration: '20s', target: 40 },
    { duration: '80s', target: 40 },
  ],
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const mode = __ENV.PHASE_SWITCH_AT && (Date.now() / 1000) > Number(__ENV.PHASE_SWITCH_AT)
    ? 'tuned' : 'legacy';
  const res = http.get(`http://localhost:8088/api/records?mode=${mode}`, { timeout: '60s' });
  dur.add(res.timings.duration);
  errRate.add(res.status !== 200);
  check(res, { 'ok': (r) => r.status === 200 });
}
