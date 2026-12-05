#!/bin/bash
# Generation and lifecycle of the Docker Compose network.
# Source this file after common.sh and qbft.sh; do not execute it directly.

# Every generated artifact lives in this one directory, so cleanup never has to
# guess which files in the working tree are safe to delete.
NETWORK_DIR="$REPO_ROOT/network"
NETWORK_MARKER=".generated-by-quorum-network"

compose() {
    (cd "$NETWORK_DIR" && docker compose "$@")
}

ensure_image() {
    local image="$1"
    if [ "${REBUILD:-0}" != 1 ] && docker image inspect "$image" > /dev/null 2>&1; then
        return 0
    fi
    log_info "Building hardened Quorum image $image (first run takes a few minutes)..."
    (cd "$REPO_ROOT/docker" && docker build --pull -t "$image" .) || die "Image build failed."
}

# Creates keys for all nodes with a single container start.
# Fills the NODE_KEYS, NODE_PUBKEYS and NODE_ADDRESSES arrays.
generate_identities() {
    local count="$1" output key public_key address
    output="$(MSYS_NO_PATHCONV=1 docker run --rm -i --network none --entrypoint sh "$QUORUM_IMAGE" \
        -s -- "$count" < "$SCRIPT_LIB_DIR/keygen.sh")" || die "Key generation failed."
    NODE_KEYS=()
    NODE_PUBKEYS=()
    NODE_ADDRESSES=()
    while read -r key public_key address; do
        NODE_KEYS+=("$key")
        NODE_PUBKEYS+=("$public_key")
        NODE_ADDRESSES+=("$address")
    done <<< "${output//$'\r'/}"
    ((${#NODE_KEYS[@]} == count)) || die "Expected $count node identities, got ${#NODE_KEYS[@]}."
}

node_ip() {
    echo "$SUBNET_PREFIX.$((10 + $1))"
}

# Runs once as root: seeds every node volume, then hands it to the node user.
write_init_script() {
    cat > "$NETWORK_DIR/init.sh" <<'INIT'
#!/bin/sh
set -eu
for source in /config/nodes/*; do
    name="${source##*/}"
    data="/data/$name"
    [ -d "$data/geth/chaindata" ] || geth --datadir "$data" init /config/genesis.json
    cp "$source/nodekey" "$data/geth/nodekey"
    cp /config/static-nodes.json /config/permissioned-nodes.json "$data/"
    chmod 600 "$data/geth/nodekey"
    chown -R 10001:10001 "$data"
done
INIT
}

write_compose_header() {
    local i
    cat <<EOF
name: quorum-network

x-hardening: &hardening
  image: $QUORUM_IMAGE
  read_only: true
  tmpfs: [/tmp]
  cap_drop: [ALL]
  security_opt: ["no-new-privileges:true"]
  pids_limit: 512
  logging:
    driver: json-file
    options: {max-size: "10m", max-file: "3"}

x-node: &node
  <<: *hardening
  restart: unless-stopped
  mem_limit: $NODE_MEMORY
  environment:
    PRIVATE_CONFIG: ignore
    HOME: /tmp
  depends_on:
    init:
      condition: service_completed_successfully
  healthcheck:
    test: ["CMD-SHELL", "wget -qO- --header='Content-Type: application/json' --post-data='{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_blockNumber\",\"params\":[]}' http://127.0.0.1:8545 | grep -q result"]
    interval: 10s
    timeout: 3s
    retries: 6

services:
  init:
    <<: *hardening
    user: "0:0"
    network_mode: none
    cap_add: [CHOWN, DAC_OVERRIDE, FOWNER]
    entrypoint: ["sh", "/config/init.sh"]
    volumes:
      - ./nodes:/config/nodes:ro
      - ./genesis.json:/config/genesis.json:ro
      - ./static-nodes.json:/config/static-nodes.json:ro
      - ./permissioned-nodes.json:/config/permissioned-nodes.json:ro
      - ./init.sh:/config/init.sh:ro
EOF
    for ((i = 1; i <= NODE_COUNT; i++)); do
        echo "      - node$i-data:/data/node$i"
    done
}

# Usage: write_compose_service <index> <rpc_port>
write_compose_service() {
    local index="$1" rpc_port="$2" role_flags=""
    if ((index <= VALIDATOR_COUNT)); then
        role_flags=', "--mine", "--miner.threads", "1"'
    fi

    # RPC listens on all interfaces *inside* the container; the host only
    # publishes it on $RPC_BIND. P2P is never published.
    cat <<EOF

  node$index:
    <<: *node
    command: ["--datadir", "/qdata", "--networkid", "$CHAIN_ID",
      "--nodiscover", "--permissioned", "--nousb", "--verbosity", "3",
      "--syncmode", "full", "--maxpeers", "$((NODE_COUNT + 5))",
      "--cache", "512", "--miner.gasprice", "0", "--miner.gaslimit", "$BLOCK_GAS_LIMIT",
      "--emitcheckpoints",
      "--txpool.accountslots", "512", "--txpool.globalslots", "16384",
      "--txpool.accountqueue", "256", "--txpool.globalqueue", "4096",
      "--http", "--http.addr", "0.0.0.0", "--http.port", "8545",
      "--http.api", "$RPC_API"$role_flags]
    volumes:
      - node$index-data:/qdata
    ports:
      - "$RPC_BIND:$rpc_port:8545"
    networks:
      quorum:
        ipv4_address: $(node_ip "$index")
EOF
}

write_compose_footer() {
    local i
    cat <<EOF

networks:
  quorum:
    driver: bridge
    ipam:
      config:
        - subnet: $SUBNET_PREFIX.0/24

volumes:
EOF
    for ((i = 1; i <= NODE_COUNT; i++)); do
        echo "  node$i-data:"
    done
}

generate_network() {
    local i port
    local -a enodes=()

    mkdir -p "$NETWORK_DIR/nodes"
    : > "$NETWORK_DIR/$NETWORK_MARKER"

    log_info "Generating identities for $NODE_COUNT nodes..."
    generate_identities "$NODE_COUNT"

    for ((i = 1; i <= NODE_COUNT; i++)); do
        mkdir -p "$NETWORK_DIR/nodes/node$i"
        printf '%s' "${NODE_KEYS[i - 1]}" > "$NETWORK_DIR/nodes/node$i/nodekey"
        enodes+=("enode://${NODE_PUBKEYS[i - 1]}@$(node_ip "$i"):30303?discport=0")
    done

    # Followers dial validators only; permissioning admits exactly these nodes.
    write_json_array "$NETWORK_DIR/static-nodes.json" "${enodes[@]:0:VALIDATOR_COUNT}"
    write_json_array "$NETWORK_DIR/permissioned-nodes.json" "${enodes[@]}"

    log_info "Creating genesis.json with $VALIDATOR_COUNT validators..."
    render_genesis "$CHAIN_ID" "$BLOCK_PERIOD" \
        "$(qbft_extra_data "${NODE_ADDRESSES[@]:0:VALIDATOR_COUNT}")" "$NETWORK_DIR/genesis.json"

    write_init_script
    load_used_ports
    port="$BASE_PORT"
    {
        write_compose_header
        for ((i = 1; i <= NODE_COUNT; i++)); do
            reserve_port "$port"
            write_compose_service "$i" "$FREE_PORT"
            echo "node$i http://$RPC_BIND:$FREE_PORT" >&3
            port=$((FREE_PORT + 1))
        done
        write_compose_footer
    } > "$NETWORK_DIR/docker-compose.yml.tmp" 3> "$NETWORK_DIR/endpoints.txt"
    # Publish the file only when complete, so teardown never sees half of one.
    mv "$NETWORK_DIR/docker-compose.yml.tmp" "$NETWORK_DIR/docker-compose.yml"
}

# Usage: rpc_block_number <service>
rpc_block_number() {
    compose exec -T "$1" wget -qO- --header='Content-Type: application/json' \
        --post-data='{"jsonrpc":"2.0","id":1,"method":"eth_blockNumber","params":[]}' \
        http://127.0.0.1:8545 2> /dev/null | sed -n 's/.*"result":"\(0x[0-9a-f]*\)".*/\1/p'
}

# Starting containers is not success: wait until consensus advances and every
# node, followers included, has synced. Each node is waited for once, in order,
# against one shared deadline.
start_network() {
    local i block deadline
    compose up -d || die "docker compose failed to start the network."
    log_info "Waiting for all nodes to sync..."
    deadline=$((SECONDS + 120))
    for ((i = 1; i <= NODE_COUNT; i++)); do
        until block="$(rpc_block_number "node$i" || true)" && [ -n "$block" ] && ((block >= 2)); do
            if ((SECONDS >= deadline)); then
                compose logs --tail 40 "node$i" >&2 || true
                die "node$i did not sync any blocks within the timeout."
            fi
            sleep 1
        done
    done
}

teardown_network() {
    [ -e "$NETWORK_DIR" ] || return 0
    [ -f "$NETWORK_DIR/$NETWORK_MARKER" ] \
        || die "$NETWORK_DIR was not created by these scripts; refusing to delete it."
    log_info "Cleaning up..."
    if [ -f "$NETWORK_DIR/docker-compose.yml" ]; then
        compose down -v --remove-orphans || die "docker compose down failed; keeping $NETWORK_DIR."
    fi
    rm -rf -- "$NETWORK_DIR"
}
