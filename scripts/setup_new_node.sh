#!/bin/bash
# Initializes and starts a single standalone Quorum node (a one-validator chain).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=./lib/qbft.sh
source "$SCRIPT_DIR/lib/qbft.sh"

CHAIN_ID="${CHAIN_ID:-10}"
NETWORK_ID="${NETWORK_ID:-10}"
HTTP_PORT="${HTTP_PORT:-22000}"
P2P_PORT="${P2P_PORT:-30303}"
BLOCK_PERIOD="${BLOCK_PERIOD:-1}"
RPC_BIND="${RPC_BIND:-127.0.0.1}"
RPC_API="${RPC_API:-eth,net,web3}"
NODE_NAME="${NODE_NAME:-}"

require_uint CHAIN_ID 1 2147483647
require_uint NETWORK_ID 1 2147483647
require_uint HTTP_PORT 1024 65535
require_uint P2P_PORT 1024 65535
require_uint BLOCK_PERIOD 1 60
require_uint BLOCK_GAS_LIMIT 8000000 4000000000
[ -z "${REQUEST_TIMEOUT:-}" ] || require_uint REQUEST_TIMEOUT 2 120
require_safe_bind_address "$RPC_BIND"
require_safe_rpc_api "$RPC_API"

for cmd in geth bootnode; do
    command -v "$cmd" > /dev/null 2>&1 || die "$cmd could not be found. Please run install_quorum.sh first."
done
[[ "$(geth version)" == *"Quorum Version"* ]] || die "The 'geth' on PATH is not GoQuorum."

if [ -z "$NODE_NAME" ]; then
    read -r -p "Enter the name for the new node: " NODE_NAME
fi
require_safe_name "$NODE_NAME"

NODE_DIR="$REPO_ROOT/data/$NODE_NAME"
[ ! -e "$NODE_DIR" ] || die "$NODE_DIR already exists; choose another name or remove it."

load_used_ports
reserve_port "$HTTP_PORT"
HTTP_PORT="$FREE_PORT"
reserve_port "$P2P_PORT"
P2P_PORT="$FREE_PORT"

mkdir -p "$NODE_DIR/geth"
cd "$NODE_DIR"

log_info "Generating node identity..."
IDENTITY="$(sh "$SCRIPT_LIB_DIR/keygen.sh" 1)"
read -r NODE_KEY _ NODE_ADDRESS <<< "$IDENTITY"
printf '%s' "$NODE_KEY" > geth/nodekey

log_info "Creating genesis.json..."
render_genesis "$CHAIN_ID" "$BLOCK_PERIOD" "$(qbft_extra_data "$NODE_ADDRESS")" genesis.json

log_info "Initializing the node..."
geth --datadir . init genesis.json

log_info "Creating a new account..."
PASSWORD_FILE="$(generate_password_file .)"
ACCOUNT="$(geth --datadir . account new --password "$PASSWORD_FILE" | grep -o '0x[0-9a-fA-F]\{40\}')"
log_info "New account created (left locked): $ACCOUNT"

log_info "Starting the node..."
PRIVATE_CONFIG=ignore nohup geth --datadir . \
    --networkid "$NETWORK_ID" \
    --port "$P2P_PORT" \
    --nodiscover \
    --maxpeers 0 \
    --nousb \
    --verbosity 3 \
    --syncmode full \
    --mine \
    --miner.threads 1 \
    --miner.gasprice 0 \
    --miner.gaslimit "$BLOCK_GAS_LIMIT" \
    --emitcheckpoints \
    --http \
    --http.addr "$RPC_BIND" \
    --http.port "$HTTP_PORT" \
    --http.api "$RPC_API" > geth.log 2>&1 &
NODE_PID=$!
echo "$NODE_PID" > geth.pid

sleep 3
kill -0 "$NODE_PID" 2> /dev/null || die "geth exited during startup; see $NODE_DIR/geth.log"

log_info "Node $NODE_NAME is running (pid $NODE_PID), JSON-RPC on http://$RPC_BIND:$HTTP_PORT"
log_info "Logs: tail -f $NODE_DIR/geth.log"
log_info "Admin console (IPC only): geth attach ipc:$NODE_DIR/geth.ipc"
