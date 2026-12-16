# PHP + Laravel + Eloquent (Octane, FrankenPHP), tuned like php-symfony-gnugat

`php-laravel-gnugat` with **`php-symfony-gnugat`'s setup**: the same FrankenPHP release, php.ini, preload, JIT,
autoloader mode, worker count, Caddyfile, connection settings, statement reuse and input check. The application is
`php-laravel-gnugat`'s: Eloquent with eager loading and API resources. It's the L1 entry of the like-for-like
benchmark in [`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | PHP 8.5.12 (ZTS), built into [FrankenPHP's release binary](https://github.com/php/frankenphp/releases/tag/v1.13.5) |
| Framework | Laravel 13 (Eloquent, API resources), Laravel Octane 2.27 |
| Server | FrankenPHP 1.13.5 in worker mode, started by `artisan octane:start --server=frankenphp` |
| SQLite driver | PDO SQLite via Laravel's database layer |
| **Nginx or direct** | **Direct**: FrankenPHP serves `HOST:PORT` itself |

## What changes from `php-laravel-gnugat`, and where it comes from

| | `php-laravel-gnugat` | This entry (as `php-symfony-gnugat`) |
|---|---|---|
| FrankenPHP / PHP | 1.13.6 / 8.5.13 | 1.13.5 / 8.5.12 (`install.sh`, its PHP shim kept) |
| php.ini | none (the binary's defaults) | `php.d/laravel.prod.ini`: `php.d/symfony.prod.ini`'s values |
| Preload | none | `preload.php`: the request-path packages' classes, from Composer's class map |
| JIT | off | `opcache.jit=tracing` |
| Autoloader | `--optimize-autoloader` | `--classmap-authoritative` |
| Workers | 4, restarted every 500 requests | 2 (FrankenPHP's default on 1 CPU; `WORKERS` overrides it), every 500 requests |
| Caddyfile | Octane's: compression, access log, `try_files`, admin API | `Caddyfile`: `rewrite` + `php`, no compression, no log, admin off |
| Connection | one per worker, reopened after each restart | persistent PDO (`PDO::ATTR_PERSISTENT`) |
| Pragmas | `foreign_keys=ON`, `busy_timeout`, `journal_mode=wal`, `synchronous=normal` | `synchronous=normal`, `busy_timeout` only |
| Prepared statements | prepared for every query | reused: `app/Database/StatementReuseSQLiteConnection.php`, the same rules and limits as `php-symfony-gnugat`'s DBAL middleware |
| Input check | `StorePostRequest` form request (validator) | `app/Http/CreatePostPayload.php`: `php-symfony-gnugat`'s hand-written check |

Unchanged: the routes (no `/api` prefix), the middleware stack (`api` routes only: no session, cookies, CSRF or views;
`auth:jwt` only on the two POST routes), the JWT guard, the exception rendering, the controllers' Eloquent code
(`Post::with('user:id,username')->withCount('likes')` for the feed, route model binding plus `load()` and
`loadCount()` for one post, `$user->posts()->create()`, `Like::insertOrIgnore()`), the API resources, logging at
`warning` to stderr, `APP_ENV=production`, `APP_DEBUG=false`, and `config:cache` in `start.sh`.

## Running it

```bash
sudo bash install.sh   # FrankenPHP's release binary (PHP built in) and Composer, pinned and verified
bash build.sh          # composer install --no-dev --classmap-authoritative, .env with an APP_KEY, route:cache, event:cache
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh   # config:cache, then octane:start
```

## Data and caching

No data is cached across requests: Octane resets Laravel's state between requests. What persists is the booted
application in each worker, the SQLite connection and its prepared statements (query plans, not data).
