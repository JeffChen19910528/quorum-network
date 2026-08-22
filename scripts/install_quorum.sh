#!/bin/bash
# Quorum Installation Script
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

QUORUM_REPO="${QUORUM_REPO:-https://github.com/ConsenSys/quorum.git}"
GOROOT="${GOROOT:-/usr/lib/go}"
GOPATH="${GOPATH:-$HOME/go}"

# Check dependencies
log_info "Checking dependencies..."
check_and_install_dependency git
check_and_install_dependency go golang-go
check_and_install_dependency make

# Set up Go environment variables
export GOROOT
export GOPATH
export PATH="$GOPATH/bin:$GOROOT/bin:$PATH"

# Clone Quorum repository
log_info "Cloning Quorum repository into ./quorum ..."
if [ -d quorum ]; then
    log_warn "./quorum already exists, skipping clone."
else
    git clone "$QUORUM_REPO" quorum
fi
cd quorum

# Compile Quorum
log_info "Compiling Quorum..."
make all

# Persist environment variables for future shells
QUORUM_PATH="$(pwd)/build/bin"
for rcfile in ~/.bashrc ~/.zshrc; do
    if [ -f "$rcfile" ] && ! grep -qF "$QUORUM_PATH" "$rcfile"; then
        echo "export PATH=\$PATH:$QUORUM_PATH" >> "$rcfile"
    fi
done

# Apply changes to the current shell
export PATH="$PATH:$QUORUM_PATH"

# Verify installation
log_info "Verifying installation..."
if geth version; then
    log_info "Quorum installation successful!"
    log_info "Please run 'source ~/.bashrc' (or restart your terminal) to apply the environment variable changes."
else
    log_error "Quorum installation may not have been successful. Please check the error messages above."
    exit 1
fi
