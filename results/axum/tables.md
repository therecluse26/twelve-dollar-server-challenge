
## Saturated throughput (bench/sat.js, no think time, 90 s measured)

### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,382 | 9,186 | 9,594 | 9,186 | 9,382 | 9,594 | 3.3 | 3.8 | 4.5 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,597 | 9,578 | 10,288 | 9,597 | 9,578 | 10,288 | 3.2 | 4.5 | 6.3 | 0.00% |
| A1 Axum, raw SQL | 16,960 | 16,689 | 17,662 | 16,689 | 16,960 | 17,662 | 1.8 | 2.0 | 3.9 | 0.00% |
| A2 Axum, SeaORM | 8,929 | 8,716 | 9,293 | 8,716 | 8,929 | 9,293 | 3.2 | 4.4 | 5.2 | 0.00% |
| A3 Axum, Diesel | 22,888 | 22,880 | 23,917 | 22,888 | 22,880 | 23,917 | 1.2 | 1.6 | 3.4 | 0.00% |

### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,219 | 8,962 | 9,748 | 8,962 | 9,219 | 9,748 | 6.7 | 7.6 | 16.9 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,676 | 9,410 | 10,196 | 9,410 | 9,676 | 10,196 | 6.5 | 8.3 | 10.4 | 0.00% |
| A1 Axum, raw SQL | 16,817 | 16,481 | 17,708 | 16,481 | 16,817 | 17,708 | 3.5 | 4.0 | 17.7 | 0.00% |
| A2 Axum, SeaORM | 8,808 | 8,602 | 9,066 | 8,602 | 8,808 | 9,066 | 6.3 | 9.0 | 20.1 | 0.00% |
| A3 Axum, Diesel | 22,492 | 22,075 | 23,542 | 22,075 | 22,492 | 23,542 | 2.6 | 3.1 | 16.5 | 0.00% |

## CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 105 | 102–107 | 97% | 67 | 67–67 |
| R2 Laravel Rust, raw SQL | 104 | 97–104 | 99% | 68 | 55–68 |
| A1 Axum, raw SQL | 56 | 54–57 | 94% | 23 | 23–24 |
| A2 Axum, SeaORM | 109 | 105–112 | 97% | 20 | 20–21 |
| A3 Axum, Diesel | 41 | 39–41 | 92% | 27 | 27–28 |

## Validity checks

- Highest mean k6-box CPU in any run: 54.7% (sat-A3-64vu). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): none.
- Failed or excluded runs: none.
