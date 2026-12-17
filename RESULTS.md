# Results: Symfony, Laravel PHP and Laravel Rust, like for like

The plan is [`METHODOLOGY.md`](METHODOLOGY.md), committed before the first scored run. The data is in
[`results/`](results/): every run is kept. There are 3 batches, each of 3 rounds on its own pairs: the main matrix
(`results/round-N/`), a Swoole batch (`results/swoole/`) and a ReactPHP batch (`results/react/`). The tables at
the end come from `python3 bench/report.py <the batch's 3 round folders>`. `python3 bench/export.py` writes all of
it as CSV (`results/export/`).

## At a glance

| Entry | Batch | Score (users) | Saturated req/s | CPU µs per request |
|---|---|--:|--:|--:|
| Sre: Symfony on ReactPHP (his) | ReactPHP | 51,250 | 9,026 | 108 |
| R2: Laravel Rust, raw SQL | main | 50,250 | 9,874 | 101 |
| Ssw: Symfony on Swoole (his) | Swoole | 50,250 | 8,416 | 116 |
| R1: Laravel Rust, ORM (his) | main | 48,000 | 7,922 | 126 |
| S1: Symfony on FrankenPHP (his) | main | 35,000 | 5,296 | 189 |
| S2: Symfony, Doctrine ORM | main | 16,250 | 2,117 | 472 |
| L2sw: Laravel on Octane's Swoole, raw SQL | Swoole | 11,500 | 1,457 | 679 |
| L2: Laravel, raw SQL, tuned | main | 10,000 | 1,233 | 810 |
| L1: Laravel, Eloquent, tuned | main | 5,250 | 655 | 1,524 |
| L0: Laravel, Eloquent (his) | main | 4,500 | 536 | 1,865 |

Medians of 3 rounds, from the batches without warm-ups (see the deviations). The [head-to-head batch](#head-to-head-batch)
puts R1, R2 and Sre on the same pairs, with warm-ups: R2 94, Sre 99 and R1 116 µs per request. The [Axum batch](#axum-batch)
puts plain Axum entries beside R2 and Sre: A3 (Diesel) 41, A1 (raw SQL) 56, R2 104, Sre 105 and A2 (SeaORM) 109 µs per
request. Rows from different
batches ran on different pairs; each batch's anchor entries reproduce
within 5% of their req/s in the other batches. The scores from 48,000 users up sit at a shared limit near
50,000 users (finding 6 of the main rounds, finding 5 of the Swoole batch), so CPU per request ranks those 4 entries.

## The main rounds

- **Run**: `bench-20261216-202848`, from commit `e915e84`, 3 rounds in parallel, on 16 December 2026, 15:28 to 19:56
  US Eastern (266 minutes).
- **Hardware**: per round, one `c7i.large` server with 1 core (Intel Xeon Platinum 8488C) and one `m6a.2xlarge` k6
  box (AMD EPYC 7R13), on-demand, in one cluster placement group in `us-east-1a`.
- **Tests**: every entry passed `test/test.sh` 42/42 in every round.
- **Cost**: about $5.80 for the 3 rounds, $1.01 for the pilots. With the 3 batches below ($2.58, $2.39 and $0.99)
  and the stopped Swoole run ($0.74), about $13.51 in all.

### Summary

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
   headline compares Laravel Rust with his Symfony ReactPHP entry (30,000 on the droplet): see the
   [ReactPHP batch](#reactphp-batch). His Symfony Swoole entry (28,000 on the droplet) is in the
   [Swoole batch](#swoole-batch).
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
- Not run in the main rounds: his Symfony Swoole and ReactPHP entries, Laravel Go and Bash. The Swoole and ReactPHP
  batches below add his Swoole and ReactPHP entries, and Laravel on Octane's Swoole server. Laravel Go and Bash
  weren't run.
- The OOM journal for S1 was read over SSH during the run and copied by hand. The harness doesn't save it.

## Deviations

- **No warm-ups in the main rounds, the Swoole batch and the ReactPHP batch.** Every warm-up stopped at once: k6
  v2.4.0 has no `--no-summary` flag, and the harness passed it (all 197 `*-warm.txt` logs show
  `unknown flag: --no-summary`). So every measured run started right after a fresh start. Found and fixed
  (`--summary-mode=disabled`) before the head-to-head batch's first warm-up. Its effect, measured there: about 8% more
  CPU per request, about the same for R1, R2 and Sre (finding 4 of the head-to-head batch). The comparisons within
  each batch hold; the absolute CPU per request of those batches is probably about 8% high.
- The Swoole, ReactPHP and head-to-head batches were added to METHODOLOGY.md, and committed, before they ran.
- The Swoole batch's first run was stopped and redone in full, for a defect in L2sw (below, and METHODOLOGY.md's
  Deviations).

## Swoole batch

L2 (Laravel on FrankenPHP, the anchor), Ssw (his Symfony Swoole entry, unmodified) and L2sw (L2 on Octane's Swoole
server, with Ssw's PHP build and Swoole settings), 3 rounds on 3 new pairs: run `bench-20261217-013652`, from commit
`ab91190`, 20:37 to 22:36 US Eastern (118 minutes, about $2.58). Every entry passed 42/42 in every round. No run
failed, and no result spread more than 10% between rounds.

| | Entry | Score (users) | Saturated req/s (32 VUs) | CPU µs per request | p99 at a fixed rate |
|---|---|--:|--:|--:|--:|
| Ssw | Symfony on Swoole, raw SQL (his, unmodified) | 50,250 | 8,416 | 116 | 5.0 ms |
| L2sw | Laravel on Octane's Swoole server, S1's raw SQL | 11,500 | 1,457 | 679 | 23.8 ms |
| L2 | Laravel on FrankenPHP, S1's raw SQL (the anchor) | 10,500 | 1,292 | 773 | 2.8 ms |

1. **The anchor reproduces.** L2 scores 10,250 to 10,500 users here, inside its 9,750 to 11,500 in the main rounds.
2. **Swoole gains Laravel about 10%.** On the same pairs, L2sw scores 10% more users than L2, serves 13% more
   requests per second saturated, and uses 12% less CPU per request.
3. **On the same Swoole build and settings, Symfony serves 5.8 times Laravel's requests per second** (8,416 against
   1,457), at 5.9 times less CPU per request (116 µs against 679 µs), with the same SQL. It scores 4.4 times the
   users (50,250 against 11,500).
4. **Ssw is the fastest PHP entry measured.** Its CPU per request (116 µs) is between R1's (126 µs) and R2's (101 µs)
   in the main rounds, and below S1's (189 µs). Those are other pairs, so the comparison is approximate. The ReactPHP
   batch runs Ssw and S1 on the same pairs.
5. **Its score is at the shared limit near 50,000 users.** Ssw stops between 48,750 and 50,500 users, as R1 and R2
   do, with the server's CPU 60% busy at its score. The servers' kernel counters show the listen queue overflowing
   (196,123 and 209,191 times in rounds 2 and 3) and about 13,000 SYN retransmissions a round. A retransmitted SYN
   waits 1 s, past the 500 ms p95 limit. The counters cover a whole round, so they can't be split by entry. Kernel
   settings are Ubuntu's defaults (`somaxconn` 4,096, `tcp_max_syn_backlog` 256), which the challenge doesn't let an
   entry change. Scores near 50,000 may not rank Ssw, R1 and R2; their saturated req/s and CPU per request do.
6. **L2sw has a latency tail and connection resets.** At the fixed rate, with its server about half busy, its p99 is
   19.8 to 32.3 ms, against 2.7 to 2.9 ms for L2 and 3.0 to 7.3 ms for Ssw. In its saturation runs, 0.41% (32 VUs)
   and 0.79% (64 VUs) of requests fail, all with "connection reset by peer", and all on the two POST routes (likes
   and new posts). L2 and Ssw have none. Its server logs show no exception. The cause isn't measured.
7. **Ssw's droplet ratio matches the others.** It scores 50,250 here and 28,000 on the leaderboard (×1.79), as S1
   (×1.84) and L0 (×1.80).

### The first run, stopped

The batch's first run (`bench-20261217-005914`) was stopped 33 minutes in. L2sw had Octane's tick on: every second
it sends a Swoole task, and L2sw has no task workers (as Ssw), so Swoole threw on each one, 27 times in each round's
audit log, and the worker stalled for about 3 s. Its fixed-rate p99 was 357 to 491 ms. With `'tick' => false`, the
batch was redone in full. The first run cost about $0.74, and its partial results are in `results/swoole-aborted-1/`.

## ReactPHP batch

Sre (his Symfony ReactPHP entry, unmodified), Ssw (his Symfony Swoole entry) and S1 (his Symfony FrankenPHP entry),
3 rounds on 3 new pairs: run `bench-20261217-033847`, from commit `afeb77d`, 16 December 22:38 to 17 December 00:29
US Eastern (109 minutes, about $2.39). Every entry passed 42/42 in every round.

| | Entry | Score (users) | Saturated req/s (32 VUs) | CPU µs per request | p99 at a fixed rate |
|---|---|--:|--:|--:|--:|
| Sre | Symfony on ReactPHP, raw SQL (his, unmodified) | 51,250 | 9,026 | 108 | 9.3 ms |
| Ssw | Symfony on Swoole, raw SQL (his, unmodified) | 49,750 | 8,068 | 121 | 15.8 ms |
| S1 | Symfony on FrankenPHP, raw SQL (his, unmodified) | 34,250 | 5,166 | 193 | 4.3 ms |

1. **Both anchors reproduce.** S1 scores 34,250 users here and 35,000 in the main rounds (5,166 and 5,296 req/s
   saturated). Ssw scores 49,750 here and 50,250 in the Swoole batch (8,068 and 8,416 req/s).
2. **His ReactPHP entry is the fastest PHP entry measured.** On the same pairs, against S1, it serves 75% more
   requests per second at 44% less CPU per request, and scores 50% more users. Against Ssw it serves 12% more
   requests per second at 11% less CPU per request, and scores 3% more users.
3. **His post's headline holds against his Laravel Rust entry, narrowly.** Across batches, Sre uses 14% less CPU
   per request than R1 (108 µs against 126 µs), serves 14% more requests per second saturated (9,026 against
   7,922), and scores 7% more users (51,250 against 48,000). R1 uses Laravel Rust's ORM. With S1's raw SQL, Laravel
   Rust (R2) uses 7% less CPU per request than Sre (101 µs against 108 µs) and serves 9% more requests per second
   (9,874 against 9,026). These compare different pairs. The [head-to-head batch](#head-to-head-batch) measures
   the 3 on the same pairs, with the same order.
4. **The scores sit at the shared limit near 50,000 users.** Sre stops between 50,250 and 51,500 users, with the
   server's CPU 55% busy at its score. Ssw, R1 and R2 stop in the same band. The scores near 50,000 don't separate
   these 4 entries; their CPU per request does.
5. **The event loops have a longer tail at moderate load.** At the batch's fixed rate (2,497 to 2,848 req/s, half
   S1's saturated rate), p99 is 4.3 ms for S1, 9.3 ms for Sre and 15.8 ms for Ssw, with no errors.
6. **S1 is killed for memory again.** Its server was OOM-killed at 40,000 users in all 3 rounds
   (`results/react/round-3/logs/step-S1-40000u.oom-journal.txt`). Its score spreads 13% (33,500 to 38,000) and its
   saturated req/s 14%. 2 more rounds would cost about $1.60, past the budget's ceiling, so they weren't run.
7. **Sre's droplet ratio is a little lower.** It scores 51,250 here and 30,000 on the leaderboard (×1.71), against
   ×1.79 to ×2.18 for his other entries. The shared limit near 50,000 users may cap it here.

## Head-to-head batch

R1 (his Laravel Rust entry, unmodified), R2 (Laravel Rust with S1's SQL) and Sre (his Symfony ReactPHP entry,
unmodified), 3 rounds on 3 new pairs: run `bench-20261217-060747`, from commit `2506a2e`, 17 December 01:08 to
01:53 US Eastern (45 minutes, about $0.99). Saturation only (METHODOLOGY.md, "Head-to-head batch"). Every entry
passed 42/42 in every round. Its warm-ups ran; those of the earlier batches didn't (see the deviations).

| | Entry | Saturated req/s (32 VUs) | CPU µs per request | p99 (32 VUs) |
|---|---|--:|--:|--:|
| R2 | Laravel Rust, raw SQL | 10,616 | 94 | 5.0 ms |
| Sre | Symfony on ReactPHP, raw SQL (his, unmodified) | 9,911 | 99 | 4.3 ms |
| R1 | Laravel Rust, ORM (his, unmodified) | 8,638 | 116 | 6.6 ms |

1. **On the same pairs, the order holds in every round.** Per round, R2 uses 5.5%, 5.2% and 2.1% less CPU per
   request than Sre. Sre uses 15.8%, 14.5% and 17.3% less than R1.
2. **His ReactPHP entry beats his Laravel Rust entry.** Sre serves 15% more requests per second than R1, at 14%
   less CPU per request. His post's headline holds for the entries he submitted.
3. **Laravel Rust beats it when it runs the same SQL.** R2 serves 7% more requests per second than Sre, at 5% less
   CPU per request. The gap is small: Laravel Rust's ORM costs R1 more (19% more CPU per request than R2) than
   Rust gains over PHP here.
4. **The missing warm-ups cost every entry about the same.** Against the earlier batches, which had no warm-ups,
   CPU per request is 7.2% lower for R2, 8.3% for R1 and 8.5% for Sre. The batches also ran on different pairs,
   so not all of this is the warm-up. The shift is the same for all 3, so the earlier batches' comparisons hold.
   Their absolute CPU per request is probably about 8% high.

### Where the CPU goes (local profile)

`perf` on a laptop (AMD Ryzen 7 7840HS), each server pinned to 1 core, `bench/sat.js` at 32 VUs
(`bench/profile/`, `results/h2h/profile/`). The laptop's clock speed changes under load, so these give the shares of
the work, not the CPU per request.

| Share of server CPU | R2 | R1 | Sre |
|---|--:|--:|--:|
| The language's own code (Rust: app, framework, async runtime; PHP: interpreter, JIT, extensions) | 18.5% | 34.7% | 56.5% |
| SQLite | 39.2% | 12.2% | 20.0% |
| Kernel (TCP, system calls) | 27.4% | 32.4% | 19.3% |
| libc (malloc, memcpy, locks) | 13.8% | 19.5% | 3.3% |
| System calls per request | 10.0 | 13.2 | 6.8 |

5. **Rust's own code is a small part of the work.** In R2 it is 18.5% of the CPU. Most of the rest is SQLite and
   the kernel, which cost the same whatever language calls them. So Rust's speed applies to about a fifth of R2's
   work, and to about a third of R1's.
6. **Laravel Rust pays costs that Sre avoids.** Each has a cause in the code or the counters:
   - **R2 compiles its 2 read statements again on every request**: about 10% of its CPU (`sqlite3RunParser`,
     `yy_reduce`, `resolveExprStep`). It does keep them in rusqlite's statement cache. *Corrected on 2026-12-17: an
     earlier version said that Laravel Rust keeps only the queries it marks `persistent`. A probe on SQLite's prepare
     function then showed no fresh compiles in R2, only re-prepares.* The cause:
     - SQLite 3.54.1, the version the Rust entries bundle, marks a statement for re-preparing when a bound integer
       may change its plan. R2's reads are marked: `LIMIT ?1` in the feed, and `p.id = ?1` with a join for one post.
     - rusqlite's cache calls `sqlite3_clear_bindings` when it takes a statement back, and that call expires every
       marked statement. So each read compiles again on its next run.
     - `bench/profile/reprepare/` shows it: 1,000 re-prepares in 1,000 runs through the cache, against 0 to 2 for
       one statement run again and again. With `LIMIT 20` in the SQL text, the feed has none.
     - STAT4 is not the cause: R2 and A1 built with `-USQLITE_ENABLE_STAT4` compile as much
       (`results/axum/profile/`).
     - R1's profile shows no SQL compiling. Sre's shows none either: it runs Ubuntu's SQLite 3.45.1 through PDO, and
       keeps its statements in a pool (`src/Doctrine/StatementReuse/`).
   - **The Rust entries read database pages with system calls**: 4.3 (R2) and 3.4 (R1) `pread64` calls per
     request, against 0.01 for Sre. Sre's one connection keeps its pages in SQLite's cache. A likely cause is
     Laravel Rust's pool of several connections, where one connection's write makes the others read pages again.
     This is not confirmed.
   - **The Rust entries hand work between threads**: 1.5 (R2) and 3.7 (R1) `futex` calls per request, against 0
     for Sre, which runs on one thread. On 1 core, R2's server runs 4 threads: Laravel Rust's SQLite driver gives
     each connection its own thread, and sends it each query over a channel.
7. **So a PHP entry can beat a Rust framework here.** Sre's PHP code is slower than Rust code, but it is about half
   of Sre's work. Sre makes fewer system calls, doesn't compile its SQL again, and keeps its pages cached. On 1 core with
   SQLite, those choices matter about as much as the language.

## Axum batch

A1 (Axum, raw SQL: R2's SQL), A3 (Axum, Diesel) and A2 (Axum, SeaORM), with R2 and Sre (his, unmodified) as
anchors, 3 rounds on 3 new pairs: run `bench-20261217-201317`, from commit `a5bb8a6`, 17 December 15:13 to 15:59 US
Eastern (45 minutes, about $0.99). Saturation only (METHODOLOGY.md, "Axum batch"). Every entry passed 42/42 in every
round. Its warm-ups ran.

| | Entry | Saturated req/s (32 VUs) | CPU µs per request | peak memory MiB | p99 (32 VUs) |
|---|---|--:|--:|--:|--:|
| A3 | Axum, Diesel | 22,888 | 41 | 27 | 3.4 ms |
| A1 | Axum, raw SQL (R2's SQL) | 16,960 | 56 | 23 | 3.9 ms |
| R2 | Laravel Rust, raw SQL | 9,597 | 104 | 68 | 6.3 ms |
| Sre | Symfony on ReactPHP, raw SQL (his, unmodified) | 9,382 | 105 | 67 | 4.5 ms |
| A2 | Axum, SeaORM | 8,929 | 109 | 20 | 5.2 ms |

1. **The anchors reproduce.** R2 and Sre are within 3% of each other in req/s (7% in the head-to-head batch).
   Per round, Sre uses 3.6%, 1.0% and 5.6% more CPU per request than R2. Both use about 6% to 11% more CPU per
   request than in the head-to-head batch, which ran on other pairs.
2. **With the same SQL, plain Axum uses 46% less CPU per request than Laravel Rust.** A1 uses 56 µs, R2 104 µs.
   Per round, R2 uses 1.81, 1.85 and 1.80 times A1's CPU. So Laravel Rust's framework and database layer cost
   48 µs per request, about half of R2's work. A1 serves 1.77 times R2's requests per second.
3. **Plain Axum uses about half of Sre's CPU per request.** A1 uses 47% less (56 against 105 µs), and A3 61% less
   (41 against 105 µs). A3 serves 2.44 times Sre's requests per second. On this workload, Rust without Laravel
   Rust's conventions is clearly faster than his fastest PHP entry.
4. **Diesel beats raw SQL here.** A3 uses 27% less CPU per request than A1: per round, A1 uses 1.40, 1.37 and 1.38
   times A3's CPU. A3 runs more queries (the feed is 2, one post is 3), but builds the JSON in Rust. A1 runs R2's
   SQL, which builds the JSON inside SQLite with `json_object()`. That costs more than Diesel and `serde_json`
   together (the local profile below).
5. **SeaORM loses all of Axum's gain.** A2 runs A3's queries and uses 2.7 times A3's CPU per request (2.73, 2.67 and
   2.68 per round). It is 4% above Sre and 5% above R2. The cause is sqlx's driver, under SeaORM: each connection
   runs on its own thread and gets each query over a channel, as in Laravel Rust's driver.
6. **The Axum entries use about a third of the memory.** 20 to 27 MiB at peak, against 67 to 68 MiB for R2 and Sre.

### Where the CPU goes (local profile, Axum)

The same `perf` method as the head-to-head profile, in one session for A1, A2, A3, R2 and Sre
(`results/axum/profile/summary.csv`). Shares of the work, not the CPU per request.

| Share of server CPU | A3 | A1 | R2 | Sre | A2 |
|---|--:|--:|--:|--:|--:|
| The language's own code | 16.8% | 7.5% | 16.7% | 55.4% | 20.9% |
| SQLite | 37.4% | 53.7% | 38.6% | 20.2% | 18.0% |
| of which compiling SQL again | 10.1% | 11.9% | 9.5% | 0% | 4.0% |
| Kernel (TCP, system calls) | 36.5% | 26.9% | 28.8% | 19.9% | 46.5% |
| libc (malloc, memcpy, locks) | 8.5% | 11.2% | 14.4% | 3.6% | 13.1% |
| System calls per request | 7.7 | 4.9 | 11.1 | 6.6 | 13.4 |
| `pread64` calls per request | 0.02 | 0.02 | 4.71 | 0.02 | 0.01 |
| `futex` calls per request | 0 | 0 | 1.61 | 0 | 5.28 |

7. **The Axum entries have the same re-prepare cost as R2.** A1 and A3 compile their reads again on every request
   (11.9% and 10.1%), for the cause in finding 6 of the head-to-head batch. They still use half of Sre's CPU.
8. **The page reads come from Laravel Rust's driver.** A1 runs R2's SQL on 1 connection and makes 0.02 `pread64`
   calls per request, against 4.71 for R2. This supports the likely cause in the head-to-head batch: Laravel Rust's
   pool of several connections. It doesn't confirm it.
9. **Thread handoffs cost the most in A2.** A2 makes 5.28 `futex` calls per request, and spends 46.5% of its CPU in
   the kernel. A1 and A3 call SQLite on the request's own thread, and make none.

### Limits of this batch

- **No score.** It ran no score search. The scores from 48,000 users up sit at a shared limit near 50,000 users, so
  the Axum entries' scores are probably not much higher than R2's. This is not measured.
- **A1 and A3 don't fill the server's CPU.** Their server CPU use is 92% to 94%, against 97% to 99% for the others.
  64 VUs don't raise their req/s, so more load doesn't help. Their CPU per request is not affected. The k6 box's
  CPU stays at 55% at most, below the 70% limit.
- **One build and setup per entry.** Each Axum entry is one straightforward version, with each library's defaults.
  A tuned SeaORM setup (for example 1 connection) may close part of its gap. This is not measured.

## Tables: the 3 scored rounds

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

## Tables: the Swoole batch

### The challenge score (users passing the 5-minute hold)

| Entry | Median | Min | Max | R1 | R2 | R3 | req/s at the score | server CPU at the score | peak memory MiB at the score |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | 50,250 | 48,750 | 50,250 | 50,250 | 48,750 | 50,250 | 4,690 | 60% | 548 |
| L2 Laravel tuned, raw SQL | 10,500 | 10,250 | 10,500 | 10,250 | 10,500 | 10,500 | 979 | 81% | 739 |
| L2sw Laravel on Octane Swoole, raw SQL | 11,500 | 11,250 | 11,750 | 11,750 | 11,250 | 11,500 | 1,075 | 81% | 315 |

### Saturated throughput (bench/sat.js, no think time, 90 s measured)

#### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | 8,416 | 8,352 | 8,420 | 8,416 | 8,420 | 8,352 | 3.4 | 6.6 | 7.6 | 0.00% |
| L2 Laravel tuned, raw SQL | 1,292 | 1,292 | 1,299 | 1,292 | 1,299 | 1,292 | 24.3 | 28.7 | 30.9 | 0.00% |
| L2sw Laravel on Octane Swoole, raw SQL | 1,457 | 1,449 | 1,465 | 1,449 | 1,465 | 1,457 | 20.1 | 31.2 | 40.4 | 0.41% |

#### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | 8,512 | 8,421 | 8,622 | 8,421 | 8,622 | 8,512 | 7.0 | 12.4 | 16.6 | 0.00% |
| L2 Laravel tuned, raw SQL | 1,281 | 1,280 | 1,292 | 1,292 | 1,281 | 1,280 | 49.1 | 54.8 | 57.9 | 0.00% |
| L2sw Laravel on Octane Swoole, raw SQL | 1,440 | 1,426 | 1,447 | 1,447 | 1,440 | 1,426 | 41.4 | 49.5 | 82.3 | 0.79% |

### CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | 116 | 115–116 | 96% | 72 | 72–73 |
| L2 Laravel tuned, raw SQL | 773 | 769–773 | 100% | 266 | 265–266 |
| L2sw Laravel on Octane Swoole, raw SQL | 679 | 676–682 | 99% | 316 | 315–316 |

### Latency at a fixed request rate (bench/rate.js, 2 minutes)

Rate per round (50% of the slowest entry's saturated req/s at 32 VUs): R1: 646 req/s, R2: 650 req/s, R3: 646 req/s

| Entry | p50 ms | p95 ms | p95 range | p99 ms | p99 range | errors | achieved req/s |
|---|--:|--:|--:|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | 0.3 | 0.4 | 0.4–0.4 | 5.0 | 3.0–7.3 | 0.00% | 646.0 |
| L2 Laravel tuned, raw SQL | 0.9 | 1.2 | 1.2–1.2 | 2.8 | 2.7–2.9 | 0.00% | 646.7 |
| L2sw Laravel on Octane Swoole, raw SQL | 0.7 | 2.0 | 1.9–2.8 | 23.8 | 19.8–32.3 | 0.02% | 646.3 |

### Score search steps (users: pass or FAIL)

| Entry | Round | Search steps | Score | Confirm runs |
|---|--:|--:|--:|--:|
| Ssw Symfony on Swoole, raw SQL (his) | R1 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |
| Ssw Symfony on Swoole, raw SQL (his) | R2 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 FAIL, 47,500 pass, 48,250 pass, 48,500 pass, 48,750 pass | 48,750 | 1 |
| Ssw Symfony on Swoole, raw SQL (his) | R3 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |
| L2 Laravel tuned, raw SQL | R1 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 FAIL, 10,500 pass, 10,750 FAIL | 10,250 | 2 |
| L2 Laravel tuned, raw SQL | R2 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 FAIL, 10,500 pass, 10,750 FAIL | 10,500 | 1 |
| L2 Laravel tuned, raw SQL | R3 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 FAIL, 10,500 pass, 10,750 FAIL | 10,500 | 1 |
| L2sw Laravel on Octane Swoole, raw SQL | R1 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 pass, 11,750 pass, 12,000 FAIL | 11,750 | 1 |
| L2sw Laravel on Octane Swoole, raw SQL | R2 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 pass, 11,750 FAIL, 11,500 FAIL | 11,250 | 1 |
| L2sw Laravel on Octane Swoole, raw SQL | R3 | 5,000 pass, 10,000 pass, 20,000 FAIL, 15,000 FAIL, 12,500 FAIL, 11,250 pass, 11,750 FAIL, 11,500 pass | 11,500 | 1 |

### Validity checks

- Highest mean k6-box CPU in any run: 34.6% (step-Ssw-64000u). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): none.
- Failed or excluded runs: none.

## Tables: the ReactPHP batch

### The challenge score (users passing the 5-minute hold)

| Entry | Median | Min | Max | R1 | R2 | R3 | req/s at the score | server CPU at the score | peak memory MiB at the score |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 34,250 | 33,500 | 38,000 | 33,500 | 38,000 | 34,250 | 3,186 | 86% | 1,788 |
| Ssw Symfony on Swoole, raw SQL (his) | 49,750 | 49,750 | 50,250 | 49,750 | 50,250 | 49,750 | 4,647 | 62% | 545 |
| Sre Symfony on ReactPHP, raw SQL (his) | 51,250 | 50,250 | 51,250 | 51,250 | 51,250 | 50,250 | 4,784 | 55% | 1,054 |

### Saturated throughput (bench/sat.js, no think time, 90 s measured)

#### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 5,166 | 4,994 | 5,695 | 4,994 | 5,695 | 5,166 | 5.8 | 9.7 | 12.0 | 0.00% |
| Ssw Symfony on Swoole, raw SQL (his) | 8,068 | 7,880 | 8,431 | 8,068 | 8,431 | 7,880 | 3.6 | 6.9 | 8.2 | 0.00% |
| Sre Symfony on ReactPHP, raw SQL (his) | 9,026 | 8,980 | 9,851 | 9,026 | 9,851 | 8,980 | 3.4 | 4.0 | 5.0 | 0.00% |

#### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 5,156 | 5,102 | 5,798 | 5,102 | 5,798 | 5,156 | 11.9 | 16.9 | 19.6 | 0.00% |
| Ssw Symfony on Swoole, raw SQL (his) | 7,710 | 7,603 | 8,418 | 7,603 | 8,418 | 7,710 | 7.8 | 9.6 | 16.7 | 0.00% |
| Sre Symfony on ReactPHP, raw SQL (his) | 9,294 | 8,823 | 9,752 | 9,294 | 9,752 | 8,823 | 6.5 | 7.6 | 15.6 | 0.00% |

### CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 193 | 175–200 | 99% | 91 | 89–91 |
| Ssw Symfony on Swoole, raw SQL (his) | 121 | 115–124 | 97% | 68 | 68–69 |
| Sre Symfony on ReactPHP, raw SQL (his) | 108 | 99–109 | 97% | 73 | 72–73 |

### Latency at a fixed request rate (bench/rate.js, 2 minutes)

Rate per round (50% of the slowest entry's saturated req/s at 32 VUs): R1: 2,497 req/s, R2: 2,848 req/s, R3: 2,583 req/s

| Entry | p50 ms | p95 ms | p95 range | p99 ms | p99 range | errors | achieved req/s |
|---|--:|--:|--:|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | 0.6 | 1.8 | 1.8–1.9 | 4.3 | 4.2–4.6 | 0.00% | 2,582.3 |
| Ssw Symfony on Swoole, raw SQL (his) | 0.3 | 0.5 | 0.5–0.6 | 15.8 | 14.3–16.2 | 0.00% | 2,574.6 |
| Sre Symfony on ReactPHP, raw SQL (his) | 0.2 | 0.5 | 0.5–0.5 | 9.3 | 7.8–11.1 | 0.00% | 2,576.1 |

### Score search steps (users: pass or FAIL)

| Entry | Round | Search steps | Score | Confirm runs |
|---|--:|--:|--:|--:|
| S1 Symfony, raw SQL (his) | R1 | 20,000 pass, 40,000 error, 30,000 pass, 35,000 FAIL, 32,500 pass, 33,750 FAIL, 33,000 pass, 33,250 pass, 33,500 pass | 33,500 | 1 |
| S1 Symfony, raw SQL (his) | R2 | 20,000 pass, 40,000 error, 30,000 pass, 35,000 pass, 37,500 pass, 38,750 FAIL, 38,000 pass, 38,250 FAIL | 38,000 | 1 |
| S1 Symfony, raw SQL (his) | R3 | 20,000 pass, 40,000 error, 30,000 pass, 35,000 FAIL, 32,500 pass, 33,750 pass, 34,250 pass, 34,500 FAIL | 34,250 | 1 |
| Ssw Symfony on Swoole, raw SQL (his) | R1 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 FAIL | 49,750 | 1 |
| Ssw Symfony on Swoole, raw SQL (his) | R2 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |
| Ssw Symfony on Swoole, raw SQL (his) | R3 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 FAIL | 49,750 | 1 |
| Sre Symfony on ReactPHP, raw SQL (his) | R1 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 pass, 51,250 pass, 51,500 FAIL | 51,250 | 1 |
| Sre Symfony on ReactPHP, raw SQL (his) | R2 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 pass, 51,250 pass, 51,500 FAIL | 51,250 | 1 |
| Sre Symfony on ReactPHP, raw SQL (his) | R3 | 40,000 pass, 64,000 FAIL, 52,000 FAIL, 46,000 pass, 49,000 pass, 50,500 FAIL, 49,750 pass, 50,000 pass, 50,250 pass | 50,250 | 1 |

### Validity checks

- Highest mean k6-box CPU in any run: 33.7% (step-Ssw-64000u). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): S1 score spread 13%; S1 sat32 spread 14%.
- Failed or excluded runs: 
  - round-1 `step-S1-40000u`: server ('cg',): rc=2
  - round-2 `step-S1-40000u`: server ('cg',): rc=2
  - round-3 `step-S1-40000u`: server ('cg',): rc=2

## Tables: the head-to-head batch


### Saturated throughput (bench/sat.js, no think time, 90 s measured)

#### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,911 | 9,622 | 9,948 | 9,948 | 9,911 | 9,622 | 3.1 | 3.6 | 4.3 | 0.00% |
| R1 Laravel Rust, ORM (his) | 8,638 | 8,089 | 8,639 | 8,639 | 8,638 | 8,089 | 3.5 | 5.7 | 6.6 | 0.00% |
| R2 Laravel Rust, raw SQL | 10,616 | 9,989 | 10,845 | 10,845 | 10,616 | 9,989 | 2.9 | 4.1 | 5.0 | 0.00% |

#### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,994 | 9,566 | 10,184 | 9,994 | 10,184 | 9,566 | 6.1 | 6.9 | 16.5 | 0.00% |
| R1 Laravel Rust, ORM (his) | 8,436 | 7,867 | 8,538 | 8,436 | 8,538 | 7,867 | 7.4 | 11.2 | 13.0 | 0.00% |
| R2 Laravel Rust, raw SQL | 10,688 | 9,908 | 10,736 | 10,688 | 10,736 | 9,908 | 5.8 | 7.6 | 8.7 | 0.00% |

### CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 99 | 97–102 | 97% | 68 | 68–68 |
| R1 Laravel Rust, ORM (his) | 116 | 116–123 | 99% | 47 | 46–48 |
| R2 Laravel Rust, raw SQL | 94 | 92–100 | 99% | 58 | 51–64 |

### Validity checks

- Highest mean k6-box CPU in any run: 25.7% (sat-R2-64vu). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): none.
- Failed or excluded runs: none.

## Tables: the Axum batch


### Saturated throughput (bench/sat.js, no think time, 90 s measured)

#### 32 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,382 | 9,186 | 9,594 | 9,186 | 9,382 | 9,594 | 3.3 | 3.8 | 4.5 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,597 | 9,578 | 10,288 | 9,597 | 9,578 | 10,288 | 3.2 | 4.5 | 6.3 | 0.00% |
| A1 Axum, raw SQL | 16,960 | 16,689 | 17,662 | 16,689 | 16,960 | 17,662 | 1.8 | 2.0 | 3.9 | 0.00% |
| A2 Axum, SeaORM | 8,929 | 8,716 | 9,293 | 8,716 | 8,929 | 9,293 | 3.2 | 4.4 | 5.2 | 0.00% |
| A3 Axum, Diesel | 22,888 | 22,880 | 23,917 | 22,888 | 22,880 | 23,917 | 1.2 | 1.6 | 3.4 | 0.00% |

#### 64 VUs

| Entry | req/s median | min | max | R1 | R2 | R3 | p50 ms | p95 ms | p99 ms | errors |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 9,219 | 8,962 | 9,748 | 8,962 | 9,219 | 9,748 | 6.7 | 7.6 | 16.9 | 0.00% |
| R2 Laravel Rust, raw SQL | 9,676 | 9,410 | 10,196 | 9,410 | 9,676 | 10,196 | 6.5 | 8.3 | 10.4 | 0.00% |
| A1 Axum, raw SQL | 16,817 | 16,481 | 17,708 | 16,481 | 16,817 | 17,708 | 3.5 | 4.0 | 17.7 | 0.00% |
| A2 Axum, SeaORM | 8,808 | 8,602 | 9,066 | 8,602 | 8,808 | 9,066 | 6.3 | 9.0 | 20.1 | 0.00% |
| A3 Axum, Diesel | 22,492 | 22,075 | 23,542 | 22,075 | 22,492 | 23,542 | 2.6 | 3.1 | 16.5 | 0.00% |

### CPU per request and peak memory (32-VU saturation run)

| Entry | CPU µs/request (median) | range | server CPU use | peak memory MiB (median) | range |
|---|--:|--:|--:|--:|--:|
| Sre Symfony on ReactPHP, raw SQL (his) | 105 | 102–107 | 97% | 67 | 67–67 |
| R2 Laravel Rust, raw SQL | 104 | 97–104 | 99% | 68 | 55–68 |
| A1 Axum, raw SQL | 56 | 54–57 | 94% | 23 | 23–24 |
| A2 Axum, SeaORM | 109 | 105–112 | 97% | 20 | 20–21 |
| A3 Axum, Diesel | 41 | 39–41 | 92% | 27 | 27–28 |

### Validity checks

- Highest mean k6-box CPU in any run: 54.7% (sat-A3-64vu). Runs above 70% are invalid: none.
- Runs whose server wasn't idle (< 2% CPU) before the measurement: none.
- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): none.
- Failed or excluded runs: none.
