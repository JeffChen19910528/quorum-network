#!/bin/bash
# Shared helper functions used by the setup scripts in this repository.
# Source this file, do not execute it directly.

# Everything these scripts create (keys, passwords, chain data) is private.
umask 077

SCRIPT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_LIB_DIR/../.." && pwd)"
GENESIS_TEMPLATE="$REPO_ROOT/config/genesis.template.json"

log_info() {
    echo "[INFO] $*"
}

log_warn() {
    echo "[WARN] $*" >&2
}

log_error() {
    echo "[ERROR] $*" >&2
}

die() {
    log_error "$*"
    exit 1
}

require_command() {
    command -v "$1" > /dev/null 2>&1 || die "'$1' is required but was not found."
}

# Rejects anything that is not a plain decimal integer inside [min, max].
# Usage: require_uint <variable_name> <min> <max>
require_uint() {
    local name="$1" min="$2" max="$3"
    local value="${!name}"
    # shellcheck disable=SC2015 # die must run when either test fails
    [[ "$value" =~ ^(0|[1-9][0-9]{0,17})$ ]] && ((value >= min && value <= max)) \
        || die "$name must be an integer between $min and $max (got '$value')."
}

# Names become directory and service names, so no separators or dots.
require_safe_name() {
    [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] \
        || die "Invalid name '$1': use 1-32 characters from A-Z a-z 0-9 _ -"
}

# Only loopback is allowed unless the operator explicitly opts in.
require_safe_bind_address() {
    local addr="$1"
    [[ "$addr" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || die "RPC_BIND must be an IPv4 address (got '$addr')."
    if [[ "$addr" != 127.* && "${ALLOW_REMOTE_RPC:-0}" != 1 ]]; then
        die "Refusing to expose JSON-RPC on $addr. Set ALLOW_REMOTE_RPC=1 if you really mean it."
    fi
}

# Namespaces that allow key use, node control or validator voting are refused.
require_safe_rpc_api() {
    local api
    local -a apis
    IFS=',' read -r -a apis <<< "$1"
    ((${#apis[@]} > 0)) || die "RPC_API must not be empty."
    for api in "${apis[@]}"; do
        case "$api" in
            eth | net | web3 | txpool) ;;
            *) die "RPC namespace '$api' is not allowed over HTTP (allowed: eth,net,web3,txpool). Use IPC for admin tasks." ;;
        esac
    done
}

# Snapshot of listening TCP ports, taken once so each later lookup is O(1).
declare -A USED_PORTS=()
load_used_ports() {
    local listing port
    if command -v ss > /dev/null 2>&1; then
        listing="$(ss -Htln | awk '{print $4}')"
    elif command -v lsof > /dev/null 2>&1; then
        listing="$(lsof -nP -iTCP -sTCP:LISTEN 2> /dev/null | awk 'NR > 1 {print $9}' || true)"
    elif command -v netstat > /dev/null 2>&1; then
        listing="$(netstat -an | awk '/LISTEN/ {for (i = 1; i <= NF; i++) if ($i ~ /[.:][0-9]+$/) {print $i; break}}')"
    else
        die "Need one of 'ss', 'lsof' or 'netstat' to check for busy ports."
    fi
    USED_PORTS=()
    while IFS= read -r port; do
        port="${port##*[.:]}"
        if [[ "$port" =~ ^[0-9]+$ ]]; then
            USED_PORTS["$port"]=1
        fi
    done <<< "$listing"
}

# Sets FREE_PORT to the first free port >= $1 and reserves it.
# (Sets a variable rather than printing, so the reservation survives.)
reserve_port() {
    local port="$1"
    while [[ -n "${USED_PORTS[$port]:-}" ]]; do
        log_warn "Port $port is in use, trying next one."
        port=$((port + 1))
    done
    ((port <= 65535)) || die "No free TCP port at or above $1."
    USED_PORTS["$port"]=1
    # shellcheck disable=SC2034 # read by the caller
    FREE_PORT="$port"
}

# Bounds block size so a transaction flood cannot produce blocks that take
# longer to execute than a QBFT round (about 12,700 plain transfers per block).
BLOCK_GAS_LIMIT="${BLOCK_GAS_LIMIT:-268435456}"

# Renders the shared genesis template. All arguments must already be validated.
# Usage: render_genesis <chain_id> <block_period> <extra_data> <output_path>
render_genesis() {
    local chain_id="$1" block_period="$2" extra_data="$3" output_path="$4"
    local request_timeout="${REQUEST_TIMEOUT:-$((block_period * 2 > 4 ? block_period * 2 : 4))}"
    local genesis

    [ -f "$GENESIS_TEMPLATE" ] || die "Genesis template not found at $GENESIS_TEMPLATE"

    genesis="$(< "$GENESIS_TEMPLATE")"
    genesis="${genesis//__CHAIN_ID__/$chain_id}"
    genesis="${genesis//__BLOCK_PERIOD__/$block_period}"
    genesis="${genesis//__REQUEST_TIMEOUT__/$request_timeout}"
    genesis="${genesis//__EXTRA_DATA__/$extra_data}"
    printf -v genesis '%s' "${genesis//__GAS_LIMIT__/$(printf '0x%x' "$BLOCK_GAS_LIMIT")}"
    printf '%s\n' "$genesis" > "$output_path"
}

# Writes a random password to <dir>/password.txt (mode 600) and prints the path.
generate_password_file() {
    local password_file="$1/password.txt"

    if command -v openssl > /dev/null 2>&1; then
        openssl rand -hex 24 > "$password_file"
    else
        head -c 32 /dev/urandom | base64 > "$password_file"
    fi
    chmod 600 "$password_file"

    echo "$password_file"
}
