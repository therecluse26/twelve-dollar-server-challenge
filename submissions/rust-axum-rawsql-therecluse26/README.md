# Rust + Axum, raw SQL

R2 (`rust-laravel-rawsql-therecluse26`) without Laravel Rust: plain [Axum](https://github.com/tokio-rs/axum) with
[rusqlite](https://github.com/rusqlite/rusqlite), and R2's SQL statements, statement for statement. It's the A1 entry
of the Axum batch in [`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | Rust 1.99.1 |
| Framework | Axum 0.8.9 on hyper 1.13.1 and tokio 1.54.1: R2's versions |
| SQLite driver | rusqlite 0.43.0, bundled SQLite (libsqlite3-sys 0.40.0): R2's versions |
| **Nginx or direct** | **Direct**: the server listens on `HOST:PORT` itself |

## How it works

- `GET /feed` and `GET /posts/{id}`: one query each, R2's, with SQLite writing the response JSON
  (`json_object()`, `json_group_array()`).
- `POST /posts`: `INSERT ... RETURNING id, created_at`. `POST /posts/{id}/like`: R2's `INSERT ... SELECT ... ON
  CONFLICT DO NOTHING`, then `SELECT 1 FROM posts WHERE id = ?` only when no row was inserted.
- **Connections**: each runtime thread has its own connection and calls SQLite directly. A statement takes
  microseconds, so it isn't sent to another thread. On 1 vCPU, tokio runs 1 worker thread, so there is 1 connection.
  Laravel Rust instead runs each connection on its own thread and sends it each query over a channel.
- **Compiled statements are reused** (`prepare_cached`). R2's raw queries are compiled again on every request.
- R2's settings: WAL, `synchronous=NORMAL`, a 5 s busy timeout. R2's JWT check (jsonwebtoken 10.4.0, HS256, no
  leeway) and R2's id and body rules. No other tuning: tokio's default runtime and Axum's default server.

`src/api.rs` (errors, JWT, id and body rules) is the same file in the 3 Axum entries.

## Running it

```bash
sudo bash install.sh   # Rust 1.99.1 and a C toolchain (R2's install.sh)
bash build.sh          # cargo build --release --locked
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh
```
