import os, re, sys, collections
def split(path):
    c = collections.Counter(); top = collections.defaultdict(list)
    for l in open(path, errors='replace'):
        m = re.match(r'\s+([\d.]+)%\s+(.+?)\s{2,}\[(.)\]\s+(.*)', l)
        if not m: continue
        p, dso, k, sym = float(m.group(1)), m.group(2), m.group(3), m.group(4).strip()
        if k == 'k' or dso.startswith('[kernel'): cat = 'kernel (TCP, syscalls)'
        elif 'sqlite' in dso: cat = 'SQLite'
        elif dso.startswith('twelve-dollar'):
            cat = 'Rust code (app, framework, runtime)' if re.match(r'_R|_ZN|__rust|rust_|<', sym) else 'SQLite'
        elif dso in ('libc.so.6', '[vdso]', 'ld-linux-x86-64.so.2', 'libm.so.6'): cat = 'libc (malloc, memcpy, locks)'
        elif dso.startswith('[JIT]') or dso.startswith('php') or dso.endswith('.so') or 'perf-' in dso: cat = 'PHP (interpreter, JIT, extensions)'
        else: cat = 'other: ' + dso
        c[cat] += p; top[cat].append((p, sym[:90]))
    return c, top
for e in sys.argv[1:]:
    c, top = split(f"{os.environ.get('OUT', sys.path[0] + '/../../results/h2h/profile')}/{e}/by-sym.txt")
    print(f'== {e}  (total {sum(c.values()):.1f}%)')
    for k, v in c.most_common(): print(f'  {v:5.1f}%  {k}')
