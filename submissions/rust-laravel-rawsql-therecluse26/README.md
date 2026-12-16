# Rust + Laravel Rust, raw SQL

`rust-laravel-gnugat` with **only its data layer changed**: the models are gone, and the handlers run
`php-symfony-gnugat`'s SQL statements, statement for statement, with Laravel Rust's `db::query!` (bound parameters),
with SQLite writing the reads' response JSON. It's the R2 entry of the like-for-like benchmark in
[`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | Rust 1.99.1 |
| Framework | [Laravel Rust](https://laravel.com/rust) 0.3.0 (on axum and tokio), as `rust-laravel-gnugat` |
| Server | Laravel Rust's own, one process |
| SQLite driver | rusqlite (bundled SQLite), through Laravel Rust's database layer |
| **Nginx or direct** | **Direct**: the server listens on `HOST:PORT` itself |

## What changes from `rust-laravel-gnugat`

- `src/http/handlers/posts.rs`:
  - `GET /feed`: one query, SQLite's `json_object('posts', json_group_array(...))`, sent as the body with
    `content-type: application/json`.
  - `GET /posts/{id}`: one query, `json_object('post', ...)`, sent as the body (404 when there's no row).
  - `POST /posts`: `INSERT ... RETURNING id, created_at`, the response a serde struct in the spec's key order.
- `src/http/handlers/likes.rs`: `INSERT ... SELECT ... ON CONFLICT DO NOTHING`, then `SELECT 1 FROM posts WHERE id = ?`
  only when no row was inserted (404 or 200).
- No `src/models/` or `src/http/resources.rs`. `NewPost` is a plain `#[laravel::input]` (it no longer fills a model).
  `ApiError` gets an `Internal` variant (500) for a query that must return a row and didn't.
- The package is named `twelve-dollar-laravel-rust-rawsql`.

Everything else is `rust-laravel-gnugat`'s, unchanged: `install.sh` (Rust 1.99.1), `rust-toolchain.toml`, the release
profile, the router, the `Authenticate::via::<JwtTokens>()` guard, `Valid<NewPost>` validation, the error responder,
the connection URL's pragmas, the pool, `SERVER_MAX_CONNECTIONS=0` and the other settings in `start.sh`.

## Running it

```bash
sudo bash install.sh   # Rust 1.99.1 and a C toolchain
bash build.sh          # cargo build --release --locked
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh
```
