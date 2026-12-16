# PHP + Symfony + Doctrine ORM (FrankenPHP worker mode)

`php-symfony-gnugat` with **only its data layer changed**: the reads and the post write go through Doctrine ORM
entities instead of hand-written SQL, as `php-laravel-gnugat` and `rust-laravel-gnugat` go through their ORMs. It's
the S2 entry of the like-for-like benchmark in [`METHODOLOGY.md`](../../METHODOLOGY.md).

| | |
|---|---|
| Language | PHP 8.5.12 (ZTS), built into [FrankenPHP's release binary](https://github.com/php/frankenphp/releases/tag/v1.13.5) |
| Framework | Symfony 8.2 (as `php-symfony-gnugat`), Doctrine ORM 3.8 |
| Server | FrankenPHP 1.13.5 in worker mode, through `symfony/runtime`'s FrankenPHP runner |
| SQLite driver | PDO SQLite via Doctrine DBAL 4.5 and ORM 3.8 |
| **Nginx or direct** | **Direct**: FrankenPHP serves `HOST:PORT` itself |

## What changes from `php-symfony-gnugat`

- `composer require doctrine/orm` (3.8.0, pinned in `composer.lock`), and `phpstan/phpdoc-parser`, which TypeInfo
  needs to read `list<PostView>` when JsonStreamer generates the feed's writer at cache warmup (it runs at build time
  only).
- The entities `Post`, `User` and `PostLike` and the ORM mapping in `config/packages/doctrine.yaml`, restored from
  `php-symfony-gnugat`'s history (PR #136, commit `48e3783`). `Post::fromPayload()` takes this entry's
  `CreatePostPayload`, already trimmed and checked.
- `PostRepository`: `GET /feed` and `GET /posts/{id}` are one DQL query each: the posts with their author (a fetch
  join) and their like count (a `COUNT` subselect), the Doctrine counterpart of Laravel's
  `Post::with('user')->withCount('likes')` (Doctrine has no `withCount`, and an extra-lazy collection would be N+1).
  The entities become the same `PostView` objects as `php-symfony-gnugat`'s write, written by JsonStreamer
  (`FeedOutput`, new, for the feed). `POST /posts` is `persist()` + `flush()`, with the author as a reference (not
  loaded).
- `PostController::like()` finds the post through the ORM (`find()`, a 404 if missing), then `PostLikeRepository`
  inserts the like with `INSERT ... VALUES (?, ?) ON CONFLICT DO NOTHING` through DBAL, as
  `rust-laravel-gnugat` (`insert_or_ignore()`) and `php-laravel-gnugat` (`insertOrIgnore()`) do.

Everything else is `php-symfony-gnugat`'s, unchanged: `install.sh`, `build.sh`, `start.sh`, the Caddyfile, `php.d/`,
the worker settings, `CreatePostPayload`, the security firewall on `POST /posts` only, the JWT handler, the error
listener, persistent connections, the pragma and statement-reuse DBAL middlewares. Its `local-bench/` tooling isn't
copied.

## Running it

```bash
sudo bash install.sh   # FrankenPHP's release binary (PHP built in) and Composer, pinned and verified
bash build.sh          # composer install --no-dev --classmap-authoritative, dump-env prod, cache:warmup
SQLITE_PATH=... JWT_SECRET=... HOST=0.0.0.0 PORT=80 bash start.sh
```

## Data and caching

No result cache. Doctrine's metadata and query caches (in production) hold the mapping and the DQL-to-SQL
translations, not data. In worker mode, Symfony resets its services between requests, which clears the entity
manager's identity map: every request reads its rows from SQLite.
