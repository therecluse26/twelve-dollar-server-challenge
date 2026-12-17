#!/usr/bin/env bash
# prof.sh <image> <entry folder> <id>: builds the entry in a fresh privileged container, runs it pinned to CPU 2, puts
# bench/sat.js at 32 VUs on it from the host (k6 pinned to CPUs 4-11), measures server CPU per request (cgroup), then
# records a 30 s perf profile of the server process. Output in out/<id>/.
set -euo pipefail
IMG="$1" ENTRY="$2" ID="$3"
P="$(cd "$(dirname "$0")" && pwd)" REPO="$(cd "$(dirname "$0")/../.." && pwd)" K6="${K6:-k6}"
O="${OUT:-$REPO/results/h2h/profile}/$ID"; rm -rf "$O"; mkdir -p "$O"; chmod 777 "$O"; C="prof-$ID"
docker rm -f "$C" >/dev/null 2>&1 || true
docker run -d --privileged --name "$C" -v "$REPO:/repo:ro" -v "$O:/out" "$IMG" sleep infinity >/dev/null
docker exec -i -e LIBSQLITE3_FLAGS="${LIBSQLITE3_FLAGS:-}" "$C" bash -s "$ENTRY" <<'IN'
set -euo pipefail
cd /repo/submissions/"$1" && git -c safe.directory=/repo ls-files -z --cached --others --exclude-standard . | tar --null -T - -cf - | (mkdir -p /app && tar -C /app -xf -)
rm -rf /app/vendor /app/target
[ -d /app/php.d ] && printf 'opcache.jit_debug=0x10\n' > /app/php.d/zz-perf-map.ini   # perf map for JIT code only
cp /repo/seed/feed.db /tmp/feed.db; chown -R bench:bench /app /tmp/feed.db
runuser -u bench -- bash -lc "cd /app && bash build.sh" > /out/build.log 2>&1 || { tail -20 /out/build.log; exit 1; }
IN
docker exec -d "$C" runuser -u bench -- env SQLITE_PATH=/tmp/feed.db JWT_SECRET=twelve-dollar-challenge HOST=0.0.0.0 PORT=3000 \
  taskset -c 2 bash -c "cd /app && exec bash start.sh > /out/server.log 2>&1"
IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$C")
for _ in $(seq 120); do curl -sf -o /dev/null "http://$IP:3000/health" && break; sleep 0.5; done
PID=$(docker exec "$C" pgrep -u bench -o); docker exec "$C" ps -o pid,nlwp,psr,args -p "$PID" | cut -c1-120 | tee "$O/process.txt"
k6r() { taskset -c 4-11 "$K6" run -q -e BASE_URL="http://$IP:3000" -e TOKENS="$REPO/seed/tokens.json" -e VUS=32 -e DURATION="$1" "${@:2}" "$REPO/bench/sat.js" > /dev/null 2>&1; }
usec() { docker exec "$C" awk '/^usage_usec/ {print $2}' /sys/fs/cgroup/cpu.stat; }
u0=$(usec); k6r 90s --summary-export "$O/cold.json"; u1=$(usec)    # as on AWS so far: no warm-up
u2=$(usec); k6r 60s --summary-export "$O/warm.json"; u3=$(usec)    # after 90 s of load
python3 - "$O" "$u0" "$u1" "$u2" "$u3" <<'PY' | tee "$O/cpu.txt"
import json, sys
o, u = sys.argv[1], [int(x) for x in sys.argv[2:]]
for name, a, b in (('cold 90 s', u[0], u[1]), ('warm 60 s', u[2], u[3])):
    m = json.load(open(f"{o}/{name.split()[0]}.json"))['metrics']; n = m['http_reqs']['count']
    print(f"{name}: req/s {m['http_reqs']['rate']:.0f}  failed {100 * m['http_req_failed']['value']:.2f}%  cpu {(b - a) / n:.1f} us/req  ({n} requests)")
PY
k6r 45s --summary-mode=disabled & K=$!
sleep 10
docker exec "$C" bash -c "taskset -c 3 /usr/lib/linux-tools-*/perf record -q -F 1999 -p $PID -o /tmp/perf.data -- sleep 30 2>/dev/null; \
  /usr/lib/linux-tools-*/perf report -i /tmp/perf.data --stdio --sort dso --percent-limit 0.3 2>/dev/null > /out/by-dso.txt; \
  /usr/lib/linux-tools-*/perf report -i /tmp/perf.data --stdio --sort dso,sym --percent-limit 0 2>/dev/null > /out/by-sym.txt; \
  /usr/lib/linux-tools-*/perf report -i /tmp/perf.data --stdio --sort sym --percent-limit 0 -F overhead,sym 2>/dev/null > /out/all-sym.txt"
wait $K || true
docker rm -f "$C" >/dev/null
grep -E '^ +[0-9]' "$O/by-dso.txt" | head -12
