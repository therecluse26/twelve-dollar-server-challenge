#!/usr/bin/env python3
"""Writes the results as CSV files, one row per entry and round, for the findings dashboard and for anyone who wants
the numbers in a spreadsheet. Reads results/round-N/ and each later batch's results/<batch>/round-N/ (METHODOLOGY.md).

    python3 bench/export.py results/export
"""
import csv
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / 'results' / 'export')
OUT.mkdir(parents=True, exist_ok=True)
NAMES = {
    'S1': 'Symfony, raw SQL (his)', 'S1*': 'Symfony, raw SQL (his), best workers', 'S2': 'Symfony, Doctrine ORM',
    'Ssw': 'Symfony on Swoole, raw SQL (his)', 'Sre': 'Symfony on ReactPHP, raw SQL (his)', 'L0': 'Laravel, Eloquent (his)', 'L1': 'Laravel tuned, Eloquent',
    'L2': 'Laravel tuned, raw SQL', 'L2sw': 'Laravel on Octane Swoole, raw SQL', 'R1': 'Laravel Rust, ORM (his)',
    'R2': 'Laravel Rust, raw SQL', 'A1': 'Axum, raw SQL', 'A2': 'Axum, SeaORM', 'A3': 'Axum, Diesel',
}
SERVER = {'S1': 'FrankenPHP', 'S1*': 'FrankenPHP', 'S2': 'FrankenPHP', 'L0': 'FrankenPHP', 'L1': 'FrankenPHP',
          'L2': 'FrankenPHP', 'Ssw': 'Swoole', 'L2sw': 'Swoole', 'Sre': 'ReactPHP', 'R1': 'Laravel Rust', 'R2': 'Laravel Rust',
          'A1': 'Axum', 'A2': 'Axum', 'A3': 'Axum'}


def rounds():
    for batch, base in (('main', ROOT / 'results'), ('swoole', ROOT / 'results' / 'swoole'), ('react', ROOT / 'results' / 'react'), ('h2h', ROOT / 'results' / 'h2h'), ('axum', ROOT / 'results' / 'axum')):
        for d in sorted(base.glob('round-*')):
            if (d / 'runs.jsonl').exists():
                yield batch, int(d.name.split('-')[1]), d


def runs(d):
    return [json.loads(line) for line in (d / 'runs.jsonl').read_text().splitlines()]


def write(name, header, rows):
    with open(OUT / name, 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)
    print(f'{name}: {len(rows)} rows')


scores, sat, rate, steps = [], [], [], []
for batch, n, d in rounds():
    rr = runs(d)
    sc = json.loads((d / 'scores.json').read_text()) if (d / 'scores.json').exists() else {}
    for e, s in sc.items():
        conf = next((x for x in rr if x['kind'] == 'confirm' and x['entry'] == e and x.get('passed')
                     and x['users'] == s['score']), {})
        sat32 = next((x for x in rr if x['kind'] == 'sat' and x['entry'] == e and x['vus'] == 32), {})
        scores.append([batch, n, e, NAMES.get(e, e), SERVER.get(e, ''), sat32.get('workers') or '', s['score'],
                       s['confirm_tries'], conf.get('rps'), conf.get('p95'), conf.get('p99'),
                       conf.get('server_cpu_pct'),
                       round(conf['memory_peak_bytes'] / 2**20) if conf.get('memory_peak_bytes') else None])
    for x in rr:
        if x['kind'] == 'sat':
            sat.append([batch, n, x['entry'], NAMES.get(x['entry'], x['entry']), SERVER.get(x['entry'], ''),
                        x.get('workers') or '', x['vus'], x['rps'], x['p50'], x['p95'], x['p99'],
                        x['cpu_usec_per_req'], x['server_cpu_pct'], round(x['memory_peak_bytes'] / 2**20),
                        round(100 * x['failed_rate'], 3), x['k6_cpu']['mean']])
        elif x['kind'] in ('step', 'confirm'):
            steps.append([batch, n, x['entry'], NAMES.get(x['entry'], x['entry']), x.get('workers') or '', x['kind'],
                          x['users'], 'pass' if x['passed'] else 'fail', x['rps'], x['p95'], x['p99'],
                          round(100 * x['failed_rate'], 3), x.get('server_cpu_pct'),
                          round(x['memory_peak_bytes'] / 2**20) if x.get('memory_peak_bytes') else None])
        elif x['kind'] == 'failed' and x['label'].startswith(('step-', 'confirm-')):
            # A run that couldn't finish: the server stopped (its cgroup was gone), as when S1 is killed for memory
            kind, rest = x['label'].split('-', 1)
            entry, users = rest.rsplit('-', 1)
            e, _, w = entry.partition('@')
            steps.append([batch, n, e, NAMES.get(e, e), w.rstrip('w'), kind, int(users.rstrip('u')),
                          'server stopped', None, None, None, None, None, None])
        elif x['kind'] == 'rate':
            rate.append([batch, n, x['entry'], NAMES.get(x['entry'], x['entry']), SERVER.get(x['entry'], ''),
                         x['target_rps'], x['rps'], x['p50'], x['p95'], x['p99'], round(100 * x['failed_rate'], 3)])

write('scores.csv', ['batch', 'round', 'entry', 'name', 'server', 'workers', 'users', 'confirm_runs',
                     'req_per_s_at_score', 'p95_ms_at_score', 'p99_ms_at_score', 'server_cpu_pct_at_score',
                     'peak_memory_mib_at_score'], scores)
write('saturation.csv', ['batch', 'round', 'entry', 'name', 'server', 'workers', 'vus', 'req_per_s', 'p50_ms',
                         'p95_ms', 'p99_ms', 'cpu_usec_per_req', 'server_cpu_pct', 'peak_memory_mib', 'error_pct',
                         'k6_box_cpu_pct'], sat)
write('fixed_rate.csv', ['batch', 'round', 'entry', 'name', 'server', 'target_req_per_s', 'req_per_s', 'p50_ms',
                         'p95_ms', 'p99_ms', 'error_pct'], rate)
write('search_steps.csv', ['batch', 'round', 'entry', 'name', 'workers', 'run', 'users', 'result', 'req_per_s',
                           'p95_ms', 'p99_ms', 'error_pct', 'server_cpu_pct', 'peak_memory_mib'], steps)
