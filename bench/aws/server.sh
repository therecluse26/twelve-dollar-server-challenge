#!/usr/bin/env bash
# The server side of the benchmark (METHODOLOGY.md). Runs as root on the benchmark server, called by orchestrate.py
# over SSH. The repository is at $REPO, every entry runs as the user "bench".
#
#   server.sh setup                     install, build, seed (once per server)
#   server.sh test  <ID>                test/test.sh on a fresh start; prints passed=N failed=N
#   server.sh start <ID> [WORKERS]      fresh start; prints one JSON line (health and idle check)
#   server.sh start-dir <ID> <DIR>      the same, from a copy of the entry (the audit's)
#   server.sh stop  [LOGFILE]           stops the entry, appends its log to LOGFILE
#   server.sh cg                        the entry's cgroup readings, one JSON line
#   server.sh audit <ID> <OUTDIR>       the equivalence audit of one entry (bench/audit/audit.sh)
#   server.sh info                      the box: one JSON document
set -euo pipefail
REPO="${REPO:-/srv/bench/repo}"
RUN=/srv/bench/run
TOOLCHAINS=/srv/bench/toolchains
ORIG=/srv/bench/orig
UNIT=bench-entry
CG=/sys/fs/cgroup/system.slice/$UNIT.service
JWT_SECRET=twelve-dollar-challenge
log() { echo "[$(date -u +%H:%M:%S)] $*" >&2; }

entry() { # entry <ID> -> sets DIR KIND
  local line
  line="$(awk -v id="$1" '$1 == id { print $2, $3 }' "$REPO/bench/entries.conf")"
  [ -n "$line" ] || { echo "unknown entry $1" >&2; exit 2; }
  DIR="$REPO/submissions/${line% *}"; KIND="${line#* }"
}
ids() { awk '!/^#/ && NF { print $1 }' "$REPO/bench/entries.conf"; }

# PHP entries install FrankenPHP, its PHP shim and Composer to the same paths: each entry's set is saved after its
# install.sh and restored before each of its builds and runs.
PHP_TOOLCHAIN=(usr/local/bin/frankenphp usr/local/bin/frankenphp-php usr/local/lib/frankenphp-php usr/local/bin/composer)
# Swoole and ReactPHP entries use the PPA's PHP, installed system-wide by their install.sh: only Composer is saved
toolchain_paths() { case "$KIND" in rust) ;; *-swoole|*-react) echo usr/local/bin/composer ;; *) echo "${PHP_TOOLCHAIN[@]}" ;; esac; }
restore_toolchain() { [ "$KIND" = rust ] || tar -C / -xf "$TOOLCHAINS/$1.tar"; }

cpu_busy_pct() { # cpu_busy_pct <seconds>: the whole box's CPU use over that time
  local a b
  a=($(head -1 /proc/stat)); sleep "$1"; b=($(head -1 /proc/stat))
  local idle=$(( (b[4] + b[5]) - (a[4] + a[5]) )) total=0 i
  for i in 1 2 3 4 5 6 7 8; do total=$(( total + b[i] - a[i] )); done
  awk "BEGIN { printf \"%.2f\", 100 * ($total - $idle) / $total }"
}

stop_entry() {
  systemctl stop "$UNIT" 2>/dev/null || true
  systemctl reset-failed "$UNIT" 2>/dev/null || true
  # Nothing of the entry may survive (Octane's supervisor, FrankenPHP)
  pkill -u bench -9 2>/dev/null || true
  for _ in $(seq 30); do pgrep -u bench >/dev/null || break; sleep 0.5; done
}

start_entry() { # start_entry <ID> [WORKERS] [DIR override]
  local id="$1" workers="${2:-}" dir
  entry "$id"; dir="${3:-$DIR}"
  stop_entry
  sync; echo 3 > /proc/sys/vm/drop_caches
  rm -rf "$RUN"; mkdir -p "$RUN"
  cp /srv/bench/seed/feed.db "$RUN/feed.db"
  [ "$(sha256sum < "$RUN/feed.db" | cut -d' ' -f1)" = "$(cat /srv/bench/seed/feed.db.sha256)" ] \
    || { echo '{"error":"seed copy sha256 mismatch"}'; exit 1; }
  chown -R bench:bench "$RUN"
  restore_toolchain "$id"
  # S1 and S2 always start from their own Caddyfile; the sweep adds `num N` to its worker block
  if [ "$KIND" = symfony ]; then
    cp "$ORIG/$id.Caddyfile" "$dir/Caddyfile"
    if [ -n "$workers" ]; then
      sed -i "s#^\t\t\tfile ./public/index.php\$#\t\t\tfile ./public/index.php\n\t\t\tnum $workers#" "$dir/Caddyfile"
      grep -q "^			num $workers\$" "$dir/Caddyfile" || { echo '{"error":"worker patch failed"}'; exit 1; }
    fi
  fi
  local envs=(--setenv=SQLITE_PATH="$RUN/feed.db" --setenv=JWT_SECRET="$JWT_SECRET" --setenv=HOST=0.0.0.0
              --setenv=PORT=80 --setenv=HOME=/home/bench --setenv=PATH=/usr/local/bin:/usr/bin:/bin)
  [ "$KIND" = laravel ] && [ -n "$workers" ] && envs+=(--setenv=WORKERS="$workers")
  systemd-run --quiet --collect --unit="$UNIT" --uid=bench --gid=bench --working-directory="$dir" \
    -p MemoryMax=2G -p MemorySwapMax=0 -p LimitNOFILE=65535 -p AmbientCapabilities=CAP_NET_BIND_SERVICE \
    -p TimeoutStopSec=15 -p StandardOutput=append:"$RUN/server.log" -p StandardError=append:"$RUN/server.log" \
    "${envs[@]}" /bin/bash "$dir/start.sh"
  local t0 healthy=false
  t0=$(date +%s.%N)
  for _ in $(seq 120); do
    if curl -sf -m 2 http://127.0.0.1/health >/dev/null; then healthy=true; break; fi
    sleep 0.5
  done
  local up; up=$(awk "BEGIN { printf \"%.3f\", $(date +%s.%N) - $t0 }")
  $healthy || { echo "{\"error\":\"no healthy /health after 60 s\",\"log\":$(tail -20 "$RUN/server.log" | jq -Rs .)}"; exit 1; }
  # Idle: under 2% CPU for 10 s (up to 6 tries)
  local busy
  for _ in 1 2 3 4 5 6; do
    busy=$(cpu_busy_pct 10)
    [ "$(echo "$busy < 2" | bc)" = 1 ] && break
  done
  echo "{\"entry\":\"$id\",\"workers\":\"${workers:-shipped}\",\"healthy_after_s\":$up,\"idle_busy_pct\":$busy,\"idle_ok\":$([ "$(echo "$busy < 2" | bc)" = 1 ] && echo true || echo false)}"
}

cg() {
  local usage peak
  usage=$(awk '$1 == "usage_usec" { print $2 }' "$CG/cpu.stat")
  peak=$(cat "$CG/memory.peak" 2>/dev/null || echo null)
  echo "{\"usage_usec\":$usage,\"memory_peak_bytes\":$peak,\"memory_current_bytes\":$(cat "$CG/memory.current"),\"t\":$(date +%s.%N)}"
}

setup() {
  log "setup: packages"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q --no-install-recommends ca-certificates curl jq bc nodejs sqlite3 openssl git rsync \
    bpftrace python3 >/dev/null
  id bench >/dev/null 2>&1 || useradd -m -s /bin/bash bench
  mkdir -p "$TOOLCHAINS" "$ORIG" /srv/bench/seed
  chown -R bench:bench "$REPO"
  local id try ok
  for id in $(ids); do
    entry "$id"
    log "setup: $id install.sh"
    # The entries' install.sh download from GitHub: up to 3 tries, for its transient errors
    ok=false
    for try in 1 2 3; do
      if bash "$DIR/install.sh" >> "/srv/bench/install-$id.log" 2>&1; then ok=true; break; fi
      log "setup: $id install.sh failed (try $try)"; sleep 20
    done
    $ok || { tail -30 "/srv/bench/install-$id.log"; exit 1; }
    [ "$KIND" = rust ] || tar -C / -cf "$TOOLCHAINS/$id.tar" $(toolchain_paths)
  done
  for id in $(ids); do
    entry "$id"
    restore_toolchain "$id"
    log "setup: $id build.sh"
    ok=false
    for try in 1 2 3; do
      if runuser -u bench -- bash -lc "cd '$DIR' && bash build.sh" >> "/srv/bench/build-$id.log" 2>&1; then ok=true; break; fi
      log "setup: $id build.sh failed (try $try)"; sleep 20
    done
    $ok || { tail -30 "/srv/bench/build-$id.log"; exit 1; }
    [ "$KIND" = symfony ] && cp "$DIR/Caddyfile" "$ORIG/$id.Caddyfile"
  done
  log "setup: seed"
  runuser -u bench -- bash "$REPO/seed/make-seed.sh" > /srv/bench/seed.log 2>&1 || { tail /srv/bench/seed.log; exit 1; }
  tail -1 /srv/bench/seed.log
  grep -q '^OK:' /srv/bench/seed.log
  cp "$REPO/seed/feed.db" /srv/bench/seed/feed.db
  sha256sum < /srv/bench/seed/feed.db | cut -d' ' -f1 > /srv/bench/seed/feed.db.sha256
  log "setup: done"
}

case "${1:-}" in
  setup) setup ;;
  start) start_entry "$2" "${3:-}" ;;
  start-dir) start_entry "$2" "" "$3" ;;
  stop)
    stop_entry
    [ -n "${2:-}" ] && [ -f "$RUN/server.log" ] && cat "$RUN/server.log" >> "$2"
    true ;;
  cg) cg ;;
  test)
    out="$(start_entry "$2")"; echo "$out" >&2
    entry "$2"
    JWT_SECRET="$JWT_SECRET" bash "$REPO/test/test.sh" http://127.0.0.1 > "/srv/bench/test-$2.log" 2>&1 || true
    stop_entry
    tail -1 "/srv/bench/test-$2.log" ;;
  audit) shift; entry "$1"; restore_toolchain "$1"; bash "$REPO/bench/audit/audit.sh" "$1" "$DIR" "$KIND" "$2" ;;
  info)
    jq -n --arg lscpu "$(lscpu)" --arg uname "$(uname -a)" --arg os "$(. /etc/os-release; echo "$PRETTY_NAME")" \
      --arg nproc "$(nproc)" --arg mem "$(free -b | awk '/Mem:/ {print $2}')" \
      --arg imds "$(TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60'); \
                    for k in instance-id instance-type ami-id placement/availability-zone; do \
                      echo "$k=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/$k)"; done)" \
      --arg tools "$(for id in $(ids); do entry "$id"; restore_toolchain "$id"; \
                      case $KIND in rust) echo "$id: $(rustc --version)";; *-swoole) echo "$id: PHP $(php -r 'echo PHP_VERSION;'), Swoole $(php -r 'echo phpversion("swoole");')";; *-react) echo "$id: PHP $(php -r 'echo PHP_VERSION;'), ev $(php -r 'echo phpversion("ev");')";; *) echo "$id: $(frankenphp version) sha256=$(sha256sum /usr/local/bin/frankenphp | cut -c1-64)";; esac; done)" \
      '{lscpu:$lscpu, uname:$uname, os:$os, nproc:$nproc, mem_bytes:$mem, imds:$imds, toolchains:$tools}' ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
