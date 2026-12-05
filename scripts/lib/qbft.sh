#!/bin/bash
# QBFT helpers: validator extraData encoding and node address formatting.
# Source this file, do not execute it directly.

# RLP-encodes a list whose already-encoded payload is given as hex.
rlp_list() {
    local payload="$1"
    local length=$((${#payload} / 2))
    local length_hex

    if ((length <= 55)); then
        printf '%02x%s' $((0xc0 + length)) "$payload"
    else
        printf -v length_hex '%x' "$length"
        ((${#length_hex} % 2 == 0)) || length_hex="0$length_hex"
        printf '%02x%s%s' $((0xf7 + ${#length_hex} / 2)) "$length_hex" "$payload"
    fi
}

# Builds the genesis extraData for a QBFT validator set:
#   RLP([32-byte vanity, [validators...], vote=[], round=0, seals=[]])
# Usage: qbft_extra_data <address_without_0x>...
qbft_extra_data() {
    local address vanity validators=""
    printf -v vanity '%064d' 0
    for address in "$@"; do
        validators+="94$address"
    done
    printf '0x%s' "$(rlp_list "a0${vanity}$(rlp_list "$validators")c080c0")"
}

# Writes a JSON array of strings to a file in a single pass.
# Usage: write_json_array <output_path> <item>...
write_json_array() {
    local output_path="$1"
    shift
    local item separator=""
    {
        printf '['
        for item in "$@"; do
            printf '%s\n  "%s"' "$separator" "$item"
            separator=","
        done
        printf '\n]\n'
    } > "$output_path"
}
