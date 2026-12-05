#!/bin/bash
# Sets sane executable permissions (755) on every shell script in this repo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Setting the following scripts to 755 (owner: rwx, group/other: r-x):"
# One pass over scripts/ only: no need to walk node data or the Quorum sources.
find "$SCRIPT_DIR" -type f -name "*.sh" -exec chmod 755 {} + -exec ls -l {} +
