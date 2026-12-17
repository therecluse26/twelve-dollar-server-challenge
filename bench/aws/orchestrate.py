#!/usr/bin/env python3
"""One round of the benchmark (METHODOLOGY.md), run on the k6 box. Drives the server over SSH (server.sh), runs k6
locally, and writes everything to OUT (results/round-N/).

    orchestrate.py --round N --server IP --key KEY --out DIR [--local-ips a,b,c] [--pilot] [--skip rate,score]

--pilot: an unscored check of the harness (fewer entries, short runs). Its results go to results/pilot/.
"""
import argparse
import json
import re
import math
import os
import random
import shlex
import subprocess
import sys
import threading
import time
from pathlib import Path

REPO = Path('/srv/bench/repo')
K6 = '/opt/k6/k6'
SERVER_SH = '/srv/bench/repo/bench/aws/server.sh'
TOKENS = '/srv/bench/tokens.json'
REQ_PER_USER = 0.098  # bench/load.js's req/s per user (README, METHODOLOGY.md)
MAX_USERS = 64000

ap = argparse.ArgumentParser()
ap.add_argument('--round', type=int, required=True)
ap.add_argument('--server', required=True)
ap.add_argument('--key', required=True)
ap.add_argument('--out', required=True)
ap.add_argument('--local-ips', default='')
ap.add_argument('--pilot', action='store_true')
ap.add_argument('--skip-setup', action='store_true')
# Phases a batch leaves out (METHODOLOGY.md names them per batch): rate, score
ap.add_argument('--skip', default='')
args = ap.parse_args()
OUT = Path(args.out)
OUT.mkdir(parents=True, exist_ok=True)
for d in ('k6', 'audit', 'logs'):
    (OUT / d).mkdir(exist_ok=True)
BASE_URL = f'http://{args.server}'
SKIP = set(filter(None, args.skip.split(',')))
T0 = time.time()

# Durations (METHODOLOGY.md); the pilot only checks that every step works
D = dict(sweep_warm='20s', sweep='60s', sat_warm='20s', sat='90s', rate_warm='20s', rate='2m',
         step_ramp='30s', step_hold='60s', confirm_warm_users=1000, confirm_warm='90s', confirm_warm_ramp='30s')
if args.pilot:
    D.update(sweep_warm='10s', sweep='20s', sat_warm='10s', sat='30s', rate_warm='10s', rate='30s',
             step_ramp='15s', step_hold='30s', confirm_warm='20s', confirm_warm_ramp='10s')


def log(msg):
    line = f'[{time.strftime("%H:%M:%S", time.gmtime())} +{(time.time() - T0) / 60:.1f}m] {msg}'
    print(line, flush=True)
    with open(OUT / 'progress.log', 'a') as f:
        f.write(line + '\n')


def record(kind, **data):
    data.update(kind=kind, t=time.time())
    with open(OUT / 'runs.jsonl', 'a') as f:
        f.write(json.dumps(data) + '\n')


SSH = ['ssh', '-i', args.key, '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null',
       '-o', 'LogLevel=ERROR', '-o', 'ServerAliveInterval=30', '-o', 'ControlMaster=auto',
       '-o', 'ControlPath=/tmp/ssh-bench-%r@%h', '-o', 'ControlPersist=600', f'ubuntu@{args.server}']


def server(*cmd, check=True, timeout=None):
    full = SSH + ['sudo', 'bash', SERVER_SH] + [shlex.quote(str(c)) for c in cmd]
    for attempt in range(3):
        p = subprocess.run(full, capture_output=True, text=True, timeout=timeout)
        if p.returncode != 255:  # 255: ssh itself failed
            break
        log(f'ssh failed ({p.stderr.strip()}), retrying')
        time.sleep(10)
    if check and p.returncode != 0:
        raise RuntimeError(f'server {cmd}: rc={p.returncode}\n{p.stdout[-2000:]}\n{p.stderr[-2000:]}')
    return p.stdout


def scp_from(remote, local):
    subprocess.run(['scp', '-r', '-i', args.key, '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null',
                    '-o', 'LogLevel=ERROR', f'ubuntu@{args.server}:{remote}', str(local)], check=True)


class CpuSampler:
    """The k6 box's CPU use, every second, from /proc/stat."""

    def __init__(self):
        self.samples, self._stop = [], threading.Event()
        self._t = threading.Thread(target=self._run, daemon=True)

    @staticmethod
    def _read():
        v = list(map(int, open('/proc/stat').readline().split()[1:9]))
        return sum(v), v[3] + v[4]

    def _run(self):
        prev = self._read()
        while not self._stop.wait(1):
            cur = self._read()
            dt, di = cur[0] - prev[0], cur[1] - prev[1]
            if dt > 0:
                self.samples.append(round(100 * (dt - di) / dt, 1))
            prev = cur

    def __enter__(self):
        self._t.start()
        return self

    def __exit__(self, *exc):
        self._stop.set()
        self._t.join()

    def stats(self):
        s = self.samples or [0]
        return {'mean': round(sum(s) / len(s), 1), 'max': max(s), 'n': len(s)}


def k6(script, label, env, quiet=False, no_thresholds=False):
    """Runs k6; returns (exit code, summary dict or None, k6 box CPU stats)."""
    cmd = [K6, 'run', '-q', '-e', f'BASE_URL={BASE_URL}', '-e', f'TOKENS={TOKENS}']
    for k, v in env.items():
        cmd += ['-e', f'{k}={v}']
    if args.local_ips:
        cmd += ['--local-ips', args.local_ips]
    if no_thresholds:
        cmd += ['--no-thresholds']
    summary = OUT / 'k6' / f'{label}.summary.json'
    if quiet:
        # k6 v2 has no --no-summary (it exits at once with 'unknown flag'): this is its replacement
        cmd += ['--summary-mode=disabled']
    else:
        cmd += ['--summary-export', str(summary)]
    cmd.append(str(REPO / 'bench' / script))
    with CpuSampler() as cpu, open(OUT / 'k6' / f'{label}.txt', 'w') as out:
        rc = subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT).returncode
    squash_k6_log(OUT / 'k6' / f'{label}.txt')
    data = json.loads(summary.read_text()) if (not quiet and summary.exists()) else None
    return rc, data, cpu.stats()


def squash_k6_log(path):
    """k6 logs one warning per failed request: an overloaded run writes hundreds of thousands. Those lines become one
    count per kind of error (addresses, ports and ids replaced), with the first and last time each was seen. Every
    other line is kept as is. The summary JSON has the run's full metrics either way."""
    kinds, kept = {}, []
    with open(path, errors='replace') as f:
        for line in f:
            m = re.match(r'time="([^"]+)" level=warning msg="Request Failed" error="(.*)"\s*$', line)
            if not m:
                kept.append(line)
                continue
            err = re.sub(r'\d+\.\d+\.\d+\.\d+(:\d+)?', 'IP', m.group(2))
            err = re.sub(r'/posts/\d+', '/posts/ID', err)
            k = kinds.setdefault(err, [0, m.group(1), m.group(1)])
            k[0] += 1
            k[2] = m.group(1)
    if kinds:
        kept.append('\n# "Request Failed" warnings, counted by kind (bench/aws/orchestrate.py squash_k6_log)\n')
        for err, (n, first, last) in sorted(kinds.items(), key=lambda kv: -kv[1][0]):
            kept.append(f'# {n} x {err} (first {first}, last {last})\n')
        with open(path, 'w') as f:
            f.writelines(kept)


def metrics(summary):
    m = summary['metrics']
    d = m['http_req_duration']
    return {'reqs': m['http_reqs']['count'], 'rps': round(m['http_reqs']['rate'], 1),
            'p50': round(d['med'], 2), 'p95': round(d['p(95)'], 2), 'p99': round(d['p(99)'], 2),
            'max': round(d['max'], 2), 'avg': round(d['avg'], 2), 'failed_rate': m['http_req_failed']['value']}


class Run:
    """One fresh start of an entry on the server: the context manager stops it and keeps its log."""

    def __init__(self, entry, label):
        self.entry, self.label = entry, label

    def __enter__(self):
        out = server('start', self.entry['id'], self.entry['workers'] or '', check=False, timeout=300)
        try:
            self.start = json.loads(out.strip().splitlines()[-1])
        except Exception:
            self.start = {'error': out[-1000:]}
        if 'error' in self.start:
            server('stop', f'/srv/bench/logs/{self.label}.log', check=False)
            raise RuntimeError(f'{self.label}: start failed: {self.start}')
        return self

    def __exit__(self, *exc):
        server('stop', f'/srv/bench/logs/{self.label}.log', check=False)

    def cg(self):
        return json.loads(server('cg').strip())


def entry_label(e):
    return e['name'] + (f"@{e['workers']}w" if e['workers'] else '')


# ---------------------------------------------------------------- setup
rng = random.Random(f'round-{args.round}')
order_log = {'seed': f'round-{args.round}', 'python_random': 'random.Random(seed)', 'phases': {}}
ENTRIES = [line.split() for line in (REPO / 'bench' / 'entries.conf').read_text().splitlines()
           if line.strip() and not line.startswith('#')]
ENTRIES = {e[0]: {'id': e[0], 'dir': e[1], 'kind': e[2], 'sweep': e[3] == 'yes', 'shipped': e[4]} for e in ENTRIES}

server('mkdir', check=False)  # warms the SSH connection (prints usage)
if not args.skip_setup:
    log('setup (install, build, seed) on the server')
    setup_out = server('setup', timeout=4 * 3600)
    (OUT / 'logs' / 'setup.txt').write_text(setup_out)
subprocess.run(SSH + ['sudo', 'mkdir', '-p', '/srv/bench/logs'], check=True)
scp_from('/srv/bench/repo/seed/tokens.json', TOKENS)
(OUT / 'info-server.json').write_text(server('info'))
k6_info = {'k6': subprocess.run([K6, 'version'], capture_output=True, text=True).stdout.strip(),
           'lscpu': subprocess.run(['lscpu'], capture_output=True, text=True).stdout,
           'uname': os.uname().release, 'local_ips': args.local_ips}
(OUT / 'info-k6.json').write_text(json.dumps(k6_info, indent=2))

# ---------------------------------------------------------------- 42/42 on the server
tests = {}
for eid in ENTRIES:
    res = server('test', eid, check=False, timeout=600).strip()
    tests[eid] = res
    log(f'test {eid}: {res}')
(OUT / 'tests.json').write_text(json.dumps(tests, indent=2))
for eid, res in tests.items():
    if res != 'passed=42 failed=0':
        log(f'{eid} is not scored: {res}')
        record('excluded', entry=eid, reason=res)
        del ENTRIES[eid]

# ---------------------------------------------------------------- equivalence audit
for eid in ENTRIES:
    out = server('audit', eid, f'/srv/bench/audit-out', check=False, timeout=900)
    log(f'audit {eid}: {out.strip().splitlines()[-1] if out.strip() else "no output"}')
subprocess.run(SSH + ['sudo', 'chmod', '-R', 'a+rX', '/srv/bench/audit-out'], check=False)
scp_from('/srv/bench/audit-out/*', OUT / 'audit')

if args.pilot:  # the pilot tests and audits every entry, and measures 3 of them
    ENTRIES = {k: v for k, v in ENTRIES.items() if k in ('S1', 'L1', 'R2')}

# ---------------------------------------------------------------- worker sweep
sweep = {}
order = [(eid, w) for eid in ENTRIES if ENTRIES[eid]['sweep'] for w in ('1', '2', '4')]
rng.shuffle(order)
order_log['phases']['sweep'] = order
for eid, w in order:
    e = {**ENTRIES[eid], 'name': eid, 'workers': w}
    label = f'sweep-{eid}-{w}w'
    for attempt in (1, 2):  # a failed point is run once more, and listed in runs.jsonl either way
        try:
            with Run(e, label) as run:
                k6('sat.js', label + '-warm', {'VUS': 32, 'DURATION': D['sweep_warm']}, quiet=True)
                rc, s, cpu = k6('sat.js', label, {'VUS': 32, 'DURATION': D['sweep']})
            m = metrics(s)
            sweep.setdefault(eid, {})[w] = m['rps']
            record('sweep', entry=eid, workers=w, label=label, start=run.start, k6_exit=rc, k6_cpu=cpu,
                   attempt=attempt, **m)
            log(f'{label}: {m["rps"]} req/s p95={m["p95"]}ms k6cpu={cpu["mean"]}%')
            break
        except Exception as ex:
            record('failed', label=label, attempt=attempt, error=str(ex))
            log(f'{label} FAILED (attempt {attempt}): {ex}')
best = {}
for eid, by_w in sweep.items():
    top = max(by_w, key=by_w.get)
    # A setting within 2% of 2 workers counts as a tie, and the tie goes to 2 (METHODOLOGY.md)
    if '2' in by_w and by_w[top] <= by_w['2'] * 1.02:
        top = '2'
    best[eid] = top
(OUT / 'sweep.json').write_text(json.dumps({'req_per_s': sweep, 'best': best}, indent=2))
log(f'sweep best: {best}')

# The entries of the scored phases: S1 shipped (and S1* at its best if that isn't 2), the others at their best
SCORED = []
for eid, e in ENTRIES.items():
    if eid == 'S1':
        SCORED.append({**e, 'name': 'S1', 'workers': None})
        if best.get('S1', '2') != '2':
            SCORED.append({**e, 'name': 'S1*', 'workers': best['S1']})
    elif e['sweep']:
        w = best.get(eid, '2')
        # 2 is the shipped setting: S2 then runs its Caddyfile as is
        SCORED.append({**e, 'name': eid, 'workers': None if (w == '2' and e['kind'] == 'symfony') else w})
    else:
        SCORED.append({**e, 'name': eid, 'workers': None})


def shuffled(phase):
    lst = list(SCORED)
    rng.shuffle(lst)
    order_log['phases'][phase] = [entry_label(e) for e in lst]
    (OUT / 'order.json').write_text(json.dumps(order_log, indent=2))
    return lst


# ---------------------------------------------------------------- saturation
sat32 = {}
for e in shuffled('saturation'):
    for vus in (32, 64):
        label = f'sat-{entry_label(e)}-{vus}vu'.replace('*', 'star')
        try:
            with Run(e, label) as run:
                k6('sat.js', label + '-warm', {'VUS': vus, 'DURATION': D['sat_warm']}, quiet=True)
                cg0 = run.cg()
                rc, s, cpu = k6('sat.js', label, {'VUS': vus, 'DURATION': D['sat']})
                cg1 = run.cg()
            m = metrics(s)
            cpu_us_per_req = round((cg1['usage_usec'] - cg0['usage_usec']) / max(m['reqs'], 1), 1)
            server_cpu_pct = round(100 * (cg1['usage_usec'] - cg0['usage_usec']) / 1e6 / (cg1['t'] - cg0['t']), 1)
            record('sat', entry=e['name'], workers=e['workers'], vus=vus, label=label, start=run.start, k6_exit=rc,
                   k6_cpu=cpu, cpu_usec_per_req=cpu_us_per_req, server_cpu_pct=server_cpu_pct,
                   memory_peak_bytes=cg1['memory_peak_bytes'], **m)
            if vus == 32:
                sat32[e['name']] = m['rps']
            log(f'{label}: {m["rps"]} req/s p95={m["p95"]}ms {cpu_us_per_req}us/req '
                f'peak={cg1["memory_peak_bytes"] // 2**20}MiB k6cpu={cpu["mean"]}%')
        except Exception as ex:
            record('failed', label=label, error=str(ex))
            log(f'{label} FAILED: {ex}')

# ---------------------------------------------------------------- latency at a fixed rate
if sat32 and 'rate' not in SKIP:
    rate = round(0.5 * min(sat32.values()))
    (OUT / 'rate.json').write_text(json.dumps({'rps': rate, 'from_sat32': sat32}, indent=2))
    for e in shuffled('fixed-rate'):
        label = f'rate-{entry_label(e)}-{rate}rps'.replace('*', 'star')
        try:
            with Run(e, label) as run:
                k6('rate.js', label + '-warm', {'RPS': rate, 'DURATION': D['rate_warm']}, quiet=True)
                rc, s, cpu = k6('rate.js', label, {'RPS': rate, 'DURATION': D['rate']})
            m = metrics(s)
            record('rate', entry=e['name'], workers=e['workers'], target_rps=rate, label=label, start=run.start,
                   k6_exit=rc, k6_cpu=cpu, **m)
            log(f'{label}: p50={m["p50"]} p95={m["p95"]} p99={m["p99"]}ms ({m["rps"]} req/s) k6cpu={cpu["mean"]}%')
        except Exception as ex:
            record('failed', label=label, error=str(ex))
            log(f'{label} FAILED: {ex}')

# ---------------------------------------------------------------- the challenge score


def load_step(e, users, kind, warm=False):
    """One bench/load.js run on a fresh start: True when it passes load.js's thresholds."""
    label = f'{kind}-{entry_label(e)}-{users}u'.replace('*', 'star')
    env = {'VUS': users}
    if kind == 'step':
        env.update(RAMP_UP=D['step_ramp'], DURATION=D['step_hold'])
    elif args.pilot:
        env.update(RAMP_UP='15s', DURATION='45s')
    try:
        with Run(e, label) as run:
            if warm:  # the README's warm-up: 1,000 users for 2 minutes, not scored
                k6('load.js', label + '-warm', {'VUS': D['confirm_warm_users'], 'RAMP_UP': D['confirm_warm_ramp'],
                                                'DURATION': D['confirm_warm']}, quiet=True, no_thresholds=True)
            cg0 = run.cg()
            rc, s, cpu = k6('load.js', label, env)
            cg1 = run.cg()
    except Exception as ex:
        record('failed', label=label, error=str(ex))
        log(f'{label} FAILED to run: {ex}')
        return None
    m = metrics(s) if s else {}
    passed = rc == 0
    server_cpu_pct = round(100 * (cg1['usage_usec'] - cg0['usage_usec']) / 1e6 / (cg1['t'] - cg0['t']), 1)
    record(kind, entry=e['name'], workers=e['workers'], users=users, label=label, start=run.start, k6_exit=rc,
           passed=passed, k6_cpu=cpu, server_cpu_pct=server_cpu_pct, memory_peak_bytes=cg1['memory_peak_bytes'], **m)
    log(f'{label}: {"pass" if passed else "FAIL"} p95={m.get("p95")} p99={m.get("p99")} '
        f'err={m.get("failed_rate")} {m.get("rps")} req/s k6cpu={cpu["mean"]}%')
    return passed


scores = {}
for e in ([] if 'score' in SKIP else shuffled('score')):
    est = sat32.get(e['name'], 0) / REQ_PER_USER
    start = 2500
    while start * 2 <= est / 2 and start * 2 <= MAX_USERS:
        start *= 2
    steps = []

    def step(u):
        r = load_step(e, u, 'step')
        steps.append((u, r))
        return r

    lo, hi, u = 0, None, start
    while True:
        r = step(u)
        if r is None:
            hi = u
            break
        if r:
            lo = u
            if u >= MAX_USERS:
                break
            u = min(u * 2, MAX_USERS)
        else:
            if u == start and start > 2500:
                # The skipped-to first step failed: the full sequence from 2,500 (METHODOLOGY.md)
                start, u = 2500, 2500
                continue
            hi = u
            break
    while hi is not None and hi - lo > 250:
        mid = ((lo + hi) // 2) // 250 * 250
        if mid <= lo:
            break
        if step(mid):
            lo = mid
        else:
            hi = mid
    score, tries = None, 0
    target = lo
    # A failed confirm steps down 2.5% of the search's result, at least 250 users, up to 5 tries (METHODOLOGY.md)
    down = max(250, int(lo * 0.025) // 250 * 250)
    while target >= 250 and tries < 5:
        tries += 1
        if load_step(e, target, 'confirm', warm=True):
            score = target
            break
        target -= down
    scores[e['name']] = {'score': score, 'capped': lo >= MAX_USERS, 'search': steps, 'estimate': round(est),
                         'confirm_tries': tries}
    (OUT / 'scores.json').write_text(json.dumps(scores, indent=2))
    log(f'SCORE {entry_label(e)}: {score} users (search {steps})')

subprocess.run(SSH + ['sudo', 'chmod', '-R', 'a+rX', '/srv/bench/logs'], check=False)
scp_from('/srv/bench/logs/*', OUT / 'logs')
log('round done')
(OUT / 'DONE').write_text(time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
