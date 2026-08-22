#!/bin/bash
# Sets sane executable permissions (755) on every shell script in this repo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

find "$REPO_ROOT" -name "*.sh" -type f -exec chmod 755 {} +

echo "Permissions of all .sh files have been set to 755 (owner: rwx, group/other: r-x)."
echo "Modified files:"
find "$REPO_ROOT" -name "*.sh" -type f -exec ls -l {} +
