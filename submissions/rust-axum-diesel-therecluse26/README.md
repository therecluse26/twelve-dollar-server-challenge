# Rust + Axum, Diesel

A1 (`rust-axum-rawsql-therecluse26`) with [Diesel](https://diesel.rs) 2.4.1 in place of hand-written SQL. Diesel is
a typed ORM that runs without async. It's the A3 entry of the Axum batch in [`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | Rust 1.99.1 |
| Framework | Axum 0.8.9 on hyper 1.13.1 and tokio 1.54.1, as A1 |
| ORM | Diesel 2.4.1 (`sqlite`, `returning_clauses_for_sqlite_3_35`), bundled SQLite (libsqlite3-sys 0.40.0) |
| **Nginx or direct** | **Direct**: the server listens on `HOST:PORT` itself |

## How it works

- **The same queries as R1's models** (`rust-laravel-gnugat`):
  - `GET /feed`: 20 posts with a like-count subquery (R1's `with_count`), then their authors with `IN` (R1's `with`).
  - `GET /posts/{id}`: 3 queries: the post, its author, its like count (R1's `find`, `load`, `load_count`).
  - `POST /posts`: `INSERT ... RETURNING`. `POST /posts/{id}/like`: find the post, then `INSERT OR IGNORE`.
- The rows load into typed structs, and serde writes the response JSON.
- **Connections**: A1's. Each runtime thread has its own connection and calls SQLite directly, so A1 and A3 differ
  only in the ORM. Diesel reuses the compiled statements of queries with a fixed shape. The `IN` query has a
  different number of values each time, so Diesel compiles it on each request.
- R2's settings, JWT check and id and body rules (`src/api.rs`, the same file as A1's).

## Running it

```bash
sudo bash install.sh   # Rust 1.99.1 and a C toolchain (R2's install.sh)
bash build.sh          # cargo build --release --locked
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh
```
