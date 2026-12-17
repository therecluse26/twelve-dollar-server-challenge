# Rust + Axum, SeaORM

A1 (`rust-axum-rawsql-therecluse26`) with [SeaORM](https://www.sea-ql.org/SeaORM/) 2.0.4 in place of rusqlite and
hand-written SQL. SeaORM is an async ORM on sqlx. It's the A2 entry of the Axum batch in
[`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | Rust 1.99.1 |
| Framework | Axum 0.8.9 on hyper 1.13.1 and tokio 1.54.1, as A1 |
| ORM | SeaORM 2.0.4 (`sqlx-sqlite`, `runtime-tokio`, `sqlite-use-returning-for-3_35`) on sqlx 0.9.1, bundled SQLite (libsqlite3-sys 0.40.0) |
| **Nginx or direct** | **Direct**: the server listens on `HOST:PORT` itself |

## How it works

- **The same queries as R1's models** (`rust-laravel-gnugat`), and as A3's:
  - `GET /feed`: 20 posts with a like-count subquery (R1's `with_count`), then their authors with `IN` (R1's `with`).
  - `GET /posts/{id}`: 3 queries: the post, its author, its like count (R1's `find`, `load`, `load_count`).
  - `POST /posts`: `INSERT ... RETURNING`. `POST /posts/{id}/like`: find the post, then `INSERT ... ON CONFLICT DO
    NOTHING`.
- **SeaORM's defaults**: its sqlx pool, where each SQLite connection runs on its own worker thread and gets each
  query over a channel (as Laravel Rust's driver does), and sqlx's cache of compiled statements. Only the statement
  log is off (`sqlx_logging(false)`), as R1 and R2 log at `warning` only.
- R2's settings, JWT check and id and body rules (`src/api.rs`, the same file as A1's).

## Running it

```bash
sudo bash install.sh   # Rust 1.99.1 and a C toolchain (R2's install.sh)
bash build.sh          # cargo build --release --locked
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh
```
