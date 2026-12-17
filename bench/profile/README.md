# Local CPU profile (head-to-head batch, RESULTS.md)

Where R1, R2 and Sre spend their CPU, with `perf`, in Docker. Not a benchmark: a laptop's clock speed changes under
load, so the CPU per request varies between runs. The shares of work are what this measures.

    docker build -t bench-rust -f base-rust.Dockerfile .            # the entries' toolchains (install.sh)
    docker build -t bench-php-react -f base-php-react.Dockerfile .
    docker build -t prof-rust -f Dockerfile.rust .                  # + perf (linux-tools-generic)
    docker build -t prof-php-react -f Dockerfile.php-react .
    K6=/path/to/k6 bash prof.sh prof-rust rust-laravel-rawsql-therecluse26 R2   # also R1, Sre
    K6=/path/to/k6 bash sys.sh prof-rust rust-laravel-rawsql-therecluse26 R2    # system calls per request
    python3 split.py R2 R1 Sre                                                 # shares of work

`LIBSQLITE3_FLAGS` (optional) goes to the build, e.g. `-USQLITE_ENABLE_STAT4` for a bundled SQLite without STAT4.

`prof.sh`: builds the entry in a privileged container, pins its server to CPU 2, runs `bench/sat.js` at 32 VUs from
the host (k6 on CPUs 4-11), measures a cold 90 s run and a warm 60 s run, then records 30 s with `perf record
-F 1999`. Sre gets `opcache.jit_debug=0x10` (a perf map for JIT code), in the container only. Output in
`results/h2h/profile/<id>/`.
