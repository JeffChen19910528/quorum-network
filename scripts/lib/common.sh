#!/bin/bash
# Shared helper functions used by the setup scripts in this repository.
# Source this file, do not execute it directly.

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

# Installs a package via apt if the given command is not already available.
# Usage: check_and_install_dependency <command> [package_name]
check_and_install_dependency() {
    local cmd="$1"
    local pkg="${2:-$1}"
    if ! command -v "$cmd" &> /dev/null; then
        log_info "$cmd is not installed. Installing $pkg..."
        sudo apt update
        sudo apt install -y "$pkg"
    else
        log_info "$cmd is already installed"
    fi
}

is_port_in_use() {
    local port="$1"
    lsof -i:"$port" >/dev/null 2>&1
}

# Finds the first free TCP port starting at the given port number.
find_next_port() {
    local port="$1"
    while is_port_in_use "$port"; do
        log_warn "Port $port is in use, trying next one."
        port=$((port + 1))
    done
    echo "$port"
}

# Renders the shared genesis template with the given chain id.
# Usage: render_genesis <chain_id> <output_path>
render_genesis() {
    local chain_id="$1"
    local output_path="$2"

    if [ ! -f "$GENESIS_TEMPLATE" ]; then
        log_error "Genesis template not found at $GENESIS_TEMPLATE"
        return 1
    fi

    sed "s/__CHAIN_ID__/${chain_id}/" "$GENESIS_TEMPLATE" > "$output_path"
}

# Generates a random password, writes it to <dir>/password.txt (mode 600)
# and prints the path to that file.
generate_password_file() {
    local dir="$1"
    local password_file="$dir/password.txt"

    openssl rand -hex 24 > "$password_file" 2>/dev/null \
        || head -c 32 /dev/urandom | base64 > "$password_file"
    chmod 600 "$password_file"

    echo "$password_file"
}
