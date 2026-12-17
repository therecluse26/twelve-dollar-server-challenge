#!/usr/bin/env python3
"""Writes summary.csv in results/h2h/profile (or in $OUT, for the entries given as arguments) from the perf outputs: each entry's shares of CPU by kind of work, the
share spent compiling SQL, and system calls per request. Shares: Rust from by-sym.txt (SQLite is compiled into the
binary: its C names are unmangled), PHP from by-dso.txt (many JIT functions are too small for by-sym.txt)."""
import csv, os, re, sys
from pathlib import Path
P = Path(os.environ.get('OUT') or Path(__file__).resolve().parents[2] / 'results' / 'h2h' / 'profile')
NAMES = {'R2': 'Laravel Rust, raw SQL', 'R1': 'Laravel Rust, ORM (his)', 'Sre': 'Symfony on ReactPHP (his)',
         'A1': 'Axum, raw SQL', 'A2': 'Axum, SeaORM', 'A3': 'Axum, Diesel',
         'A1-nostat4': 'Axum, raw SQL, SQLite without STAT4', 'R2-nostat4': 'Laravel Rust, raw SQL, SQLite without STAT4'}
COMPILE = re.compile(r'(sqlite3RunParser|yy_reduce|sqlite3GetToken|resolve|sqlite3Walk|sqlite3Select|sqlite3Where'
                     r'|sqlite3Expr|sqlite3Prepare|sqlite3LocateTable|sqlite3FindTable|sqlite3Resolve|sqlite3Code'
                     r'|sqlite3VdbeMake|sqlite3VdbeAdd|lookupName|exprAnalyze)')
LIBC = ('libc.so.6', '[vdso]', 'ld-linux-x86-64.so.2', 'libm.so.6')


def lines(path, sym):
    for l in open(path, errors='replace'):
        m = re.match(r'\s+([\d.]+)%\s+(.+?)\s{2,}\[(.)\]\s+(.*)', l) if sym else re.match(r'\s+([\d.]+)%\s+(.+?)\s*$', l)
        if m:
            yield (float(m.group(1)), m.group(2).strip()) + ((m.group(3), m.group(4).strip()) if sym else ())


rows = []
for e in sys.argv[1:] or ('R2', 'Sre', 'R1'):
    c = dict(own=0.0, sqlite=0.0, kernel=0.0, libc=0.0, compile=0.0)
    for p, dso, k, s in lines(P / e / 'by-sym.txt', True):
        if 'sqlite' in dso or (dso.startswith('twelve-dollar') and not re.match(r'_R|_ZN|__rust|rust_|<', s)):
            if COMPILE.match(s):
                c['compile'] += p
    src = lines(P / e / 'by-sym.txt', True) if e != 'Sre' else ((p, d, '', '') for p, d in lines(P / e / 'by-dso.txt', False))
    for p, dso, k, s in src:
        if k == 'k' or dso.startswith('[kernel'): c['kernel'] += p
        elif 'sqlite' in dso: c['sqlite'] += p
        elif dso.startswith('twelve-dollar'): c['own' if re.match(r'_R|_ZN|__rust|rust_|<', s) else 'sqlite'] += p
        elif dso in LIBC: c['libc'] += p
        else: c['own'] += p
    sc = {}
    for l in open(P / e / 'syscalls.txt'):
        m = re.match(r'\s+([\d.]+)\s+(\w+)', l)
        if m: sc[m.group(2)] = float(m.group(1))
    total = float(open(P / e / 'syscalls.txt').readline().split()[0])
    rows.append([e, NAMES[e]] + [round(c[k], 1) for k in ('own', 'sqlite', 'compile', 'kernel', 'libc')]
                + [total, sc.get('pread64', 0), sc.get('futex', 0), sc.get('fcntl', 0)])
with open(P / 'summary.csv', 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['entry', 'name', 'own_code_pct', 'sqlite_pct', 'sql_compile_pct', 'kernel_pct', 'libc_pct',
                'syscalls_per_req', 'pread_per_req', 'futex_per_req', 'fcntl_per_req'])
    w.writerows(rows)
print(open(P / 'summary.csv').read())
