# Methodology: Symfony, Laravel PHP and Laravel Rust, like for like

Pre-registered: this file is committed and pushed before the first scored run. Any change after the first scored run
goes in [Deviations](#deviations), dated, with its reason, and the affected runs are redone for every entry.

**The results are reported as measured, whatever they show.** Every scored run is kept. Failed, aborted or invalid
runs are listed with the reason.

## Why

Loïc Faugeron's post ["Symfony PHP faster than Laravel Rust"](https://gnugat.github.io/2026/12/16/symfony-php-faster-than-laravel-rust.html)
compares his entries in this challenge. His Symfony entry (`php-symfony-gnugat`) reads with hand-written SQL and has
SQLite write the response JSON. His Laravel PHP (`php-laravel-gnugat`) and Laravel Rust (`rust-laravel-gnugat`) ports
go through their ORMs. His Symfony entry also gets php.ini, preload and JIT tuning that his Laravel PHP entry doesn't.

This benchmark changes one variable at a time: the same frameworks with and without an ORM, and Laravel PHP with
Symfony's tuning, all on the same hardware.

## The matrix

Upstream: `arjaythedev/twelve-dollar-server-challenge` at `7d06dcc9c4bba30ad3f84ab8bfeda9012640c2a0`. His entries
are run unmodified from that commit.

| ID | Folder (`submissions/`) | Framework | Data layer | Source |
|---|---|---|---|---|
| S1 | `php-symfony-gnugat` | Symfony 8.2, FrankenPHP worker | his raw SQL, SQLite writes the JSON | his, **unmodified** |
| S2 | `php-symfony-orm-therecluse26` | same | Doctrine ORM | S1, data layer only |
| L0 | `php-laravel-gnugat` | Laravel 13, Octane on FrankenPHP | Eloquent | his, **unmodified** (reference) |
| L1 | `php-laravel-eloquent-therecluse26` | same | Eloquent | L0 tuned like S1 |
| L2 | `php-laravel-rawsql-therecluse26` | same | raw SQL, S1's statements | L1, data layer only |
| R1 | `rust-laravel-gnugat` | Laravel Rust 0.3 | Laravel Rust ORM | his, **unmodified** |
| R2 | `rust-laravel-rawsql-therecluse26` | same | raw SQL, S1's statements | R1, data layer only |

Not run: his ReactPHP and Swoole Symfony entries, and Octane on Swoole. They are out of scope for this run (time and
budget). The write-up says so, since his headline number (2,946 req/s) is the ReactPHP entry.

### Raw variant (S1, L2, R2)

S1's statements, byte for byte where the driver allows (`POST_SQL` is the `json_object(...)` subquery of S1's
`src/Repository/PostRepository.php`):

| Endpoint | Statements |
|---|---|
| `GET /feed` | `SELECT json_object('posts', json_group_array(json(post) ORDER BY created_at DESC, id DESC)) FROM (<POST_SQL> ORDER BY p.created_at DESC, p.id DESC LIMIT ?)`, returned as the body |
| `GET /posts/:id` | `SELECT json_object('post', json(post)) FROM (<POST_SQL> WHERE p.id = ?)`, returned as the body |
| `POST /posts` | `INSERT INTO posts (user_id, body) VALUES (?, ?) RETURNING id, created_at`, response from the framework's JSON encoder |
| `POST /posts/:id/like` | `INSERT INTO likes (user_id, post_id) SELECT ?, id FROM posts WHERE id = ? ON CONFLICT DO NOTHING`, then `SELECT 1 FROM posts WHERE id = ?` only when no row was inserted |

### ORM variant (S2, L1, R1)

The framework's ORM, idiomatically, with no N+1:

- Reads hydrate models with the author eager-loaded and the like count aggregated in SQL. Eloquent:
  `Post::with('user')->withCount('likes')` (L0's code). Laravel Rust: `.with(Post::user).with_count(Post::likes)`
  (R1's code). Doctrine: a fetch join on the author and a `COUNT` subselect in DQL (Doctrine has no `withCount`).
  Models are mapped to the framework's normal output (API resource, serde struct, JsonStreamer DTO).
- `POST /posts` goes through the ORM: Eloquent `create`, Laravel Rust `create!`, Doctrine `persist` + `flush`.
- `POST /posts/:id/like` finds the post through the ORM (404 if missing), then inserts the like with an
  insert-or-ignore through the query layer.
- Differences inherent to an ORM are allowed and documented, never "fixed" for one side. Known in advance: L0/L1 and
  R1 read one post with 3 queries (find, load the user, load the count), S2 with 1 (DQL with a join and a subselect),
  because that is each ORM's idiomatic call; Doctrine's `flush()` wraps the INSERT in a transaction.

### What each new entry changes

- **S2** = S1 plus `doctrine/orm` (`composer require`, pinned in `composer.lock`) and `phpstan/phpdoc-parser` (TypeInfo
  needs it to read `list<PostView>` when JsonStreamer generates the feed's writer at cache warmup), the entities from
  his history (PR #136, commit `48e3783`, `src/Entity/`), the ORM mapping in `config/packages/doctrine.yaml` from the
  same commit, the repositories, and the 4 data calls in `PostController`. Everything else is S1's, unchanged:
  `CreatePostPayload::fromRequest()`, JsonStreamer, the firewall on `POST /posts` only, persistent connections, the
  statement-reuse and pragma middlewares, the Caddyfile, `php.d`, the worker settings. His `local-bench/` tooling is not
  copied.
- **L1** = L0 with S1's setup:
  - S1's FrankenPHP 1.13.5 release binary (PHP 8.5.12), cosign and Composer releases, cosign-verified as S1.
  - S1's `php.d/symfony.prod.ini`, value for value, with a Laravel preload file (Laravel has no container preload
    list: `preload.php` loads the request-path packages' classes from Composer's class map).
  - `composer install --no-dev --classmap-authoritative`, plus `config:cache`, `route:cache`, `event:cache`.
  - Octane on FrankenPHP with 2 workers (FrankenPHP's default on 1 CPU, as S1), restarted every 500 requests (as S1's
    symfony/runtime runner), and a Caddyfile equal to S1's (`rewrite` + `php`, no `try_files`, no compression, no
    access log, admin off) passed to Octane with `--caddyfile`.
  - Persistent PDO connections and S1's pragmas only (`synchronous=NORMAL`, `busy_timeout=5000`; no
    `foreign_keys=ON`, which L0 sets and S1 doesn't).
  - A prepared-statement pool equal to S1's DBAL middleware (same rules and limits).
  - S1's hand-written input check (no validator).
  - Unchanged from L0: the routes, the API-only middleware stack (no session, cookies, CSRF or views; `auth:jwt` only
    on the two POST routes), the JWT guard, the error rendering, Eloquent and the API resources, logging at `warning`
    to stderr, `APP_ENV=production`, `APP_DEBUG=false`.
- **L2** = L1 with the models and resources removed and S1's statements in two repository classes.
- **R2** = R1 with the models removed and the handlers using `db::query!` with S1's statements, built with the pinned
  Rust 1.99.1. Router, guard, validation, error responder, pool, pragmas, release profile and
  `SERVER_MAX_CONNECTIONS=0` are R1's.

### Equivalence audit (before scoring, in every round)

Each round starts with an audit of every entry: one request of each kind, and the SQL each one sends. PHP entries are
audited from a copy with one extra file, a SQL logger (`bench/audit/`): a DBAL driver middleware for Symfony, a
`DB::listen` provider for Laravel. The data-access code is untouched, so the SQL is the same as in the scored runs.
FrankenPHP's binary links SQLite statically and is stripped, so it can't be traced from outside. Rust entries are traced
unmodified, with bpftrace uprobes on `sqlite3_prepare_v3` and `sqlite3_step`. The audit also records each stack's
versions, its SQLite version, its thread or worker counts, and for PHP the php.ini in effect (`phpinfo()` and OPcache
status from the same binary, SAPI and ini folder).

Raw variants must match S1 exactly. ORM variants must show eager loading and no N+1. An entry that differs from its
definition is fixed before any scored run.

## Hardware

- **Server**: AWS `c7i.large` launched with `CoreCount=1, ThreadsPerCore=1`: exactly 1 vCPU, not burstable. Ubuntu
  24.04 x86_64 (Canonical's current AMI), gp3 root volume, 2 GiB limit for the app (below).
- **Load generator**: `m6a.2xlarge` (8 vCPU, 32 GB: k6 needs about 250 KB per user, and an entry may reach 60,000
  users), in the same availability zone and cluster placement group as its server. The zones are tried in the order
  `us-east-1a`, `b`, `d`, `c`, `f` until both instances of a pair launch. k6 v2.4.0 (release tarball, sha256
  `5a5ecf23529ccf93135bc7e5b0c1cd5126ecf5f2672e22eed1556a0ab74abb87`). The k6 box gets 2 extra private IPs, and k6
  spreads its users over 3 source IPs (`--local-ips`), so no run runs out of ports. Kernel settings are changed only on
  the k6 box (`ip_local_port_range`, file limits).
- **Both instances are on-demand**, so no run is interrupted. Spot was tried first: it had no `c7i.large` capacity,
  and AWS reclaimed the spot k6 box (`m7i.2xlarge`) 19 minutes into a pilot. AWS's spot placement scores for
  8-vCPU, 32-GB types were 3 or less out of 10 in us-east-1, us-east-2 and us-west-2 that day. `m6a.2xlarge` is the
  cheapest on-demand x86 type with 8 vCPUs and 32 GB. The k6 box is the same for every entry, and its CPU use is
  checked in every run (below). An instance that stops mid-round aborts the round. It's listed, and the round is
  redone on a new pair.
- **One pair of instances per round**: the 3 rounds run in parallel, each on its own pair and placement group. Within a
  round, every entry runs on the same pair. Instance ids, AMI, kernel and `lscpu` are recorded per pair.
- No T-family instances. Absolute numbers are higher than on the challenge's DigitalOcean droplet (a c7i core is
  faster). The comparison is between entries on identical hardware.

Each entry runs as a transient systemd service (`systemd-run`), as the unprivileged user `bench`, with
`MemoryMax=2G`, `MemorySwapMax=0`, `LimitNOFILE=65535` and `AmbientCapabilities=CAP_NET_BIND_SERVICE`, serving
`0.0.0.0:80` directly (no Nginx), with `JWT_SECRET=twelve-dollar-challenge` and `SQLITE_PATH` on a fresh copy of the
seed. Nothing else on the server is tuned (challenge rule 11).

## Procedure

### Setup of each pair

1. Every entry's `install.sh` runs once as root. Entries with different FrankenPHP releases (L0 ships 1.13.6, the
   others 1.13.5) install to the same paths, so after each `install.sh` the installed files are saved, and they are
   restored before every run of that entry: each entry always runs on the toolchain its own `install.sh` installs.
2. Every entry's `build.sh` runs as `bench`.
3. `seed/make-seed.sh` builds `seed/feed.db`. Its content check must print OK.
4. Every entry must pass `test/test.sh` 42/42 on the server. An entry that fails isn't scored, and the failure is
   reported.
5. The equivalence audit.

### Before each run

Stop the previous service, drop the page cache, copy a fresh `seed/feed.db` (sha256 checked against the setup's),
restore the entry's toolchain, start the entry, wait for `/health` (at most 60 s), then check that the server is idle
(under 2% CPU for 10 s). Every measured run starts on a fresh process and a fresh database.

### Measurements

Concurrency numbers are k6 virtual users (VUs).

1. **Worker sweep** (PHP entries S1, S2, L1, L2): saturation (below) at 32 VUs, 20 s warm-up, 60 s measured, with 1,
   2 and 4 FrankenPHP workers. S1 and S2 get `num N` in their Caddyfile's `worker` block, from a copy made for the
   sweep. L1 and L2 read `WORKERS`. The best setting is the one with the most requests per second. A setting within 2%
   of 2 workers (the default) counts as a tie, and the tie goes to 2. Each round uses its own sweep's best setting.
   S1 is scored at its shipped setting (FrankenPHP's default, 2 workers) and, when its best setting differs, also as
   S1\* at its best. L0 runs only at its shipped setting (4 workers). R1 and R2 keep their single process and Tokio's
   defaults.
2. **Saturated throughput**: `bench/sat.js` (the same request mix as `bench/load.js`, no think time) at 32 and 64
   VUs, each on a fresh start, 20 s warm-up then 90 s measured. Reported: req/s, p50/p95/p99, error rate.
3. **Latency at a fixed rate**: `bench/rate.js` (the same mix, `constant-arrival-rate`), 20 s warm-up then 2 minutes,
   at the same request rate for every entry of the round: 50% of the slowest entry's saturated req/s at 32 VUs in
   that round. Reported: p50/p95/p99, error rate.
4. **CPU per request and peak memory**: the service's cgroup `cpu.stat` `usage_usec`, read before and after the
   measured part of the 32-VU saturation run, divided by the requests k6 completed in it. Peak memory: the cgroup's
   `memory.peak` at the end of that run.
5. **The challenge score** (README's procedure), with `bench/load.js` unchanged and its own pass rule (p95 < 500 ms,
   p99 < 1 s, errors < 1%, k6's exit code):
   - Search: steps of `RAMP_UP=30s DURATION=60s`, each on a fresh start. The steps follow the README's sequence:
     2,500 users, doubling until a step fails, then bisecting to within 250 users (midpoints rounded down to a
     multiple of 250). Shortcut: the doubling starts at the largest 2,500 × 2^k at or below half of the
     throughput-based estimate (the entry's saturated req/s at 32 VUs ÷ 0.098, since `load.js` sends about 0.098
     req/s per user). The steps it skips are ones the entry passes at half its capacity. If a skipped-to first step
     fails, the search falls back to the full sequence from 2,500.
   - Confirm: on a fresh start, the README's warm-up (1,000 users for 2 minutes, not scored), then `bench/load.js` with
     its defaults (60 s ramp, 5-minute hold) at the search's result. On a fail, step down 2.5% of the search's result
     (rounded down to a multiple of 250, at least 250 users) and confirm again, for at most 5 confirm runs.
   - Every step and confirm run also records the server's CPU use (cgroup `usage_usec` over the run) and peak memory,
     to show what limits each entry at its score.
   - **The score is the most users that pass the 5-minute hold.** The harness can't go past 64,000 users (port and file
     limits): an entry that passes 64,000 is reported as "≥ 64,000".
   - Users are what the challenge scores. `load.js` sends about 0.098 req/s per user for every entry, so req/s is
     reported only as a check.

Every k6 run also records the k6 box's CPU use (from `/proc/stat`, every second). **A run where the k6 box averages
over 70% CPU is invalid** (the generator could be the bottleneck): it's listed and redone on a larger k6 instance.

### Order and repetitions

3 rounds. In each round the order of entries is random within each phase (sweep, saturation, fixed rate, score), from
a seed recorded in the round's results (`round-N`, Python's `random.Random`). Phases run in that order, because the
fixed rate needs the round's saturation results.

The result per entry and metric is **the median of the 3 rounds**, with min and max. If an entry's 3 rounds disagree
by more than 10% (max − min over the median) on its score or on its saturated req/s at 32 VUs, 2 more rounds of the
whole matrix are run, and the result is the median of 5, as long as the budget allows it (AWS spend is capped at
$10 for the whole benchmark, pilots included). If it doesn't, the 3 rounds and their spread are reported as is.

## Outputs

- `RESULTS.md`: the tables per metric and round, medians, the equivalence audit, versions.
- `results/round-N/`: every k6 summary (JSON and text), server logs, cgroup readings, k6 CPU samples, `lscpu`,
  instance metadata, audit logs, `phpinfo()` per PHP entry, and the order seed.
- `bench/aws/run-all.sh`: provisions the instances with the AWS CLI, runs everything, copies the results back and
  terminates the instances (a `trap` terminates them on any exit; each instance also shuts itself down, and is then
  terminated, after a fixed time limit).

## Limitations known in advance

- AWS `c7i.large` with 1 vCPU, not the DigitalOcean droplet: faster per core, different network.
- SQLite versions differ by stack: FrankenPHP's binary links its own SQLite, rusqlite bundles another. Each is that
  stack's real setup, so it's recorded, not changed.
- The search steps are shorter (60 s hold) than the README's 5-minute runs, and the doubling may start above 2,500.
  The score itself always needs a 5-minute hold to pass.
- The L1/L2 preload list is broader than S1's (all request-path packages vs the container's classes), because Laravel
  writes no list.

## Swoole batch (added 2026-12-16, before it ran)

Added while the 3 scored rounds ran, after a question about the PHP server: in `php-symfony-swoole-gnugat`'s results,
Symfony on Swoole serves more users than on FrankenPHP, and the scored matrix tests Laravel only on FrankenPHP. This
section is committed before the batch runs. The main rounds' plan above is unchanged.

- **Entries** (`bench/entries-swoole.conf`):
  - L2: `php-laravel-rawsql-therecluse26`, as in the main rounds, at its shipped 2 workers. The anchor.
  - Ssw: `php-symfony-swoole-gnugat`, unmodified.
  - L2sw: `php-laravel-rawsql-swoole-therecluse26`, L2 with only its server changed: Octane on Swoole, with Ssw's
    `install.sh` byte for byte (PHP 8.5 from the PPA, Swoole 6.3.1) and Ssw's Swoole settings (base mode, 1 worker,
    no task workers, coroutines off, a 4,096 backlog, no worker restarts). It passes `test/test.sh` 42/42.
- **What it shows**: L2 → L2sw, what the server is worth for Laravel; Ssw → L2sw, the framework on the same server
  with the same SQL. Both comparisons are within the batch, on the same pairs. Across batches, only the anchor L2
  ties the batch to the main rounds.
- **Plan**: the main rounds' plan, without the worker sweep (L2 runs at 2 workers, the Swoole entries at 1): tests,
  audit, saturation, fixed rate, score. 3 rounds in parallel, one pair each, on the same instance types.
  `run-all.sh` with `ENTRIES=entries-swoole.conf BATCH=swoole`. Results in `results/swoole/round-N/`.
- **Budget**: about 2.7 hours a round, so 3 × 2.7 h × $0.435 ≈ $3.50, capped at $4 (`CAP_USD=4`). The user raised
  the total budget slightly for it, to about $12.
- **The audit** reads Ssw's and L2sw's PHP settings with PHP's built-in server (`php -S`) and the entry's ini folder,
  since they don't run on FrankenPHP.

## ReactPHP batch (added 2026-12-16, before it ran)

Added after the Swoole batch, at the user's request: his ReactPHP entry is the challenge's highest-scoring PHP entry
(30,000 users on the droplet) and the one his post's headline quotes, and the plan above left it out. This section is
committed before the batch runs.

- **Entries** (`bench/entries-react.conf`):
  - Sre: `php-symfony-reactphp-gnugat`, unmodified. It passes `test/test.sh` 42/42.
  - Ssw: `php-symfony-swoole-gnugat`, unmodified, as in the Swoole batch.
  - S1: `php-symfony-gnugat`, unmodified, at its shipped setting (2 workers), as in the main rounds.
- **What it shows**: Sre against Ssw and S1, the same Symfony application on its 3 servers, on the same pairs. Ssw ties
  the batch to the Swoole batch, S1 to the main rounds.
- **Plan**: the Swoole batch's (no worker sweep): tests, audit, saturation, fixed rate, score. 3 rounds in parallel,
  one pair each. `run-all.sh` with `ENTRIES=entries-react.conf BATCH=react`. Results in `results/react/round-N/`.
- **Harness**: a `symfony-react` kind, run as the Swoole kinds are (the PPA's PHP, Composer saved between installs).
- **Budget**: about 2 hours a round, so 3 × 2 h × $0.435 ≈ $2.60, capped at $3.50 (`CAP_USD=3.5`). Spent before it:
  about $10.13 (pilots $1.01, main rounds $5.80, the stopped Swoole run $0.74, the Swoole batch $2.58). The user
  raised the total budget for it.
- **Known limit**: Ssw, R1 and R2 stop near 50,000 users with CPU to spare. The servers' kernel counters show the
  listen queue overflowing (about 200,000 times a round) and about 13,000 SYN retransmissions a round. Scores near
  that limit may not rank entries; their saturated req/s and CPU per request still do.

## Head-to-head batch (added 2026-12-17, before it ran)

Added at the user's request, to test the result that his ReactPHP entry (Sre) uses less CPU per request than his
Laravel Rust entry (R1). Sre ran in the ReactPHP batch, and R1 and R2 in the main rounds, so on different pairs. The
batches' anchor entries agree within 5%. That is close to Sre's 7% gap to R2, so the comparison needs the same pairs.
This section is committed before the batch runs.

- **Entries** (`bench/entries-h2h.conf`): R1 (`rust-laravel-gnugat`, unmodified), R2
  (`rust-laravel-rawsql-therecluse26`, as in the main rounds) and Sre (`php-symfony-reactphp-gnugat`, unmodified).
- **What it shows**: their saturated req/s and CPU per request on the same pairs. The question it answers: which of
  the 3 uses the least CPU per request, and by how much.
- **Plan**: tests, audit and saturation (32 and 64 VUs), as in the other batches. No fixed-rate runs and no score
  search (`SKIP=rate,score`): the 3 entries' scores sit at the shared limit near 50,000 users and don't rank them
  (see the ReactPHP batch's known limit). 3 rounds in parallel, one pair each. `run-all.sh` with
  `ENTRIES=entries-h2h.conf BATCH=h2h SKIP=rate,score`. Results in `results/h2h/round-N/`.
- **Budget**: about 40 minutes (setup with 2 Rust builds about 20, saturation about 14), so 40/60 h × $1.305/h ≈
  $0.87. Capped at $1.08 (`CAP_USD=1.08`), the rest of the budget; each instance also stops after 1 hour
  (`MAX_HOURS=1`). Spent before it: about $12.52.
- **Not a score**: this batch gives no challenge score. The scores stay those of the earlier batches.

## Axum batch (added 2026-12-17, before it ran)

Added at the user's request. The head-to-head batch and the profile showed that Laravel Rust's own costs decide its
gap to Sre: R1's ORM, SQL compiled again on every request, and a driver that runs each connection on its own thread.
This batch measures Rust web code without Laravel Rust's conventions: plain Axum, with raw SQL and with 2 Rust ORMs.
This section is committed before the batch runs.

- **New entries** (all 3 pass `test/test.sh` 42/42 locally; same Rust 1.99.1, release profile, Axum 0.8.9, hyper
  1.13.1, tokio 1.54.1, jsonwebtoken 10.4.0 and bundled SQLite, libsqlite3-sys 0.40.0, as R2):
  - **A1** (`rust-axum-rawsql-therecluse26`): Axum with rusqlite and R2's SQL, statement for statement. Each runtime
    thread has its own connection and calls SQLite directly (1 worker thread, so 1 connection, on 1 vCPU). Compiled
    statements are reused. A1 against R2: Laravel Rust's framework and database layer, with the same SQL.
  - **A3** (`rust-axum-diesel-therecluse26`): A1 with Diesel 2.4.1, and the same queries as R1's models: the feed is
    20 posts with a like-count subquery, then their authors with `IN`; one post is 3 queries; a like finds the post,
    then inserts or ignores. A1's connection handling, so A3 against A1 is the ORM only.
  - **A2** (`rust-axum-seaorm-therecluse26`): A3's queries with SeaORM 2.0.4 on sqlx 0.9.1, with SeaORM's defaults:
    its pool, where each connection runs on its own thread and gets each query over a channel, and sqlx's
    statement cache. Only its statement log is off. A2 against A3: an async ORM against a typed ORM without async.
  - The 3 share `src/api.rs`: R2's JWT check, id and body rules, and error bodies. No other tuning: tokio's default
    runtime, Axum's default server, no group commit.
- **Anchors**: R2 (as in the main rounds) and Sre (unmodified), which tie this batch to the head-to-head batch.
- **What it shows**: saturated req/s and CPU per request on the same pairs. The questions: how much less CPU per
  request plain Axum uses than Laravel Rust with the same SQL (A1 against R2), what each ORM costs (A3 and A2
  against A1), and where Sre falls among them.
- **Plan**: the head-to-head batch's. Tests, audit (it records every SQL statement each entry sends) and saturation
  (32 and 64 VUs). No fixed-rate runs and no score search (`SKIP=rate,score`). 3 rounds in parallel, one pair each.
  `run-all.sh` with `ENTRIES=entries-axum.conf BATCH=axum SKIP=rate,score`. Results in `results/axum/round-N/`.
- **Budget**: the head-to-head batch cost $0.99 for 3 entries, so about $0.33 per entry: 5 × $0.33 ≈ $1.65. Capped
  at $2.00 (`CAP_USD=2.00`); each instance also stops after 1.5 hours (`MAX_HOURS=1.5`). Spent before it: about
  $13.51.
- **Local profile first**: the head-to-head profile (`bench/profile/`) of A1, A2, A3, R2, R1 and Sre, in one
  session on the same laptop, with output in `results/axum/profile/`. As before, its shares of work are what it
  measures. Its CPU per request varies with the laptop's clock.
- **Not a score**: this batch gives no challenge score.
- **Found in the local profile, before the batch ran**: A1 compiles its 2 read statements again on every request,
  as R2 does (about 12% and 10% of their CPU), although both keep them in rusqlite's statement cache. SQLite 3.54.1
  marks a statement for re-preparing when a bound integer may change its plan (`LIMIT ?1`; `p.id = ?1` with a join),
  and rusqlite's cache calls `sqlite3_clear_bindings`, which expires every marked statement
  (`bench/profile/reprepare/`). STAT4 is not the cause: A1 and R2 built without it (`A1-nostat4`, `R2-nostat4` in
  `results/axum/profile/`) compile as much. The batch runs A1 as planned, with this cost. It is one of the
  costs that A1 and R2 share, and Sre doesn't pay.

## Pilots (before the scored rounds, not scored)

Three pilot runs (shorter durations, S1, L1 and R2 measured; every entry tested and audited) tested the harness on
AWS before any scored run. They changed the plan above, before it was committed:

- The k6 box moved from spot to on-demand `m6a.2xlarge`: AWS reclaimed the spot k6 box 19 minutes into a pilot.
- The confirm step-down was 250 users. In the pilot, S1's search result was 31,250 users, and the confirm runs
  failed at 31,250, 31,000, 30,750 and 30,500 users before passing at 30,250, its 5th and last try. Near its limit,
  1% more users moved S1's p95 by more than 100 ms, so a fixed 250-user step (0.8% of S1's result) could leave an
  entry with no score. The step-down became 2.5% of the result.
- 16-VU saturation was dropped (every entry was already saturated at 16 VUs, at 99% server CPU), and the warm-ups and
  measured parts were shortened (sweep 90 s → 60 s, saturation 2 min → 90 s, fixed rate 3 min → 2 min), to keep the
  3 rounds within the budget. A scored round takes about 5.5 hours.
- Fixed: harness bugs (numbers without a leading zero in the start report, an aborted round on an empty AWS
  answer, a missing retry for downloads), the `phpinfo()` JSON of preloading entries, and L1/L2's preload list
  (it now skips the 28 classes whose parent packages aren't installed, which PHP warned about at every start).

The pilots' raw results are in `results/pilot-1/` (stopped during the sweep by a harness bug) and `results/pilot-3/`
(pilot 2 lost its k6 box during setup), for transparency. They ran with other durations and are not comparable.

## Deviations

None in the 3 scored rounds of the main matrix.

- **2026-12-17, Axum batch, `MAX_HOURS=2` instead of 1.5.** The first start (`bench-20261217-201248`) stopped
  before it started any instance: `run-all.sh` takes whole hours only (`1.5: arithmetic syntax error`). Its cleanup
  deleted its security group and key pair. The batch then ran with `MAX_HOURS=2`, from the same commit. The cost cap
  (`CAP_USD=2.00`) was unchanged. The batch took 45 minutes, so the time limit didn't apply.
- **2026-12-17, every warm-up of the main rounds, the Swoole batch and the ReactPHP batch didn't run.**
  `orchestrate.py` ran each warm-up with k6's `--no-summary` flag. k6 v2.4.0 has no such flag: it stopped at once
  with `unknown flag: --no-summary` (all 197 `*-warm.txt` logs in `results/`). So every measured run (sweep,
  saturation, fixed rate, and confirm) started right after a fresh start of the entry, with no warm-up. Found during
  the local profile for the head-to-head batch. The fix: `--summary-mode=disabled`, k6 v2's replacement, in
  `orchestrate.py`. The head-to-head batch launched before the fix; a wrapper around k6 on its 3 k6 boxes made the
  same change before its first warm-up. So its warm-ups ran, and the other batches' didn't. Its effect on the
  other batches is measured in RESULTS.md.
- **2026-12-16, Swoole batch, first run stopped and redone.** The first run (`bench-20261217-005914`, from
  `6cbc49f`) was stopped by hand 33 minutes in, during the score search. L2sw left Octane's tick on: every second it
  sends a Swoole task, and L2sw has no task workers (as Ssw), so Swoole throws on each one (27 exceptions in each
  round's audit log) and the worker stalls for about 3 seconds while Swoole restarts it. Its fixed-rate p99 was
  357–491 ms, against 3–9 ms for L2 and Ssw in the same rounds. The fix: `'tick' => false` in L2sw's
  `config/octane.php` (Ssw has no timer either). Locally, 1,500 sequential requests then show no exception and a
  slowest request of 13 ms, against 3.0 s before; `test/test.sh` passes 42/42. The batch is redone in full, for all 3
  entries. The first run's partial results are kept in `results/swoole-aborted-1/`, and not used.
