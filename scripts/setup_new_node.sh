#!/bin/bash
# Quorum New Node Setup Script
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

CHAIN_ID="${CHAIN_ID:-10}"
NETWORK_ID="${NETWORK_ID:-10}"
HTTP_PORT="${HTTP_PORT:-22000}"

if ! command -v geth &> /dev/null; then
    log_error "geth could not be found. Please run install_quorum.sh first."
    exit 1
fi

read -r -p "Enter the name for the new node: " NODE_NAME
if [ -z "$NODE_NAME" ]; then
    log_error "Node name must not be empty."
    exit 1
fi

mkdir -p "$NODE_NAME"
cd "$NODE_NAME"

log_info "Creating genesis.json..."
render_genesis "$CHAIN_ID" genesis.json

log_info "Initializing the node..."
geth --datadir . init genesis.json

log_info "Generating account password..."
PASSWORD_FILE="$(generate_password_file .)"

log_info "Creating a new account..."
ACCOUNT=$(geth --datadir . account new --password "$PASSWORD_FILE" | grep -o '0x[0-9a-fA-F]\+')
log_info "New account created: $ACCOUNT"

log_info "Starting the node..."
nohup geth --datadir . \
    --networkid "$NETWORK_ID" \
    --nodiscover \
    --verbosity 5 \
    --syncmode full \
    --mine \
    --miner.threads 1 \
    --miner.gasprice 0 \
    --emitcheckpoints \
    --http \
    --http.addr 0.0.0.0 \
    --http.port "$HTTP_PORT" \
    --http.api admin,db,eth,debug,miner,net,shh,txpool,personal,web3,quorum \
    --unlock "$ACCOUNT" \
    --allow-insecure-unlock \
    --password "$PASSWORD_FILE" > geth.log 2>&1 &

log_info "Node $NODE_NAME is now running in the background. Check logs with 'tail -f $NODE_NAME/geth.log'"
log_info "To attach to this node, use: geth attach ipc:$PWD/geth.ipc"
