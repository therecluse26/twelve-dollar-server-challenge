#!/usr/bin/env python3
"""AUDIT ONLY: turns sqlite-trace.bt's output (stdin) into one line per statement execution, with its bindings,
between the audit's ### markers. A chunk is up to 200 bytes of the prepared SQL (cut at the statement's length)."""
import re
import sys

sql, pending, binds, out = {}, None, {}, []
for raw in sys.stdin:
    line = raw.rstrip('\n')
    if line.startswith('###') or line == 'TRACING':
        out.append(line)
    elif line.startswith('PREPARE '):
        _, ptr, n = line.split()
        pending = [ptr, int(n), '']
    elif line.startswith('CHUNK ') and pending:
        pending[2] += line[6:]
    elif line.startswith('END ') and pending:
        ptr, n, text = pending
        # one prepare of a batch (execute_batch) sees the rest of the batch: keep the first statement
        text = text[:n] if n > 0 else text
        sql[ptr] = re.sub(r'\s+', ' ', text.split(';')[0] if text.lstrip().upper().startswith('PRAGMA') else text).strip()
        pending = None
    elif line.startswith('BIND '):
        _, ptr, rest = line.split(' ', 2)
        idx, val = rest.split(' ', 1)
        binds.setdefault(ptr, {})[int(idx)] = val
    elif line.startswith('EXEC '):
        ptr = line.split()[1]
        b = binds.pop(ptr, {})
        params = ', '.join(b[k] for k in sorted(b))
        out.append(f"{sql.get(ptr, '<unknown statement ' + ptr + '>')}  -- params [{params}]")
print('\n'.join(out))
