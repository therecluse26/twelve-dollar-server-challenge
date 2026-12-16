#!/usr/bin/env bash
# Builds the app as a normal user: production dependencies with an authoritative class map (as php-symfony-gnugat),
# .env with a fresh APP_KEY, cached routes and events. config:cache runs in start.sh (it bakes in the environment).
set -euo pipefail
cd "$(dirname "$0")"

# The PPA's PHP 8.5 with Swoole (see install.sh, php-symfony-swoole-gnugat's)
composer install --no-dev --prefer-dist --classmap-authoritative --no-interaction --no-progress
[ -f .env ] || cp .env.example .env
grep -q '^APP_KEY=base64:' .env || php artisan key:generate --force
php artisan route:cache
php artisan event:cache
