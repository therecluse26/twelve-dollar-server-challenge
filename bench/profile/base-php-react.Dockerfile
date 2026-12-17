FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl jq unzip openssl sqlite3 git sudo procps && rm -rf /var/lib/apt/lists/*
COPY react-install.sh /tmp/install.sh
RUN bash /tmp/install.sh
RUN useradd -m bench
