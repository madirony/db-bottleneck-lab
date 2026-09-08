import http from 'k6/http';
import { check } from 'k6';
import { Rate, Trend } from 'k6/metrics';

const errRate = new Rate('lock_timeout_rate');
const dur = new Trend('update_ms', true);

export const options = {
  stages: [
    { duration: '15s', target: 1 },
    { duration: '15s', target: 5 },
    { duration: '15s', target: 10 },
    { duration: '15s', target: 20 },
    { duration: '15s', target: 40 },
  ],
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const res = http.post('http://localhost:8088/update?user=500', null, { timeout: '30s' });
  dur.add(res.timings.duration);
  errRate.add(res.status !== 200);
  check(res, { 'ok': (r) => r.status === 200 });
}
