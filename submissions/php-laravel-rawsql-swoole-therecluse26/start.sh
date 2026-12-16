#!/usr/bin/env bash
# Runs the server in the foreground. Reads SQLITE_PATH, JWT_SECRET, HOST and PORT (see SPEC.md).
set -euo pipefail
cd "$(dirname "$0")"

# For /health's uptime_s: the server's start time, shared by every request.
export APP_STARTED_AT="$(date +%s)"
# The configuration cache bakes in the environment (SQLITE_PATH, JWT_SECRET), only known now
php artisan config:cache

# The app's php.ini settings (php-symfony-swoole-gnugat's, see php.d/), after the PPA's CLI settings (the leading ":"
# keeps them); they read APP_DIR. Octane's Swoole server process inherits them.
export APP_DIR="$PWD" PHP_INI_SCAN_DIR=":$PWD/php.d"

# Octane starts Swoole's HTTP server and stays in front of it. As php-symfony-swoole-gnugat: one worker, no task
# workers, never restarted (Swoole's default); base mode, coroutines off and a 4,096 backlog are in config/octane.php.
exec php artisan octane:start --server=swoole --host="$HOST" --port="$PORT" \
  --workers=1 --task-workers=0 --max-requests=0
