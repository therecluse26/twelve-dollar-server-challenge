#!/usr/bin/env bash
# sys.sh <image> <entry folder> <id>: as prof.sh, then counts system calls per request by name (perf stat, 30 s of
# bench/sat.js at 32 VUs after a 20 s warm-up). Output in out/<id>/syscalls.txt.
set -euo pipefail
IMG="$1" ENTRY="$2" ID="$3"
P="$(cd "$(dirname "$0")" && pwd)" REPO="$(cd "$(dirname "$0")/../.." && pwd)" K6="${K6:-k6}"
O="${OUT:-$REPO/results/h2h/profile}/$ID"; mkdir -p "$O"; chmod 777 "$O"; C="sys-$ID"
docker rm -f "$C" >/dev/null 2>&1 || true
docker run -d --privileged --name "$C" -v "$REPO:/repo:ro" -v "$O:/out" "$IMG" sleep infinity >/dev/null
docker exec -i -e LIBSQLITE3_FLAGS="${LIBSQLITE3_FLAGS:-}" "$C" bash -s "$ENTRY" <<'IN'
set -euo pipefail
cd /repo/submissions/"$1" && git -c safe.directory=/repo ls-files -z --cached --others --exclude-standard . | tar --null -T - -cf - | (mkdir -p /app && tar -C /app -xf -)
rm -rf /app/vendor /app/target
cp /repo/seed/feed.db /tmp/feed.db; chown -R bench:bench /app /tmp/feed.db
runuser -u bench -- bash -lc "cd /app && bash build.sh" > /tmp/build.log 2>&1 || { tail -20 /tmp/build.log; exit 1; }
IN
docker exec -d "$C" runuser -u bench -- env SQLITE_PATH=/tmp/feed.db JWT_SECRET=twelve-dollar-challenge HOST=0.0.0.0 PORT=3000 \
  taskset -c 2 bash -c "cd /app && exec bash start.sh > /tmp/server.log 2>&1"
IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$C")
for _ in $(seq 120); do curl -sf -o /dev/null "http://$IP:3000/health" && break; sleep 0.5; done
PID=$(docker exec "$C" pgrep -u bench -o)
k6r() { taskset -c 4-11 "$K6" run -q -e BASE_URL="http://$IP:3000" -e TOKENS="$REPO/seed/tokens.json" -e VUS=32 -e DURATION="$1" "${@:2}" "$REPO/bench/sat.js" > /dev/null 2>&1; }
k6r 20s --summary-mode=disabled
reqs() { docker exec "$C" bash -c "grep -c . /dev/null" >/dev/null; }
k6r 40s --summary-export "$O/sys-k6.json" & K=$!
sleep 5
docker exec "$C" bash -c "taskset -c 3 /usr/lib/linux-tools-*/perf stat -x, -e 'syscalls:sys_enter_*' -p $PID -- sleep 30 2> /out/syscalls.csv"
wait $K || true
docker rm -f "$C" >/dev/null
python3 - "$O" <<'PY'
import json, sys, csv
o = sys.argv[1]; rate = json.load(open(f'{o}/sys-k6.json'))['metrics']['http_reqs']['rate']; n = rate * 30
rows = [(int(r[0]), r[2].split(':sys_enter_')[-1]) for r in csv.reader(open(f'{o}/syscalls.csv')) if r and r[0].isdigit() and int(r[0]) > 0]
rows.sort(reverse=True)
with open(f'{o}/syscalls.txt', 'w') as f:
    print(f'{sum(c for c, _ in rows) / n:.2f} system calls per request ({rate:.0f} req/s, 30 s)', file=f)
    for c, s in rows[:12]: print(f'  {c / n:6.2f}  {s}', file=f)
print(open(f'{o}/syscalls.txt').read())
PY
