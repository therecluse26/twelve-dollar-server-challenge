# Results: Symfony, Laravel PHP and Laravel Rust, like for like

The plan is [`METHODOLOGY.md`](METHODOLOGY.md), committed before the first scored run. The data is in
[`results/`](results/): every run of the 3 scored rounds is kept. The tables after the summary come from
`python3 bench/report.py results/round-1 results/round-2 results/round-3`. `python3 bench/export.py` writes the same
data as CSV.

- **Run**: `bench-20261216-202848`, from commit `e915e84`, 3 rounds in parallel, on 16 December 2026, 15:28 to 19:56
  US Eastern (266 minutes).
- **Hardware**: per round, one `c7i.large` server with 1 core (Intel Xeon Platinum 8488C) and one `m6a.2xlarge` k6
  box (AMD EPYC 7R13), on-demand, in one cluster placement group in `us-east-1a`.
- **Tests**: every entry passed `test/test.sh` 42/42 in every round.
- **Cost**: about $5.80 for the 3 rounds, $1.01 for the pilots.

## Summary

The score is the challenge's: the most users that pass a 5-minute hold of `bench/load.js` (p95 < 500 ms, p99 < 1 s,
errors < 1%). The values are medians of 3 rounds.

| | Entry | Score (users) | Saturated req/s (32 VUs) | CPU µs per request |
|---|---|--:|--:|--:|
| S1 | Symfony, raw SQL (his, unmodified) | 35,000 | 5,296 | 189 |
| S2 | Symfony, Doctrine ORM | 16,250 | 2,117 | 472 |
| L0 | Laravel, Eloquent (his, unmodified) | 4,500 | 536 | 1,865 |
| L1 | Laravel, Eloquent, tuned like S1 | 5,250 | 655 | 1,524 |
| L2 | Laravel, S1's raw SQL, tuned like S1 | 10,000 | 1,233 | 810 |
| R1 | Laravel Rust, ORM (his, unmodified) | 48,000 | 7,922 | 126 |
| R2 | Laravel Rust, S1's raw SQL | 50,250 | 9,874 | 101 |

### What each variable is worth

One variable changes between each pair. The percentages are of the medians.

| Change | Pair | Score | Saturated req/s | CPU per request |
|---|---|--:|--:|--:|
| S1's php.ini, preload, JIT, Caddyfile and SQLite settings, for Laravel | L0 → L1 | +17% | +22% | −18% |
| ORM → raw SQL, Laravel PHP | L1 → L2 | +90% | +88% | −47% |
| ORM → raw SQL, Symfony | S2 → S1 | +115% | +150% | −60% |
| ORM → raw SQL, Laravel Rust | R1 → R2 | +5% | +25% | −20% |
| Laravel PHP → Symfony, both with an ORM | L1 → S2 | +210% | +223% | −69% |
| Laravel PHP → Symfony, both with S1's SQL | L2 → S1 | +250% | +330% | −77% |
| Symfony → Laravel Rust, both with S1's SQL | S1 → R2 | +44% | +86% | −47% |

### Findings

1. **His entries reproduce.** On this hardware, his 3 entries score about twice their leaderboard scores on the
   DigitalOcean droplet: S1 35,000 against 19,000 (×1.84), L0 4,500 against 2,500 (×1.80), R1 48,000 against 22,000
   (×2.18). Their order is the same.
2. **His Laravel Rust entry beats his Symfony FrankenPHP entry.** R1, with its ORM, scores 37% more users than S1,
   with hand-written SQL. On the leaderboard, R1 also scores more than S1 (22,000 against 19,000). His post's
   headline compares Laravel Rust with his Symfony ReactPHP entry (30,000 on the droplet), which this run doesn't
   test. His Symfony Swoole entry (28,000 on the droplet) is in the [Swoole batch](#swoole-batch).
3. **The data layer is most of the gap between his Symfony and Laravel PHP entries.** Tuning Laravel like S1 gains
   17%. Moving Laravel to S1's SQL gains 90% more. Moving Symfony to Doctrine costs it 54% of its score. Laravel
   Rust's ORM costs it only 5%.
4. **With the same SQL and the same tuning, Laravel PHP still costs 4.3 times Symfony's CPU per request** (810 µs
   against 189 µs), and scores 29% of Symfony's users. With an ORM each, the ratio is 3.2 (1,524 µs against 472 µs).
5. **The Laravel entries do run in Octane's worker mode, tuned.** The audit of every round shows FrankenPHP 1.13.5 in
   worker mode, OPcache with `validate_timestamps=0`, the tracing JIT, about 2,410 preloaded classes, `APP_ENV=production`,
   `APP_DEBUG=false`, cached config, routes and events, and Composer's authoritative class map. L0, as shipped, has
   no php.ini: no JIT, no preload and `validate_timestamps=1`. That is what L1 changes, for +17%.
6. **What limits each entry at its score is different.**
   - The PHP entries are CPU-bound: their server's CPU is 99–100% busy in the saturation runs, and 78–87% on average over
     the whole confirm run (the average includes the 60 s ramp-up and the ramp-down).
   - S1 is also at its memory limit. It uses about 50 KB per user: 1,064 MiB at 20,000 users, 1,549 MiB at 30,000.
     The kernel killed it for exceeding the 2 GiB limit 3 times: at 40,000 and 37,500 users in round 1, and at
     40,000 in round 2 (`results/round-1/logs/step-S1-40000u.oom-journal.txt`). In round 3, it passed 39,750 users
     with its peak memory at the limit (2,048 MiB): the kernel reclaimed file cache and didn't kill it. That is most
     of S1's 16% spread between rounds.
   - The Rust entries fail with CPU to spare. Near 49,000 to 50,500 users, their p95 jumps from about 3 ms to over
     400 ms while the server's CPU is 49–62% busy. This run doesn't measure the cause. The kernel's connection queues
     or the number of open connections are candidates. The challenge doesn't allow kernel tuning (rule 11).
7. **At a fixed request rate, every entry is fast.** At 267–292 req/s (half the slowest entry's saturated rate),
   every p99 is under 4 ms (except one L0 round, at 23.4 ms), with no errors.

### Spread and repetitions

METHODOLOGY.md asks for 2 more rounds when an entry's rounds disagree by more than 10%, if the budget allows it. 3
results disagree by more than 10%: S1's score (16%), L2's score (18%) and S2's saturated req/s (12%). 2 more rounds
of the whole matrix would cost about 2 × $1.93 = $3.87, so $10.68 in total, over the $10 cap. They weren't run, and
the 3 rounds are reported with their spread.

- S1: see finding 6. Its score depends on whether a run near 40,000 users is OOM-killed.
- L2: 10,000 and 9,750 at 2 workers (rounds 1 and 2), 11,500 at 4 workers (round 3, where the sweep picked 4). Round 3
  changes the pair and the worker count together.
- S2: 2,111, 2,117 and 2,356 req/s. Its score is 16,250 in all 3 rounds.
- R1, R2, L0 and L1 are within the 10% rule: their scores spread 1–6%, their saturated req/s 5–10%.

### Limitations

- The hardware is not the challenge's droplet: a c7i core is faster, and the network is AWS's. The comparison is
  between entries on identical hardware.
- 3 rounds, all on 16 December 2026, in one zone.
- The SQLite versions differ by stack: 3.45.2 in FrankenPHP's binary, 3.54.1 bundled with rusqlite.
- The score search holds each step for 60 s. Only the confirm run holds for the README's 5 minutes.
- The Laravel preload list is broader than S1's (2,410 classes against 727), because Laravel writes no list.
- Not run: his Symfony ReactPHP entry, Laravel Go and Bash. The Swoole batch below adds his Symfony Swoole entry and
  Laravel on Octane's Swoole server.
- The OOM journal for S1 was read over SSH during the run and copied by hand. The harness doesn't save it.

## Deviations

None in the 3 scored rounds. The Swoole batch was added to METHODOLOGY.md, and committed, before it ran.

## Swoole batch

Running: see [METHODOLOGY.md](METHODOLOGY.md#swoole-batch-added-2026-12-16-before-it-ran).

## Tables (3 scored rounds)

### The challenge score (users passing the 5-minute hold)

| Entry | Median | Min | Max | R1 | R2 | R3 | req/s at the score | server CPU at the score | peak memory MiB at the score |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 35,000 | 34,000 | 39,750 | 35,000 | 34,000 | 39,750 | 3,253 | 87% | 1,822 |
| S2 Symfony, Doctrine ORM | 16,250 | 16,250 | 16,250 | 16,250 | 16,250 | 16,250 | 1,515 | 82% | 903 |
| L0 Laravel, Eloquent (his) | 4,500 | 4,250 | 4,500 | 4,500 | 4,500 | 4,250 | 420 | 82% | 349 |
| L1 Laravel tuned, Eloquent | 5,250 | 5,000 | 5,250 | 5,250 | 5,250 | 5,000 | 490 | 81% | 489 |
| L2 Laravel tuned, raw SQL | 10,000 | 9,750 | 11,500 | 10,000 | 9,750 | 11,500 | 934 | 82% | 714 |
| R1 Laravel Rust, ORM (his) | 48,000 | 47,750 | 48,250 | 48,250 | 47,750 | 48,000 | 4,481 | 66% | 937 |
| R2 Laravel Rust, raw SQL | 50,250 | 49,750 | 50,250 | 50,250 | 50,250 | 49,750 | 4,691 | 60% | 968 |

### Saturated throughput (bench/sat.js, no think time, 90 s measured)

#### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 5,296 | 5,118 | 5,527 | 5,118 | 5,296 | 5,527 | 5.7 | 9.6 | 12.1 | 0.00% |
| S2 Symfony, Doctrine ORM | 2,117 | 2,111 | 2,356 | 2,111 | 2,117 | 2,356 | 14.8 | 18.8 | 21.0 | 0.00% |
| L0 Laravel, Eloquent (his) | 536 | 534 | 585 | 536 | 534 | 585 | 59.0 | 68.0 | 74.0 | 0.00% |
| L1 Laravel tuned, Eloquent | 655 | 631 | 667 | 655 | 631 | 667 | 48.7 | 57.2 | 62.1 | 0.00% |
| L2 Laravel tuned, raw SQL | 1,233 | 1,207 | 1,321 | 1,233 | 1,207 | 1,321 | 25.6 | 30.3 | 32.9 | 0.00% |
| R1 Laravel Rust, ORM (his) | 7,922 | 7,884 | 8,632 | 7,922 | 7,884 | 8,632 | 3.9 | 6.2 | 7.2 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,874 | 9,752 | 10,501 | 9,874 | 9,752 | 10,501 | 3.1 | 4.4 | 6.1 | 0.00% |

#### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 5,341 | 4,813 | 5,736 | 4,813 | 5,341 | 5,736 | 11.6 | 16.4 | 18.9 | 0.00% |
| S2 Symfony, Doctrine ORM | 2,124 | 2,100 | 2,364 | 2,124 | 2,100 | 2,364 | 29.8 | 34.8 | 37.8 | 0.00% |
| L0 Laravel, Eloquent (his) | 531 | 530 | 578 | 530 | 531 | 578 | 119.7 | 130.8 | 138.9 | 0.00% |
| L1 Laravel tuned, Eloquent | 640 | 632 | 652 | 640 | 632 | 652 | 99.0 | 109.0 | 116.0 | 0.00% |
| L2 Laravel tuned, raw SQL | 1,222 | 1,182 | 1,294 | 1,222 | 1,182 | 1,294 | 51.8 | 57.1 | 61.0 | 0.00% |
| R1 Laravel Rust, ORM (his) | 7,738 | 7,656 | 8,433 | 7,656 | 7,738 | 8,433 | 8.1 | 12.2 | 14.1 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,759 | 9,722 | 10,436 | 9,759 | 9,722 | 10,436 | 6.4 | 8.2 | 9.9 | 0.00% |

### CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 189 | 177–195 | 99% | 91 | 91–91 |
| S2 Symfony, Doctrine ORM | 472 | 424–473 | 100% | 101 | 101–107 |
| L0 Laravel, Eloquent (his) | 1,865 | 1,709–1,872 | 100% | 159 | 159–165 |
| L1 Laravel tuned, Eloquent | 1,524 | 1,499–1,585 | 100% | 265 | 265–265 |
| L2 Laravel tuned, raw SQL | 810 | 756–828 | 100% | 265 | 265–265 |
| R1 Laravel Rust, ORM (his) | 126 | 116–127 | 99% | 46 | 44–50 |
| R2 Laravel Rust, raw SQL | 101 | 95–102 | 98% | 76 | 66–96 |

### Latency at a fixed request rate (bench/rate.js, 2 minutes)

Rate per round (50% of the slowest entry's saturated req/s at 32 VUs): R1: 268 req/s, R2: 267 req/s, R3: 292 req/s

| Entry | p50 ms | p95 ms | p95 range | p99 ms | p99 range | errors | achieved req/s |
|---|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 0.5 | 0.6 | 0.5–0.6 | 0.9 | 0.8–0.9 | 0.00% | 268.3 |
| S2 Symfony, Doctrine ORM | 0.7 | 0.9 | 0.8–0.9 | 1.2 | 1.1–1.7 | 0.00% | 269.5 |
| L0 Laravel, Eloquent (his) | 1.9 | 2.5 | 2.3–2.8 | 3.9 | 3.4–23.4 | 0.00% | 269.2 |
| L1 Laravel tuned, Eloquent | 1.7 | 2.1 | 1.9–2.1 | 2.7 | 2.1–2.9 | 0.00% | 269.6 |
| L2 Laravel tuned, raw SQL | 1.0 | 1.2 | 1.1–1.2 | 1.8 | 1.5–1.8 | 0.00% | 268.9 |
| R1 Laravel Rust, ORM (his) | 0.3 | 0.4 | 0.4–0.4 | 0.4 | 0.4–0.4 | 0.00% | 270.0 |
| R2 Laravel Rust, raw SQL | 0.3 | 0.4 | 0.3–0.4 | 0.4 | 0.4–0.4 | 0.00% | 269.4 |

### Worker sweep (32 VUs, 60 s, req/s)

| Entry | Round | 1 worker | 2 workers | 4 workers | best |
|---|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | R1 | 4,937 | 5,246 | 5,075 | 2 |
| S1 Symfony, raw SQL (his) | R2 | 4,877 | 5,210 | 4,853 | 2 |
| S1 Symfony, raw SQL (his) | R3 | 4,944 | 5,790 | 5,274 | 2 |
| S2 Symfony, Doctrine ORM | R1 | 1,968 | 2,122 | 2,161 | 2 |
| S2 Symfony, Doctrine ORM | R2 | 1,947 | 2,118 | 2,123 | 2 |
| S2 Symfony, Doctrine ORM | R3 | 2,083 | 2,186 | 2,269 | 4 |
| L1 Laravel tuned, Eloquent | R1 | 616 | 626 | 649 | 4 |
| L1 Laravel tuned, Eloquent | R2 | 610 | 609 | 629 | 4 |
| L1 Laravel tuned, Eloquent | R3 | 670 | 681 | 684 | 2 |
| L2 Laravel tuned, raw SQL | R1 | 1,165 | 1,224 | 1,242 | 2 |
| L2 Laravel tuned, raw SQL | R2 | 1,146 | 1,186 | 1,208 | 2 |
| L2 Laravel tuned, raw SQL | R3 | 1,230 | 1,281 | 1,330 | 4 |

### Score search steps (users: pass or FAIL)

| Entry | Round | Search steps | Score | Confirm runs |
|---|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | R1 | 20,000 pass, 40,000 error, 30,000 pass, 35,000 pass, 37,500 error, 36,250 FAIL, 35,500 FAIL, 35,250 FAIL | 35,000 | 1 |
| S1 Symfony, raw SQL (his) | R2 | 20,000 pass, 40,000 error, 30,000 pass, 35,000 FAIL, 32,500 pass, 33,750 pass, 34,250 FAIL, 34,000 pass | 34,000 | 1 |
| S1 Symfony, raw SQL (his) | R3 | 20,000 pass, 40,000 FAIL, 30,000 pass, 35,000 pass, 37,500 pass, 38,750 pass, 39,250 pass, 39,500 pass, 39,750 pass | 39,750 | 1 |
| S2 Symfony, Doctrine ORM | R1 | 10,000 pass, 20,000 FAIL, 15,000 pass, 17,500 FAIL, 16,250 pass, 16,750 FAIL, 16,500 FAIL | 16,250 | 1 |
| S2 Symfony, Doctrine ORM | R2 | 10,000 pass, 20,000 FAIL, 15,000 pass, 17,500 FAIL, 16,250 pass, 16,750 FAIL, 16,500 FAIL | 16,250 | 1 |
| S2 Symfony, Doctrine ORM | R3 | 10,000 pass, 20,000 FAIL, 15,000 pass, 17,500 FAIL, 16,250 pass, 16,750 FAIL, 16,500 FAIL | 16,250 | 1 |
| L0 Laravel, Eloquent (his) | R1 | 2,500 pass, 5,000 FAIL, 3,750 pass, 4,250 pass, 4,500 pass, 4,750 FAIL | 4,500 | 1 |
| L0 Laravel, Eloquent (his) | R2 | 2,500 pass, 5,000 FAIL, 3,750 pass, 4,250 pass, 4,500 pass, 4,750 FAIL | 4,500 | 1 |
| L0 Laravel, Eloquent (his) | R3 | 2,500 pass, 5,000 FAIL, 3,750 pass, 4,250 pass, 4,500 FAIL | 4,250 | 1 |
| L1 Laravel tuned, Eloquent | R1 | 2,500 pass, 5,000 pass, 10,000 FAIL, 7,500 FAIL, 6,250 FAIL, 5,500 FAIL, 5,250 pass | 5,250 | 1 |
| L1 Laravel tuned, Eloquent | R2 | 2,500 pass, 5,000 pass, 10,000 FAIL, 7,500 FAIL, 6,250 FAIL, 5,500 FAIL, 5,250 pass | 5,250 | 1 |
| L1 Laravel tuned, Eloquent | R3 | 2,500 pass, 5,000 pass, 10,000 FAIL, 7,500 FAIL, 6,250 FAIL, 5,500 FAIL, 5,250 FAIL | 5,000 | 1 |
| L2 Laravel tuned, raw SQL | R1 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 FAIL, 10,500 FAIL, 10,250 FAIL | 10,000 | 1 |
| L2 Laravel tuned, raw SQL | R2 | 5,000 pass, 10,000 FAIL, 7,500 pass, 8,750 pass, 9,250 pass, 9,500 pass, 9,750 pass | 9,750 | 1 |
| L2 Laravel tuned, raw SQL | R3 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 pass, 11,750 FAIL, 11,500 pass | 11,500 | 1 |
| R1 Laravel Rust, ORM (his) | R1 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 FAIL, 47,500 pass, 48,250 pass, 48,500 FAIL | 48,250 | 1 |
| R1 Laravel Rust, ORM (his) | R2 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 FAIL, 47,500 pass, 48,250 FAIL, 47,750 pass, 48,000 FAIL | 47,750 | 1 |
| R1 Laravel Rust, ORM (his) | R3 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 FAIL, 47,500 pass, 48,250 FAIL, 47,750 pass, 48,000 pass | 48,000 | 1 |
| R2 Laravel Rust, raw SQL | R1 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |
| R2 Laravel Rust, raw SQL | R2 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |
| R2 Laravel Rust, raw SQL | R3 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 FAIL | 49,750 | 1 |

### Validity checks

- Highest mean k6-box CPU in any run: 32.9% (step-R2-64000u). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): S1 score spread 16%; L2 score spread 18%; S2 sat32 spread 12%.
- Failed or excluded runs: 
  - round-1 `step-S1-40000u`: server ('cg',): rc=2
  - round-1 `step-S1-37500u`: server ('cg',): rc=2
  - round-2 `step-S1-40000u`: server ('cg',): rc=2
