#!/bin/bash
# Feeds hostile input to the scripts. Nothing here needs Docker or geth.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$TEST_DIR/../scripts"
canary="$(mktemp -d)/pwned"
failures=0

report() {
    if [ "$1" = 0 ]; then echo "[PASS] $2"; else
        echo "[FAIL] $2"
        failures=$((failures + 1))
    fi
}

# Usage: must_reject <expected_message> <script> VAR=value...
must_reject() {
    local expected="$1" script="$2" output status
    shift 2
    output="$(env "$@" bash "$SCRIPTS/$script" < /dev/null 2>&1)"
    status=$?
    [ "$status" -ne 0 ] && [[ "$output" == *"$expected"* ]] && [ ! -e "$canary" ]
    report $? "$script rejects $*"
}

net=setup_quorum_nodes.sh
must_reject "CHAIN_ID must be" "$net" "CHAIN_ID=1/;e touch $canary"
must_reject "NODE_COUNT must be" "$net" "NODE_COUNT=a[\$(touch $canary)]"
must_reject "NODE_COUNT must be" "$net" NODE_COUNT=100000
must_reject "VALIDATOR_COUNT must be" "$net" NODE_COUNT=3 VALIDATOR_COUNT=4
must_reject "BASE_PORT must be" "$net" BASE_PORT=80
must_reject "Refusing to expose" "$net" RPC_BIND=0.0.0.0
must_reject "not allowed over HTTP" "$net" RPC_API=eth,personal
must_reject "not allowed over HTTP" "$net" RPC_API=eth,admin
must_reject "not allowed over HTTP" "$net" RPC_API=istanbul
must_reject "SUBNET_PREFIX must" "$net" "SUBNET_PREFIX=172.1.1/24
      evil: 1"
must_reject "not a valid image" "$net" "QUORUM_IMAGE=x
    privileged: true"
must_reject "https://" install_quorum.sh QUORUM_REPO=ext::sh
must_reject "not a valid git ref" install_quorum.sh QUORUM_REF=--upload-pack=x

# shellcheck source=../scripts/lib/common.sh
source "$SCRIPTS/lib/common.sh"
for name in ../escape /etc/x 'a b' -rf '' 'x;id' "$(printf 'a%.0s' {1..40})"; do
    ! (require_safe_name "$name") > /dev/null 2>&1
    report $? "node name rejected: '$name'"
done

# shellcheck source=../scripts/lib/qbft.sh
source "$SCRIPTS/lib/qbft.sh"
a=1111111111111111111111111111111111111111
zero="$(printf '%064d' 0)"
four="94${a}94${a}94${a}94${a}"
# Usage: expect_match <name> <value> <glob>
expect_match() {
    local result=1
    # shellcheck disable=SC2053 # the right-hand side is a pattern on purpose
    [[ "$2" == $3 ]] && result=0
    report "$result" "$1"
}
expect_match "extraData encoding for one validator" "$(qbft_extra_data "$a")" "0xf83aa0${zero}d594${a}c080c0"
expect_match "extraData encoding for four validators" "$(qbft_extra_data "$a" "$a" "$a" "$a")" \
    "0xf87aa0${zero}f854${four}c080c0"

rm -rf -- "$(dirname "$canary")"
[ "$failures" = 0 ] || { echo "$failures failure(s)"; exit 1; }
echo "All script security tests passed."
