FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl jq openssl sqlite3 git procps && rm -rf /var/lib/apt/lists/*
COPY r1-install.sh /tmp/install.sh
RUN bash /tmp/install.sh
RUN useradd -m bench
