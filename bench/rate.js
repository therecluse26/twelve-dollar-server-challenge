// Fixed-rate variant of bench/load.js: the same requests in the same proportions as bench/sat.js (feed, one post
// from it, a like 15% of the time, a new post 2% of the time), started at a constant rate whatever the server's
// speed (k6's constant-arrival-rate), so every entry gets the same load and the latency is what differs.
//   k6 run -e BASE_URL=... -e TOKENS=... -e RPS=1500 -e DURATION=3m bench/rate.js
// RPS is in requests per second: one iteration sends 2 + 0.15 + 0.02 = 2.17 requests on average.
import http from 'k6/http';
import { check } from 'k6';
import { SharedArray } from 'k6/data';

const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1:3000';
const tokens = new SharedArray('tokens', () => JSON.parse(open(__ENV.TOKENS)));
const REQUESTS_PER_ITERATION = 2.17;

export const options = {
  scenarios: {
    users: {
      executor: 'constant-arrival-rate',
      rate: Math.round(Number(__ENV.RPS || 500) / REQUESTS_PER_ITERATION),
      timeUnit: '1s',
      duration: __ENV.DURATION || '3m',
      preAllocatedVUs: Number(__ENV.PRE_VUS || 200),
      maxVUs: Number(__ENV.MAX_VUS || 5000),
    },
  },
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const user = tokens[Math.floor(Math.random() * tokens.length)];
  const auth = { headers: { Authorization: `Bearer ${user.token}`, 'Content-Type': 'application/json' } };
  const feed = http.get(`${BASE_URL}/feed`, { tags: { name: 'GET /feed' } });
  if (!check(feed, { 'feed 200': (r) => r.status === 200 })) return;
  const posts = feed.json('posts');
  const post = posts[Math.floor(Math.random() * posts.length)];
  check(http.get(`${BASE_URL}/posts/${post.id}`, { tags: { name: 'GET /posts/:id' } }), { 'post 200': (r) => r.status === 200 });
  if (Math.random() < 0.15) {
    const r = http.post(`${BASE_URL}/posts/${post.id}/like`, null, { ...auth, tags: { name: 'POST /posts/:id/like' } });
    check(r, { 'like 200/201': (r) => r.status === 200 || r.status === 201 });
  }
  if (Math.random() < 0.02) {
    const body = JSON.stringify({ body: `${user.username} says hi at ${new Date().toISOString()} (VU ${__VU}, iter ${__ITER})` });
    check(http.post(`${BASE_URL}/posts`, body, { ...auth, tags: { name: 'POST /posts' } }), { 'create 201': (r) => r.status === 201 });
  }
}
