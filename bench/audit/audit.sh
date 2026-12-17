#!/usr/bin/env bash
# The equivalence audit of one entry (METHODOLOGY.md): the SQL it sends for one request of each kind, its versions,
# its threads, and for PHP the php.ini in effect. Called by bench/aws/server.sh as root, with the entry's toolchain
# in place:
#   audit.sh <ID> <entry dir> <symfony|laravel|rust> <out dir>
#
# PHP entries run from an audit copy with one extra file, a SQL logger (this folder); the data-access code is
# untouched. Rust entries run unmodified, traced with bpftrace uprobes on SQLite's C API.
set -euo pipefail
ID="$1"; SRC="$2"; KIND="$3"; OUT="$4"
# FW: the framework, for the SQL log overlay. PHP: FrankenPHP's PHP, or the PPA's for the Swoole and ReactPHP entries
FW="${KIND%%-*}"; PHP=frankenphp-php; [[ "$KIND" == *-swoole || "$KIND" == *-react ]] && PHP=php
HERE="$(cd "$(dirname "$0")" && pwd)"; SERVER="$HERE/../aws/server.sh"
mkdir -p "$OUT"
LOG="$OUT/$ID.sql.log"; : > "$LOG"; chmod 666 "$LOG"
COPY=/srv/bench/audit/$ID

composer_dump() { # same autoloader mode as the entry's build.sh
  local mode=--optimize
  grep -q 'classmap-authoritative' "$COPY/build.sh" && mode=--classmap-authoritative
  runuser -u bench -- bash -lc "cd '$COPY' && $PHP /usr/local/bin/composer dump-autoload --no-dev $mode -q"
}

case "$FW" in
  symfony|laravel)
    rm -rf "$COPY"; mkdir -p /srv/bench/audit; cp -a "$SRC" "$COPY"; chown -R bench:bench "$COPY"
    if [ "$FW" = symfony ]; then
      sed "s#__AUDIT_LOG__#$LOG#" "$HERE/AuditSqlLogMiddleware.php" > "$COPY/src/AuditSqlLogMiddleware.php"
      chown bench:bench "$COPY/src/AuditSqlLogMiddleware.php"
      composer_dump
      runuser -u bench -- bash -lc "cd '$COPY' && rm -rf var/cache && APP_ENV=prod APP_DEBUG=0 SQLITE_PATH=/nonexistent/feed.db $PHP bin/console cache:warmup -q"
    else
      sed "s#__AUDIT_LOG__#$LOG#" "$HERE/AuditSqlLogProvider.php" > "$COPY/app/Providers/AuditSqlLogProvider.php"
      sed -i 's#^];#    App\\Providers\\AuditSqlLogProvider::class,\n];#' "$COPY/bootstrap/providers.php"
      chown -R bench:bench "$COPY"
      composer_dump
      runuser -u bench -- bash -lc "cd '$COPY' && rm -f bootstrap/cache/*.php && $PHP artisan package:discover -q && $PHP artisan route:cache -q && $PHP artisan event:cache -q"
    fi
    DIR="$COPY" ;;
  rust) DIR="$SRC" ;;
esac

# Start (the same way as a scored run, from DIR), then trace for Rust
bash "$SERVER" start-dir "$ID" "$DIR" > "$OUT/$ID.start.json"
BPF_PID=
if [ "$KIND" = rust ]; then
  BIN="$(ls "$DIR"/target/release/twelve-dollar-*  | grep -v '\.d$' | head -1)"
  sed "s#__BIN__#$BIN#g" "$HERE/sqlite-trace.bt" > /tmp/sqlite-trace.bt
  BPFTRACE_MAX_STRLEN=200 bpftrace -B line /tmp/sqlite-trace.bt >> "$LOG" 2> "$OUT/$ID.bpftrace.err" &
  BPF_PID=$!
  for _ in $(seq 60); do grep -q '^TRACING' "$LOG" && break; sleep 0.5; done
fi

now=$(date +%s)
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
h="$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | b64url)"
p="$(printf '%s' "{\"sub\":\"1\",\"username\":\"golden_ember_1\",\"iat\":$now,\"exp\":$((now+3600))}" | b64url)"
TOKEN="$h.$p.$(printf '%s' "$h.$p" | openssl dgst -sha256 -hmac twelve-dollar-challenge -binary | b64url)"

req() { # req <label> <method> <path> [auth] [body]
  echo "### $1" >> "$LOG"; sleep 0.3
  local args=(-s -o /dev/null -w '%{http_code}' -X "$2" "http://127.0.0.1$3")
  [ -n "${4:-}" ] && args+=(-H "Authorization: Bearer $TOKEN")
  [ -n "${5:-}" ] && args+=(-H 'Content-Type: application/json' --data-binary "$5")
  local code; code="$(curl "${args[@]}")"
  sleep 0.7; echo "### -> $code" >> "$LOG"
}
# Warm-up (both workers connect, statements get prepared), on other posts than the audited ones
for _ in 1 2 3 4; do
  req "warm-up GET /feed" GET /feed; req "warm-up GET /posts/2" GET /posts/2
done
req "warm-up POST /posts" POST /posts auth '{"body":"audit warm-up"}'
req "warm-up POST /posts/2/like" POST /posts/2/like auth
echo "### ===== audited requests =====" >> "$LOG"
req "GET /feed" GET /feed
req "GET /posts/1" GET /posts/1
req "GET /posts/999999999 (404)" GET /posts/999999999
req "POST /posts" POST /posts auth '{"body":"audit post"}'
req "POST /posts/1/like (first, 201)" POST /posts/1/like auth
req "POST /posts/1/like (repeat, 200)" POST /posts/1/like auth
req "POST /posts/999999999/like (404)" POST /posts/999999999/like auth
echo "### ===== end =====" >> "$LOG"

# Threads, workers, versions
PID="$(systemctl show -p MainPID --value bench-entry)"
{
  echo "== processes (pid, threads, rss kB, command)"
  ps -o pid=,nlwp=,rss=,args= -u bench
  echo "== startup log lines about threads and workers"
  grep -iE 'total_threads|worker|listening|serving' /srv/bench/run/server.log | cut -c1-400 | head -20 || true
} > "$OUT/$ID.threads.txt"
[ -n "$BPF_PID" ] && { kill -INT "$BPF_PID" 2>/dev/null || true; wait "$BPF_PID" 2>/dev/null || true; }
bash "$SERVER" stop "$OUT/$ID.server.log"

case "$FW" in
  symfony|laravel)
    # The php.ini in effect: the same binary and SAPI (FrankenPHP), with the entry's PHP_INI_SCAN_DIR and APP_DIR
    # (so its preload runs too), serving bench/audit/phpinfo.php
    mkdir -p /srv/bench/phpinfo && cp "$HERE/phpinfo.php" /srv/bench/phpinfo/index.php && chmod -R a+rX /srv/bench/phpinfo
    runuser -u bench -- env APP_DIR="$SRC" PHP_INI_SCAN_DIR=":$SRC/php.d" SQLITE_PATH=/srv/bench/seed/feed.db \
      APP_ENV=prod HOME=/home/bench $( [ "$PHP" = php ] && echo "php -S 127.0.0.1:9999 -t /srv/bench/phpinfo" \
        || echo "frankenphp php-server --root /srv/bench/phpinfo --listen 127.0.0.1:9999") \
      > "$OUT/$ID.phpinfo-server.log" 2>&1 &
    INFO_PID=$!
    for _ in $(seq 40); do curl -sf -o "$OUT/$ID.php.json" http://127.0.0.1:9999/ && break; sleep 0.5; done
    curl -sf -o "$OUT/$ID.phpinfo.html" "http://127.0.0.1:9999/?html=1" || true
    kill "$INFO_PID" 2>/dev/null || true; pkill -u bench -f 'php-server|php -S 127.0.0.1:9999' 2>/dev/null || true
    [ -f "$SRC/composer.lock" ] && jq '[.packages[] | {name, version}]' "$SRC/composer.lock" > "$OUT/$ID.packages.json"
    if [ "$PHP" = php ]; then { php -v; php --ri swoole 2>/dev/null | head -8; php --ri ev 2>/dev/null | head -8; } > "$OUT/$ID.versions.txt"
    else frankenphp version > "$OUT/$ID.versions.txt"; fi ;;
  rust)
    python3 "$HERE/bpf2sql.py" < "$LOG" > "$OUT/$ID.sql.txt"
    {
      rustc --version
      awk '/^name = "(laravel-rust|rusqlite|libsqlite3-sys|tokio|axum|hyper|diesel|sea-orm|sqlx-sqlite)"$/ { n=$3; getline; print n, $3 }' "$SRC/Cargo.lock"
      h="$(ls -d /home/bench/.cargo/registry/src/*/libsqlite3-sys-*/sqlite3/sqlite3.h 2>/dev/null | head -1)"
      [ -n "$h" ] && grep -m1 '#define SQLITE_VERSION ' "$h"
    } > "$OUT/$ID.versions.txt" ;;
esac
echo "audit $ID done: $(grep -c '' "$LOG") log lines"
