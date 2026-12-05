#!/bin/bash
# Checks the running containers and tries to join the network with a rogue node.
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../scripts/lib/common.sh
source "$TEST_DIR/../scripts/lib/common.sh"
# shellcheck source=../scripts/lib/network.sh
source "$TEST_DIR/../scripts/lib/network.sh"
export MSYS_NO_PATHCONV=1

failures=0
check() {
    local name="$1"
    shift
    if "$@"; then echo "[PASS] $name"; else
        echo "[FAIL] $name"
        failures=$((failures + 1))
    fi
}

mapfile -t ids < <(compose ps -q)
((${#ids[@]} > 0)) || die "No running network."
# One inspect call covers every container.
inspect="$(docker inspect --format \
    '{{.Config.User}}|{{.HostConfig.ReadonlyRootfs}}|{{.HostConfig.CapDrop}}|{{.HostConfig.SecurityOpt}}|{{range .HostConfig.PortBindings}}{{range .}}{{.HostIp}},{{end}}{{end}}|{{range $p, $_ := .HostConfig.PortBindings}}{{$p}},{{end}}' \
    "${ids[@]}")"

all_rows() { ! grep -qvE "$1" <<< "$inspect"; }
check "containers run as a non-root user" all_rows '^(quorum)?\|'
check "root filesystem is read-only" all_rows '^[^|]*\|true\|'
check "all capabilities dropped" all_rows '^[^|]*\|[^|]*\|\[ALL\]\|'
check "no-new-privileges set" all_rows 'no-new-privileges'
check "RPC published on loopback only" all_rows '\|(127\.0\.0\.1,)+\|[^|]*$'
check "P2P port is not published" bash -c '! grep -q 30303 <<< "$1"' _ "$inspect"

uid="$(compose exec -T node1 id -u | tr -d '\r')"
check "geth process uid is unprivileged" test "$uid" != 0

image="$(docker inspect --format '{{.Config.Image}}' "${ids[0]}")"
peers() {
    compose exec -T node1 geth --exec 'admin.peers.length' attach /qdata/geth.ipc | tr -d '\r'
}
before="$(peers)"
log_info "Starting a rogue node that dials node1 (peers before: $before)..."
rogue=quorum-network-rogue
trap 'docker rm -f "$rogue" > /dev/null 2>&1 || true' EXIT
enode="$(sed -n '2s/^ *"\([^"]*\)".*/\1/p' "$NETWORK_DIR/static-nodes.json")"
genesis="$(< "$NETWORK_DIR/genesis.json")"
docker run -d --name "$rogue" --network quorum-network_quorum -e PRIVATE_CONFIG=ignore -e HOME=/tmp \
    -e GENESIS="$genesis" -e ENODE="$enode" --entrypoint sh "$image" -c '
        mkdir /tmp/d && echo "$GENESIS" > /tmp/g.json && geth --datadir /tmp/d init /tmp/g.json &&
        printf "[\"%s\"]" "$ENODE" > /tmp/d/static-nodes.json &&
        exec geth --datadir /tmp/d --networkid '"$(sed -n 's/.*"--networkid", "\([0-9]*\)".*/\1/p' "$NETWORK_DIR/docker-compose.yml" | head -1)"' --nodiscover' > /dev/null
sleep 15
after="$(peers)"
check "rogue node is running" test "$(docker inspect --format '{{.State.Running}}' "$rogue")" = true
check "rogue node cannot peer (permissioned)" test "$after" -le "$before"

((failures == 0)) || die "$failures host security check(s) failed."
log_info "All host security checks passed."
