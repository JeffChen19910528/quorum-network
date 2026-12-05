#!/bin/bash
# Quorum Installation Script: builds a pinned, patched GoQuorum from source.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# common.sh restricts the umask for secrets; build outputs are not secrets.
umask 022

QUORUM_REPO="${QUORUM_REPO:-https://github.com/Consensys/quorum.git}"
QUORUM_REF="${QUORUM_REF:-v24.4.1}"
QUORUM_COMMIT="${QUORUM_COMMIT:-8585ac91f198ad53977b5293a9dfdf366779b556}"
QUORUM_DIR="$REPO_ROOT/quorum"

[[ "$QUORUM_REPO" == https://* ]] || die "QUORUM_REPO must be an https:// URL."
[[ "$QUORUM_REF" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || die "QUORUM_REF is not a valid git ref."
[[ "$QUORUM_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "QUORUM_COMMIT must be a full 40-character commit hash."

# Collect everything missing first so apt runs at most once.
log_info "Checking dependencies..."
missing=()
for spec in git:git go:golang-go make:make gcc:build-essential; do
    command -v "${spec%%:*}" > /dev/null 2>&1 || missing+=("${spec#*:}")
done
if ((${#missing[@]} > 0)); then
    log_info "Installing: ${missing[*]}"
    sudo apt-get update
    sudo apt-get install -y "${missing[@]}"
fi

GO_VERSION="$(go env GOVERSION)"
[[ "$GO_VERSION" =~ ^go1\.([0-9]+) ]] || die "Cannot parse Go version '$GO_VERSION'."
((BASH_REMATCH[1] >= 25)) || die "Go 1.25 or newer is required (found $GO_VERSION). See https://go.dev/dl/"

if [ -d "$QUORUM_DIR" ]; then
    log_warn "$QUORUM_DIR already exists, skipping clone."
else
    log_info "Cloning $QUORUM_REPO ($QUORUM_REF)..."
    git clone --depth 1 --branch "$QUORUM_REF" "$QUORUM_REPO" "$QUORUM_DIR"
fi
cd "$QUORUM_DIR"
[ "$(git rev-parse HEAD)" = "$QUORUM_COMMIT" ] \
    || die "$QUORUM_DIR is not at the pinned commit $QUORUM_COMMIT; remove it and retry."

log_info "Applying patched module versions..."
mapfile -t MODULES < <(tr -d '\r' < "$REPO_ROOT/docker/patched-modules.txt")
go get "${MODULES[@]}"

log_info "Compiling geth and bootnode..."
# -checklinkname=0 is required by the old fjl/memsize dependency on newer Go.
go build -trimpath -ldflags "-s -w -checklinkname=0" -o build/bin/ ./cmd/geth ./cmd/bootnode
# Leave the checkout clean so a rerun starts from the pinned sources.
git checkout -q -- go.mod go.sum

QUORUM_PATH="$QUORUM_DIR/build/bin"
# $PATH must stay literal in the rc file; only the directory is expanded here.
# shellcheck disable=SC2016
printf -v PATH_LINE 'export PATH="$PATH":%q' "$QUORUM_PATH"
for rcfile in ~/.bashrc ~/.zshrc; do
    if [ -f "$rcfile" ] && ! grep -qxF "$PATH_LINE" "$rcfile"; then
        printf '%s\n' "$PATH_LINE" >> "$rcfile"
    fi
done

log_info "Verifying installation..."
"$QUORUM_PATH/geth" version || die "The built geth binary does not run."
log_info "Quorum installation successful!"
log_info "Run 'source ~/.bashrc' (or restart your terminal) to pick up the new PATH."
