#!/usr/bin/env bash
# Runs the server in the foreground. Reads SQLITE_PATH, JWT_SECRET, HOST and PORT (see SPEC.md).
set -euo pipefail
cd "$(dirname "$0")"

# For /health's uptime_s: the server's start time, shared by every request.
export APP_STARTED_AT="$(date +%s)"
# The configuration cache bakes in the environment (SQLITE_PATH, JWT_SECRET), only known now
frankenphp-php artisan config:cache

# The app's php.ini settings (php-symfony-gnugat's, see php.d/), after the default scan folder (the leading ":" keeps
# it); they read APP_DIR. FrankenPHP's workers inherit them from Octane.
export APP_DIR="$PWD" PHP_INI_SCAN_DIR=":$PWD/php.d"

# Octane starts FrankenPHP (worker mode) with this folder's Caddyfile (the equivalent of php-symfony-gnugat's) and
# stays in front of it. Workers: FrankenPHP's default on 1 CPU (2), as php-symfony-gnugat; WORKERS overrides it for
# the benchmark's worker sweep. Each worker restarts after 500 requests, as symfony/runtime's FrankenPHP runner does.
# The Caddyfile turns the admin API off, so --admin-port only has to be a free port.
exec frankenphp-php artisan octane:start --server=frankenphp --host="$HOST" --port="$PORT" --admin-port=2019 \
  --caddyfile=Caddyfile --workers="${WORKERS:-2}" --max-requests=500
