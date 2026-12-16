# PHP + Laravel, raw SQL (Octane, FrankenPHP), tuned like php-symfony-gnugat

`php-laravel-eloquent-therecluse26` with **only its data layer changed**: `php-symfony-gnugat`'s SQL statements,
statement for statement, through Laravel's database layer (`DB::scalar()`, `DB::select()`,
`DB::affectingStatement()`), with SQLite writing the reads' response JSON. It's the L2 entry of the like-for-like
benchmark in [`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | PHP 8.5.12 (ZTS), built into [FrankenPHP's release binary](https://github.com/php/frankenphp/releases/tag/v1.13.5) |
| Framework | Laravel 13 (database layer, no Eloquent models), Laravel Octane 2.27 |
| Server | FrankenPHP 1.13.5 in worker mode, started by `artisan octane:start --server=frankenphp` |
| SQLite driver | PDO SQLite via Laravel's database layer |
| **Nginx or direct** | **Direct**: FrankenPHP serves `HOST:PORT` itself |

## What changes from `php-laravel-eloquent-therecluse26`

- `app/Repositories/PostRepository.php` and `PostLikeRepository.php`: `php-symfony-gnugat`'s
  `src/Repository/PostRepository.php` and `PostLikeRepository.php`, with the same SQL (`POST_SQL` copied as is):
  - `GET /feed`: one query, SQLite's `json_object('posts', json_group_array(...))`, sent as the body.
  - `GET /posts/{id}`: one query, `json_object('post', ...)`, sent as the body (404 when there's no row).
  - `POST /posts`: `INSERT ... RETURNING id, created_at`, the response written by `response()->json()`.
  - `POST /posts/{id}/like`: `INSERT ... SELECT ... ON CONFLICT DO NOTHING`, then `SELECT 1 FROM posts WHERE id = ?`
    only when no row was inserted (404 or 200).
- The controllers call the repositories. Post ids are checked by `app/Http/PostId.php` (a 400 for `/posts/abc`), as
  `php-laravel-gnugat`'s `Post::resolveRouteBinding()` did before Eloquent looked the post up. A missing post throws
  the same `ModelNotFoundException` route model binding throws, so `bootstrap/app.php` renders the same
  `{"error":"post not found"}`.
- No `Post` or `Like` model and no API resources. `User` stays, without relations: the JWT guard fills it from the
  token (it's never loaded).

Everything else is `php-laravel-eloquent-therecluse26`'s: FrankenPHP release, php.ini, preload, JIT, autoloader,
workers, Caddyfile, persistent connection and pragmas, statement reuse, input check, routes, middleware, JWT guard,
error rendering, logging.

## Running it

```bash
sudo bash install.sh   # FrankenPHP's release binary (PHP built in) and Composer, pinned and verified
bash build.sh          # composer install --no-dev --classmap-authoritative, .env with an APP_KEY, route:cache, event:cache
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh   # config:cache, then octane:start
```
