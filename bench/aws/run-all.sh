#!/usr/bin/env bash
# Runs the whole benchmark on AWS (METHODOLOGY.md) with one command, from a clone of this repository:
#
#   bash bench/aws/run-all.sh                 # 3 rounds, in parallel, one server + k6 pair each
#   PILOT=1 bash bench/aws/run-all.sh         # an unscored check of the harness: 1 pair, 3 entries, short runs
#
# Needs: the AWS CLI with credentials, jq, ssh, rsync, git. Everything it creates is tagged bench-run=<RUN_ID>, and a
# trap terminates it on any exit. Each instance also shuts itself down (and so is terminated) after MAX_HOURS.
# Results are copied to results/<round-N | pilot>/ as they come.
#
# Env: ROUNDS (3), FIRST_ROUND (1), REGION (us-east-1), AZS (zones to try, in order), SERVER_TYPE (c7i.large),
#      K6_TYPE (m7i.2xlarge), SERVER_MARKET (on-demand), K6_MARKET (spot), MAX_HOURS (10), CAP_USD (5), PILOT (0)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
REGION="${REGION:-us-east-1}" AZS="${AZS:-us-east-1a us-east-1b us-east-1d us-east-1c us-east-1f}" SERVER_TYPE="${SERVER_TYPE:-c7i.large}"
K6_TYPE="${K6_TYPE:-m6a.2xlarge}" SERVER_MARKET="${SERVER_MARKET:-on-demand}" K6_MARKET="${K6_MARKET:-on-demand}" MAX_HOURS="${MAX_HOURS:-10}" CAP_USD="${CAP_USD:-10}"
PILOT="${PILOT:-0}" ROUNDS="${ROUNDS:-3}" FIRST_ROUND="${FIRST_ROUND:-1}"
# ENTRIES: the entry list under bench/ (sent to the instances as bench/entries.conf). BATCH: results go to
# results/<BATCH>/round-N instead of results/round-N.
ENTRIES="${ENTRIES:-entries.conf}" BATCH="${BATCH:-}"
# SKIP: phases the batch leaves out, comma-separated (orchestrate.py --skip): rate, score
SKIP="${SKIP:-}"
RESDIR="$ROOT/results${BATCH:+/$BATCH}"
K6_VERSION=2.4.0 K6_SHA256=5a5ecf23529ccf93135bc7e5b0c1cd5126ecf5f2672e22eed1556a0ab74abb87
[ "$PILOT" = 1 ] && ROUNDS=1
RUN_ID="bench-$(date -u +%Y%m%d-%H%M%S)"
WORK="$ROOT/results/.aws-$RUN_ID"; mkdir -p "$WORK"
export AWS_REGION="$REGION" AWS_PAGER=""
log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$WORK/run-all.log" >&2; }
aws_() { aws --region "$REGION" "$@"; }

cleanup() {
  local ids
  ids="$(aws_ ec2 describe-instances --filters "Name=tag:bench-run,Values=$RUN_ID" \
           "Name=instance-state-name,Values=pending,running,stopping,stopped" --query 'Reservations[].Instances[].InstanceId' --output text)"
  if [ -n "$ids" ]; then
    log "terminating $ids"
    aws_ ec2 terminate-instances --instance-ids $ids >/dev/null
    aws_ ec2 wait instance-terminated --instance-ids $ids || true
  fi
  local pg try
  for pg in $(cat "$WORK/pgs" 2>/dev/null); do
    for try in 1 2 3 4 5 6; do  # a group is deletable only some time after its instances are terminated
      aws_ ec2 delete-placement-group --group-name "$pg" >/dev/null 2>&1 && break
      sleep 20
    done
  done
  [ -f "$WORK/sg" ] && aws_ ec2 delete-security-group --group-id "$(cat "$WORK/sg")" >/dev/null 2>&1 || true
  aws_ ec2 delete-key-pair --key-name "$RUN_ID" >/dev/null 2>&1 || true
  log "cleaned up $RUN_ID"
}
trap cleanup EXIT

# ------------------------------------------------------------------ what runs
COMMIT="$(git rev-parse HEAD)"; DIRTY="$(git status --porcelain | grep -qv '^??' && echo dirty || echo clean)"
[ "$PILOT" = 1 ] || [ "$DIRTY" = clean ] || { echo "scored runs need a clean, committed tree (METHODOLOGY.md)"; exit 1; }
ENTRY_DIRS=($(awk '!/^#/ && NF { print "submissions/" $2 }' "bench/$ENTRIES"))
git ls-files --cached --others --exclude-standard -z -- bench seed test schema.sql SPEC.md README.md METHODOLOGY.md "${ENTRY_DIRS[@]}" \
  | { if [ "$ENTRIES" = entries.conf ]; then cat; else grep -zv '^bench/entries\.conf$'; fi; } \
  | tar --null -T - --transform "s#^bench/${ENTRIES//./\\.}\$#bench/entries.conf#" -czf "$WORK/repo.tgz"
log "run $RUN_ID: commit $COMMIT ($DIRTY), rounds $FIRST_ROUND..$((FIRST_ROUND + ROUNDS - 1)), pilot=$PILOT, entries $ENTRIES, batch ${BATCH:-main}, skip ${SKIP:-none}, server $SERVER_MARKET, k6 $K6_MARKET"

# ------------------------------------------------------------------ network, key, AMI
MYIP="$(curl -fsS --retry 5 --retry-all-errors https://checkip.amazonaws.com)"
VPC="$(aws_ ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
SG="$(aws_ ec2 create-security-group --group-name "$RUN_ID" --description "$RUN_ID" --vpc-id "$VPC" --query GroupId --output text)"
echo "$SG" > "$WORK/sg"
aws_ ec2 authorize-security-group-ingress --group-id "$SG" --protocol tcp --port 22 --cidr "$MYIP/32" >/dev/null
aws_ ec2 authorize-security-group-ingress --group-id "$SG" --protocol -1 --source-group "$SG" >/dev/null
aws_ ec2 create-key-pair --key-name "$RUN_ID" --query KeyMaterial --output text > "$WORK/key.pem"; chmod 600 "$WORK/key.pem"
AMI="$(aws_ ssm get-parameter --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id --query Parameter.Value --output text)"
log "vpc $VPC sg $SG ami $AMI"

USERDATA="$(printf '#!/bin/bash\nshutdown -h +%d "bench time limit"\n' "$((MAX_HOURS * 60))" | base64 -w0)"
SPOT_OPT=(--instance-market-options 'MarketType=spot,SpotOptions={SpotInstanceType=one-time,InstanceInterruptionBehavior=terminate}')
DISK='[{"DeviceName":"/dev/sda1","Ebs":{"VolumeSize":40,"VolumeType":"gp3","DeleteOnTermination":true}}]'

launch() { # launch <round> <role> <az> -> instance id
  local r="$1" role="$2" az="$3" type net=() cpu=() SUBNET market=()
  SUBNET="$(aws_ ec2 describe-subnets --filters Name=vpc-id,Values="$VPC" Name=availability-zone,Values="$az" Name=default-for-az,Values=true --query 'Subnets[0].SubnetId' --output text)"
  if [ "$role" = server ]; then
    type="$SERVER_TYPE"; cpu=(--cpu-options CoreCount=1,ThreadsPerCore=1); [ "$SERVER_MARKET" = spot ] && market=("${SPOT_OPT[@]}")
    net=(--network-interfaces "DeviceIndex=0,SubnetId=$SUBNET,Groups=$SG,AssociatePublicIpAddress=true")
  else
    type="$K6_TYPE"; [ "$K6_MARKET" = spot ] && market=("${SPOT_OPT[@]}")
    net=(--network-interfaces "DeviceIndex=0,SubnetId=$SUBNET,Groups=$SG,AssociatePublicIpAddress=true,SecondaryPrivateIpAddressCount=2")
  fi
  aws_ ec2 run-instances --image-id "$AMI" --instance-type "$type" --key-name "$RUN_ID" "${net[@]}" "${cpu[@]}" \
    "${market[@]}" --placement "GroupName=$RUN_ID-r$r,AvailabilityZone=$az" \
    --instance-initiated-shutdown-behavior terminate --user-data "$USERDATA" --block-device-mappings "$DISK" \
    --metadata-options HttpTokens=required \
    --tag-specifications "ResourceType=instance,Tags=[{Key=bench-run,Value=$RUN_ID},{Key=Name,Value=$RUN_ID-r$r-$role}]" \
    --query 'Instances[0].InstanceId' --output text
}

SSH_OPTS=(-i "$WORK/key.pem" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 -o ServerAliveInterval=30)
ssh_() { ssh "${SSH_OPTS[@]}" "ubuntu@$1" "${@:2}"; }

declare -A SRV K6B AZ_OF
for r in $(seq "$FIRST_ROUND" $((FIRST_ROUND + ROUNDS - 1))); do
  # Both instances of a pair in one zone and one cluster placement group: try the zones in order until spot (or
  # on-demand) capacity is there for both
  for az in $AZS; do
    aws_ ec2 create-placement-group --group-name "$RUN_ID-r$r" --strategy cluster >/dev/null 2>&1 || true
    grep -qx "$RUN_ID-r$r" "$WORK/pgs" 2>/dev/null || echo "$RUN_ID-r$r" >> "$WORK/pgs"
    if s="$(launch "$r" server "$az" 2>>"$WORK/launch-errors.log")"; then
      if k="$(launch "$r" k6 "$az" 2>>"$WORK/launch-errors.log")"; then
        SRV[$r]="$s"; K6B[$r]="$k"; AZ_OF[$r]="$az"; break
      fi
      aws_ ec2 terminate-instances --instance-ids "$s" >/dev/null; aws_ ec2 wait instance-terminated --instance-ids "$s"
    fi
    log "round $r: no capacity in $az ($(tail -1 "$WORK/launch-errors.log" | cut -c1-120))"
    aws_ ec2 delete-placement-group --group-name "$RUN_ID-r$r" 2>/dev/null || true
  done
  [ -n "${SRV[$r]:-}" ] || { log "round $r: no zone has capacity"; exit 1; }
  log "round $r: $az, server ${SRV[$r]}, k6 ${K6B[$r]}"
done
START_TS=$(date +%s)
aws_ ec2 wait instance-running --instance-ids "${SRV[@]}" "${K6B[@]}"

info() { aws_ ec2 describe-instances --instance-ids "$1" --query "Reservations[0].Instances[0].$2" --output text; }
price() { # price <type> <market>: hourly price now (spot: this zone's latest price; on-demand: the list price)
  if [ "$2" = spot ]; then
    aws_ ec2 describe-spot-price-history --instance-types "$1" --availability-zone "${AZ_OF[$FIRST_ROUND]}" --product-descriptions Linux/UNIX \
      --start-time "$(date -u +%Y-%m-%dT%H:%M:%S)" --query 'SpotPriceHistory[0].SpotPrice' --output text
  else case "$1" in c7i.large) echo 0.08925;; m7i.2xlarge) echo 0.4032;; m6a.2xlarge) echo 0.3456;; *) echo 1;; esac; fi
}
calc() { awk "BEGIN { print $1 }"; }
HOURLY="$(calc "($(price "$SERVER_TYPE" "$SERVER_MARKET") + $(price "$K6_TYPE" "$K6_MARKET")) * $ROUNDS")"
log "hourly cost of all pairs: \$$(printf %.3f "$HOURLY")"

for r in "${!SRV[@]}"; do
  sip="$(info "${SRV[$r]}" PublicIpAddress)"; spriv="$(info "${SRV[$r]}" PrivateIpAddress)"
  kip="$(info "${K6B[$r]}" PublicIpAddress)"
  kips="$(aws_ ec2 describe-instances --instance-ids "${K6B[$r]}" --query 'Reservations[0].Instances[0].NetworkInterfaces[0].PrivateIpAddresses[].PrivateIpAddress' --output text | tr '\t' ',')"
  echo "$sip $spriv $kip $kips" > "$WORK/round-$r.hosts"
  aws_ ec2 describe-instances --instance-ids "${SRV[$r]}" "${K6B[$r]}" > "$WORK/round-$r.instances.json"
done

for r in "${!SRV[@]}"; do
  read -r sip spriv kip kips < "$WORK/round-$r.hosts"
  for h in "$sip" "$kip"; do
    for _ in $(seq 60); do ssh_ "$h" true 2>/dev/null && break; sleep 5; done
    scp "${SSH_OPTS[@]}" -q "$WORK/repo.tgz" "ubuntu@$h:/tmp/repo.tgz"
    ssh_ "$h" "sudo mkdir -p /srv/bench/repo /srv/bench/results && sudo tar -C /srv/bench/repo -xzf /tmp/repo.tgz && echo '$COMMIT $DIRTY' | sudo tee /srv/bench/repo/COMMIT >/dev/null"
  done
  scp "${SSH_OPTS[@]}" -q "$WORK/key.pem" "ubuntu@$kip:/home/ubuntu/key.pem"
  # The k6 box: k6, more ports and files, its two extra private IPs
  ssh_ "$kip" "set -e; sudo apt-get update -q >/dev/null; sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q python3 jq >/dev/null
    curl -fsSL --retry 8 --retry-all-errors --retry-delay 5 -o /tmp/k6.tgz https://github.com/grafana/k6/releases/download/v$K6_VERSION/k6-v$K6_VERSION-linux-amd64.tar.gz
    echo '$K6_SHA256  /tmp/k6.tgz' | sha256sum -c - >/dev/null
    sudo mkdir -p /opt/k6 && sudo tar -C /opt/k6 --strip-components=1 -xzf /tmp/k6.tgz
    sudo sysctl -q -w net.ipv4.ip_local_port_range='1024 65535' net.ipv4.tcp_tw_reuse=1 fs.file-max=2097152
    DEV=\$(ip -o route show default | awk '{print \$5}'); PFX=\$(ip -o -4 addr show dev \$DEV | awk '{print \$4}' | head -1 | cut -d/ -f2)
    for ip in \$(echo '$kips' | tr ',' ' '); do ip -o -4 addr show dev \$DEV | grep -q \" \$ip/\" || sudo ip addr add \$ip/\$PFX dev \$DEV; done
    sudo chown -R ubuntu /srv/bench"
  OUTDIR=/srv/bench/results/round-$r; [ "$PILOT" = 1 ] && OUTDIR=/srv/bench/results/pilot
  # A plain background command (not a list), all its streams redirected: the SSH session can close at once
  ssh_ "$kip" "ulimit -n \$(ulimit -Hn); cd /srv/bench; nohup python3 -u repo/bench/aws/orchestrate.py --round $r --server $spriv --key /home/ubuntu/key.pem --out $OUTDIR --local-ips $kips $([ "$PILOT" = 1 ] && echo --pilot) ${SKIP:+--skip $SKIP} > /srv/bench/orchestrate-$r.log 2>&1 < /dev/null &"
  log "round $r: orchestrator started (server $sip / $spriv, k6 $kip, k6 IPs $kips)"
done

# ------------------------------------------------------------------ wait, copy results, watch cost and spot
fetch() { # fetch <round>
  local r="$1" sip spriv kip kips dst; read -r sip spriv kip kips < "$WORK/round-$r.hosts"
  dst="$RESDIR/round-$r"; [ "$PILOT" = 1 ] && dst="$RESDIR/pilot"; mkdir -p "$dst"
  rsync -a -e "ssh ${SSH_OPTS[*]}" "ubuntu@$kip:/srv/bench/results/$(basename "$dst")/" "$dst/" 2>/dev/null || true
  rsync -a -e "ssh ${SSH_OPTS[*]}" "ubuntu@$kip:/srv/bench/orchestrate-$r.log" "$dst/orchestrate.log" 2>/dev/null || true
  cp "$WORK/round-$r.instances.json" "$dst/instances.json"
  [ -f "$dst/DONE" ]
}
while true; do
  sleep 120
  all_done=true
  for r in "${!SRV[@]}"; do
    dst="$RESDIR/round-$r"; [ "$PILOT" = 1 ] && dst="$RESDIR/pilot"
    if ! fetch "$r"; then
      all_done=false
      # A failed AWS call gives an empty state: only a stop state of either instance aborts the round
      st="$(info "${SRV[$r]}" State.Name || true) $(info "${K6B[$r]}" State.Name || true)"
      if [[ "$st" =~ shutting-down|terminated|stopping|stopped ]]; then
        log "round $r: instances are '$st' (spot interruption or time limit): round aborted"
        echo "aborted: instances $st at $(date -u +%FT%TZ)" > "$dst/ABORTED"
        unset "SRV[$r]"
        continue
      fi
      log "round $r: $(tail -1 "$dst/progress.log" 2>/dev/null || echo starting)"
    fi
  done
  [ ${#SRV[@]} = 0 ] && break
  $all_done && break
  cost="$(calc "($(date +%s) - $START_TS) / 3600 * $HOURLY")"
  if [ "$(calc "($cost > $CAP_USD) ? 1 : 0")" = 1 ]; then log "cost cap reached (\$$(printf %.2f "$cost")): stopping"; break; fi
done
for r in "${!SRV[@]}"; do fetch "$r" || true; done
log "done after $(( ($(date +%s) - START_TS) / 60 )) min, about \$$(printf %.2f "$(calc "($(date +%s) - $START_TS) / 3600 * $HOURLY")")"
