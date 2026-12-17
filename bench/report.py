#!/usr/bin/env python3
"""Builds the tables of RESULTS.md from results/round-N/ (METHODOLOGY.md): medians of the rounds, with min and max,
and every round's own numbers. Prints Markdown.

    python3 bench/report.py results/round-1 results/round-2 results/round-3 > results/tables.md
"""
import json
import statistics
import sys
from pathlib import Path

ORDER = ['S1', 'S1*', 'S2', 'Ssw', 'Sre', 'L0', 'L1', 'L2', 'L2sw', 'R1', 'R2', 'A1', 'A2', 'A3']
NAMES = {
    'S1': 'S1 Symfony, raw SQL (his)', 'S1*': 'S1* Symfony, raw SQL (his), best workers',
    'S2': 'S2 Symfony, Doctrine ORM', 'L0': 'L0 Laravel, Eloquent (his)', 'L1': 'L1 Laravel tuned, Eloquent',
    'L2': 'L2 Laravel tuned, raw SQL', 'R1': 'R1 Laravel Rust, ORM (his)', 'R2': 'R2 Laravel Rust, raw SQL',
    'A1': 'A1 Axum, raw SQL', 'A2': 'A2 Axum, SeaORM', 'A3': 'A3 Axum, Diesel',
    'Ssw': 'Ssw Symfony on Swoole, raw SQL (his)', 'L2sw': 'L2sw Laravel on Octane Swoole, raw SQL',
    'Sre': 'Sre Symfony on ReactPHP, raw SQL (his)',
}
rounds = [Path(p) for p in sys.argv[1:]]
RN = [r.name.replace('round-', 'R') for r in rounds]


def runs(r):
    f = r / 'runs.jsonl'
    return [json.loads(line) for line in f.read_text().splitlines()] if f.exists() else []


def load(r, name):
    f = r / name
    return json.loads(f.read_text()) if f.exists() else {}


def fmt(v, digits=0):
    if v is None:
        return '–'
    if isinstance(v, str):
        return v
    return f'{v:,.{digits}f}'


def mmm(values, digits=0):
    vals = [v for v in values if v is not None]
    if not vals:
        return '–', '–', '–'
    return fmt(statistics.median(vals), digits), fmt(min(vals), digits), fmt(max(vals), digits)


def pct(v):
    return v if v == '–' else v + '%'


def spread(values):
    vals = [v for v in values if v is not None]
    if len(vals) < 2 or statistics.median(vals) == 0:
        return None
    return (max(vals) - min(vals)) / statistics.median(vals)


def table(header, rows):
    out = ['| ' + ' | '.join(header) + ' |', '|' + '|'.join('---' if i == 0 else '--:' for i in range(len(header))) + '|']
    out += ['| ' + ' | '.join(str(c) for c in row) + ' |' for row in rows]
    return '\n'.join(out)


def entries_present(kind):
    seen = {rec['entry'] for r in rounds for rec in runs(r) if rec['kind'] == kind}
    return [e for e in ORDER if e in seen]


out = []
R = {r: runs(r) for r in rounds}

# ------------------------------------------------------------------ score
scores = {r: load(r, 'scores.json') for r in rounds}
rows, flags = [], []
for e in [e for e in ORDER if any(e in scores[r] for r in rounds)]:
    vals = [scores[r].get(e, {}).get('score') for r in rounds]
    med, lo, hi = mmm(vals)
    capped = any(scores[r].get(e, {}).get('capped') for r in rounds)
    sp = spread(vals)
    if sp is not None and sp > 0.10:
        flags.append(f'{e} score spread {sp:.0%}')
    conf = [x for r in rounds for x in R[r] if x['kind'] == 'confirm' and x['entry'] == e and x.get('passed')
            and x['users'] == scores[r].get(e, {}).get('score')]
    rows.append([NAMES[e], med + (' (≥ cap)' if capped else ''), lo, hi] + [fmt(v) for v in vals]
                + [mmm([x.get('rps') for x in conf])[0], pct(mmm([x.get('server_cpu_pct') for x in conf])[0]),
                   mmm([x['memory_peak_bytes'] / 2**20 if x.get('memory_peak_bytes') else None for x in conf])[0]])
if rows:  # a batch without the score phase has none
    out.append('## The challenge score (users passing the 5-minute hold)\n')
    out.append(table(['Entry', 'Median', 'Min', 'Max'] + RN + ['req/s at the score', 'server CPU at the score',
                                                               'peak memory MiB at the score'], rows))

# ------------------------------------------------------------------ saturation
out.append('\n## Saturated throughput (bench/sat.js, no think time, 90 s measured)\n')
for vus in (32, 64):
    rows = []
    for e in entries_present('sat'):
        recs = {r: next((x for x in R[r] if x['kind'] == 'sat' and x['entry'] == e and x['vus'] == vus), None)
                for r in rounds}
        rps = [recs[r]['rps'] if recs[r] else None for r in rounds]
        if vus == 32:
            sp = spread(rps)
            if sp is not None and sp > 0.10:
                flags.append(f'{e} sat32 spread {sp:.0%}')
        med, lo, hi = mmm(rps)
        p = lambda k: mmm([recs[r][k] if recs[r] else None for r in rounds], 1)[0]
        err = mmm([100 * recs[r]['failed_rate'] if recs[r] else None for r in rounds], 2)[0]
        rows.append([NAMES[e], med, lo, hi] + [fmt(v) for v in rps] + [p('p50'), p('p95'), p('p99'), pct(err)])
    out.append(f'### {vus} VUs\n')
    out.append(table(['Entry', 'req/s median', 'min', 'max'] + RN + ['p50 ms', 'p95 ms', 'p99 ms', 'errors'], rows))
    out.append('')

# ------------------------------------------------------------------ CPU per request, memory
out.append('## CPU per request and peak memory (32-VU saturation run)\n')
rows = []
for e in entries_present('sat'):
    recs = [next((x for x in R[r] if x['kind'] == 'sat' and x['entry'] == e and x['vus'] == 32), None) for r in rounds]
    cpu = mmm([x['cpu_usec_per_req'] if x else None for x in recs], 0)
    srv = mmm([x['server_cpu_pct'] if x else None for x in recs], 0)
    mem = mmm([x['memory_peak_bytes'] / 2**20 if x and x['memory_peak_bytes'] else None for x in recs], 0)
    rows.append([NAMES[e], cpu[0], f'{cpu[1]}–{cpu[2]}', pct(srv[0]), mem[0], f'{mem[1]}–{mem[2]}'])
out.append(table(['Entry', 'CPU µs/request (median)', 'range', 'server CPU use', 'peak memory MiB (median)', 'range'],
                 rows))

# ------------------------------------------------------------------ fixed rate
if entries_present('rate'):  # a batch without the fixed-rate phase has none
    out.append('\n## Latency at a fixed request rate (bench/rate.js, 2 minutes)\n')
    rates = [load(r, 'rate.json').get('rps') for r in rounds]
    out.append('Rate per round (50% of the slowest entry\'s saturated req/s at 32 VUs): '
               + ', '.join(f'{n}: {fmt(v)} req/s' for n, v in zip(RN, rates)) + '\n')
    rows = []
    for e in entries_present('rate'):
        recs = [next((x for x in R[r] if x['kind'] == 'rate' and x['entry'] == e), None) for r in rounds]
        g = lambda k: mmm([x[k] if x else None for x in recs], 1)
        rows.append([NAMES[e], g('p50')[0], g('p95')[0], f"{g('p95')[1]}–{g('p95')[2]}", g('p99')[0],
                     f"{g('p99')[1]}–{g('p99')[2]}", pct(mmm([100 * x['failed_rate'] if x else None for x in recs], 2)[0]),
                     g('rps')[0]])
    out.append(table(['Entry', 'p50 ms', 'p95 ms', 'p95 range', 'p99 ms', 'p99 range', 'errors', 'achieved req/s'], rows))

# ------------------------------------------------------------------ worker sweep
rows = []
for e in ['S1', 'S2', 'L1', 'L2']:
    sw = [load(r, 'sweep.json') for r in rounds]
    if not any(e in s.get('req_per_s', {}) for s in sw):
        continue
    for r, s in zip(RN, sw):
        v = s.get('req_per_s', {}).get(e, {})
        rows.append([NAMES[e], r, fmt(v.get('1')), fmt(v.get('2')), fmt(v.get('4')), s.get('best', {}).get(e, '–')])
if rows:  # a batch without a sweep has none
    out.append('\n## Worker sweep (32 VUs, 60 s, req/s)\n')
    out.append(table(['Entry', 'Round', '1 worker', '2 workers', '4 workers', 'best'], rows))

# ------------------------------------------------------------------ search steps
if any(scores[r] for r in rounds):  # a batch without the score phase has none
    out.append('\n## Score search steps (users: pass or FAIL)\n')
    rows = []
    for e in [e for e in ORDER if any(e in scores[r] for r in rounds)]:
        for r, n in zip(rounds, RN):
            s = scores[r].get(e)
            if s:
                steps = ', '.join(f"{u:,} {'pass' if ok else ('FAIL' if ok is False else 'error')}" for u, ok in s['search'])
                rows.append([NAMES[e], n, steps, fmt(s['score']), s['confirm_tries']])
    out.append(table(['Entry', 'Round', 'Search steps', 'Score', 'Confirm runs'], rows))

# ------------------------------------------------------------------ validity
out.append('\n## Validity checks\n')
k6max = max(((x['k6_cpu']['mean'], x['label']) for r in rounds for x in R[r] if 'k6_cpu' in x), default=(0, '–'))
idle_bad = [x['label'] for r in rounds for x in R[r] if x.get('start', {}).get('idle_ok') is False]
failed = [(r.name, x['label'], x.get('error', x.get('reason', ''))[:200]) for r in rounds for x in R[r]
          if x['kind'] in ('failed', 'excluded')]
out.append(f'- Highest mean k6-box CPU in any run: {k6max[0]}% ({k6max[1]}). Runs above 70% are invalid: '
           + (', '.join(x['label'] for r in rounds for x in R[r] if x.get('k6_cpu', {}).get('mean', 0) > 70) or 'none') + '.')
out.append(f'- Runs whose server wasn\'t idle (< 2% CPU) before the measurement: {", ".join(idle_bad) or "none"}.')
out.append(f'- Spread over 10% between rounds (METHODOLOGY.md: 2 more rounds): {"; ".join(flags) or "none"}.')
out.append('- Failed or excluded runs: ' + ('none.' if not failed else ''))
for f in failed:
    out.append(f'  - {f[0]} `{f[1]}`: ' + str(f[2]).strip().splitlines()[0])
print('\n'.join(out))
