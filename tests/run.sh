#!/bin/bash
# Runs the load test or the penetration test against the running Compose network.
# Usage: ./tests/run.sh stress [stress_test.py options]
#        ./tests/run.sh pentest
#        ./tests/run.sh host
set -euo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../scripts/lib/common.sh
source "$TEST_DIR/../scripts/lib/common.sh"
# shellcheck source=../scripts/lib/network.sh
source "$TEST_DIR/../scripts/lib/network.sh"

[ -f "$NETWORK_DIR/docker-compose.yml" ] || die "Start the network first: DETACH=1 ./scripts/setup_quorum_nodes.sh"
SUITE="${1:-}"
case "$SUITE" in
    stress) SCRIPT=stress_test.py ;;
    pentest) SCRIPT=pentest.py ;;
    host) exec bash "$TEST_DIR/host_security_test.sh" ;;
    *) die "Usage: $0 stress|pentest|host [options]" ;;
esac
shift

(cd "$TEST_DIR" && docker build -q -t quorum-network-tests . > /dev/null)

# Talk to nodes by IP: the RPC server rejects unknown Host names by design.
mapfile -t URLS < <(sed -n 's/^ *ipv4_address: \([0-9.]*\).*/http:\/\/\1:8545/p' "$NETWORK_DIR/docker-compose.yml")

MSYS_NO_PATHCONV=1 docker run --rm --network quorum-network_quorum \
    quorum-network-tests "/app/$SCRIPT" "${URLS[@]}" "$@"
