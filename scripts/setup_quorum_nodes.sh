#!/bin/bash
# Sets up and starts a local multi-node Quorum (QBFT) network using Docker Compose.
#
# Topology: the first VALIDATOR_COUNT nodes form a fully meshed validator set;
# every other node is a follower that only dials the validators. With a bounded
# validator set, connections and consensus traffic grow linearly with NODE_COUNT
# instead of quadratically.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=./lib/qbft.sh
source "$SCRIPT_DIR/lib/qbft.sh"
# shellcheck source=./lib/network.sh
source "$SCRIPT_DIR/lib/network.sh"

CHAIN_ID="${CHAIN_ID:-10}"
NODE_COUNT="${NODE_COUNT:-4}"
VALIDATOR_COUNT="${VALIDATOR_COUNT:-}"
BASE_PORT="${BASE_PORT:-22000}"
BLOCK_PERIOD="${BLOCK_PERIOD:-1}"
RPC_BIND="${RPC_BIND:-127.0.0.1}"
RPC_API="${RPC_API:-eth,net,web3}"
SUBNET_PREFIX="${SUBNET_PREFIX:-172.28.240}"
NODE_MEMORY="${NODE_MEMORY:-1g}"
QUORUM_IMAGE="${QUORUM_IMAGE:-quorum-hardened:24.4.1}"
DETACH="${DETACH:-0}"

require_uint CHAIN_ID 1 2147483647
require_uint NODE_COUNT 1 100
if [ -z "$VALIDATOR_COUNT" ]; then
    VALIDATOR_COUNT=$((NODE_COUNT < 4 ? NODE_COUNT : 4))
fi
require_uint VALIDATOR_COUNT 1 "$((NODE_COUNT < 10 ? NODE_COUNT : 10))"
require_uint BASE_PORT 1024 65535
require_uint BLOCK_PERIOD 1 60
require_uint BLOCK_GAS_LIMIT 8000000 4000000000
[ -z "${REQUEST_TIMEOUT:-}" ] || require_uint REQUEST_TIMEOUT 2 120
require_safe_bind_address "$RPC_BIND"
require_safe_rpc_api "$RPC_API"
[[ "$SUBNET_PREFIX" =~ ^(10|172|192)\.[0-9]{1,3}\.[0-9]{1,3}$ ]] \
    || die "SUBNET_PREFIX must look like 172.28.240 (a private /24)."
[[ "$NODE_MEMORY" =~ ^[1-9][0-9]*[mg]$ ]] || die "NODE_MEMORY must look like 512m or 2g."
[[ "$QUORUM_IMAGE" =~ ^[A-Za-z0-9][A-Za-z0-9._/:@-]*$ ]] || die "QUORUM_IMAGE is not a valid image reference."

((VALIDATOR_COUNT >= 4)) \
    || log_warn "QBFT needs at least 4 validators to tolerate a faulty node (using $VALIDATOR_COUNT)."

require_command docker
docker compose version > /dev/null 2>&1 || die "Docker Compose v2 ('docker compose') is required."

if [ -e "$NETWORK_DIR" ]; then
    die "$NETWORK_DIR already exists. Run ./scripts/teardown.sh first."
fi

ensure_image "$QUORUM_IMAGE"

# shellcheck disable=SC2154
if [ "$DETACH" != 1 ]; then
    trap 'teardown_network' EXIT
    # Also stop the idle sleep below so it does not outlive the script.
    trap '[ -z "${!:-}" ] || kill "$!" 2> /dev/null || true; exit 130' INT TERM
else
    # shellcheck disable=SC2154
    trap 'status=$?; [ "$status" -eq 0 ] || teardown_network' EXIT
fi

generate_network
start_network

log_info "Network is producing blocks. RPC endpoints are listed in $NETWORK_DIR/endpoints.txt"
log_info "Follow logs with: (cd network && docker compose logs -f)"

if [ "$DETACH" = 1 ]; then
    log_info "Running detached. Stop and delete it with ./scripts/teardown.sh"
    exit 0
fi

echo "Press Ctrl+C to stop the nodes and clean up."
while true; do
    sleep 3600 &
    wait $!
done
