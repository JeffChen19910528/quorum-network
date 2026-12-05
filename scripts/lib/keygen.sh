#!/bin/sh
# Generates <count> node identities and prints one "nodekey pubkey address" line
# for each. POSIX sh: runs on the host or piped into the Quorum container.
# Requires: geth, bootnode.
set -eu
umask 077

count="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo throwaway > "$work/pw"

i=0
while [ "$i" -lt "$count" ]; do
    bootnode -genkey "$work/key"
    public_key="$(bootnode -nodekey "$work/key" -writeaddress)"
    # Importing the node key is how we learn its validator address.
    address="$(geth --datadir "$work/d$i" account import --lightkdf --password "$work/pw" "$work/key" 2> /dev/null \
        | sed -n 's/^Address: {\([0-9a-fA-F]\{40\}\)}.*/\1/p')"
    [ -n "$address" ] || { echo "keygen: could not derive node address" >&2; exit 1; }
    echo "$(cat "$work/key") $public_key $address"
    rm -rf "$work/key" "$work/d$i"
    i=$((i + 1))
done
