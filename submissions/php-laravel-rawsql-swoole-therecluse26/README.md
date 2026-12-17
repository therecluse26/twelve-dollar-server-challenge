# PHP + Laravel, raw SQL (Octane, Swoole), set up like php-symfony-swoole-gnugat

`php-laravel-rawsql-therecluse26` (Laravel with `php-symfony-gnugat`'s SQL) with **only its server changed**: Octane
runs it on Swoole instead of FrankenPHP, with `php-symfony-swoole-gnugat`'s PHP build and Swoole settings. It's the
L2sw entry of the Swoole batch in [`METHODOLOGY.md`](../../METHODOLOGY.md): against `php-laravel-rawsql-therecluse26`
it measures what the server is worth for Laravel, and against `php-symfony-swoole-gnugat` the framework, on the same
server and with the same SQL.

| | |
|---|---|
| Language | PHP 8.5 (NTS), from the [ondrej/php PPA](https://launchpad.net/~ondrej/+archive/ubuntu/php), as `php-symfony-swoole-gnugat` |
| Framework | Laravel 13 (database layer, no Eloquent models), Laravel Octane 2.27 |
| Server | [Swoole](https://github.com/swoole/swoole-src) 6.3.1's HTTP server, started by `artisan octane:start --server=swoole` |
| SQLite driver | PDO SQLite via Laravel's database layer |
| **Nginx or direct** | **Direct**: Swoole serves `HOST:PORT` itself |

## What changes from `php-laravel-rawsql-therecluse26`

- `install.sh`: `php-symfony-swoole-gnugat`'s, byte for byte (PHP 8.5 from the PPA with its checked signing key,
  Swoole 6.3.1 built from its checksum-verified source, Composer 2.11.3 checksum-verified).
- `build.sh` and `start.sh` run the PPA's `php`. `start.sh` runs `artisan octane:start --server=swoole` with one
  worker, no task workers and `--max-requests=0`: Swoole never restarts the worker, as in `php-symfony-swoole-gnugat`.
- `config/octane.php`: `swoole.mode` is `SWOOLE_BASE` and `swoole.options.backlog` is 4,096, as
  `php-symfony-swoole-gnugat`'s `extra.runtime`. Octane already turns Swoole's coroutines off, so the worker handles
  one request at a time. `max_execution_time` is 0: `php-symfony-swoole-gnugat` has no request time limit, and
  Octane's Swoole server would otherwise run a timer for it. `task_workers` is 0 (`octane:start` reads
  `--task-workers=0` as unset) and `tick` is false: Octane's tick sends a task every second, and with no task workers
  Swoole throws on it, which stalls the worker for about 3 seconds while Swoole restarts it. The first run of the
  Swoole batch had the tick on and was stopped for it (`METHODOLOGY.md`, Deviations).
- `php.d/laravel.prod.ini`: the same values, plus `opcache.enable_cli=1`, as `php-symfony-swoole-gnugat` adds: the
  server runs in PHP's command line, where OPcache, preloading and the JIT are otherwise off.
- `preload.php` preloads Octane's Swoole classes and skips its FrankenPHP ones.
- No Caddyfile and no `public/frankenphp-worker.php`.

`php-symfony-swoole-gnugat` is one process: in base mode with one worker, Swoole runs the worker in the main process.
This entry runs three, as Octane always does on Swoole: `artisan octane:start`, which starts the server and relays its
output, Swoole's manager process, and the worker. The first two are idle while requests run, and all three together
use about 330 MB of the 2 GB limit (about 52 MB for `php-symfony-swoole-gnugat`).

Everything else is `php-laravel-rawsql-therecluse26`'s: the SQL, the repositories, the controllers, the routes, the
middleware, the JWT guard, the error rendering, the persistent connection and its pragmas, the statement reuse, the
input check, the autoloader mode and the cached config, routes and events.

## Running it

```bash
sudo bash install.sh   # PHP 8.5 from the PPA, Swoole built from source, Composer
bash build.sh          # composer install --no-dev --classmap-authoritative, .env with an APP_KEY, route:cache, event:cache
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh   # config:cache, then octane:start
```
