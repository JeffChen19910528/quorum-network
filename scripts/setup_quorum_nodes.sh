#!/bin/bash
# Sets up and starts a local multi-node Quorum network using Docker Compose.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

CHAIN_ID="${CHAIN_ID:-10}"
NODE_COUNT="${NODE_COUNT:-3}"
BASE_PORT="${BASE_PORT:-22000}"

# Creates genesis.json, an account password file, and a docker-compose
# service entry for a single node.
create_node_files() {
    local node_name="$1"
    local http_port="$2"

    mkdir -p "$node_name"
    render_genesis "$CHAIN_ID" "$node_name/genesis.json"
    generate_password_file "$node_name" > /dev/null

    cat >> docker-compose.yml <<EOF
  $node_name:
    build: .
    volumes:
      - ./$node_name:/qdata
    ports:
      - "$http_port:22000"
    environment:
      - NODENAME=$node_name
      - QUORUM_NETWORK_ID=$CHAIN_ID
    networks:
      - quorum-network

EOF
}

cat > Dockerfile <<EOF
FROM ethereum/client-go:latest

RUN apk add --no-cache bash curl

COPY start-node.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/start-node.sh

ENTRYPOINT ["start-node.sh"]
EOF

cat > start-node.sh <<'EOF'
#!/bin/bash
set -euo pipefail

if [ ! -d /qdata/geth/chaindata ]; then
    echo "Initializing node ${NODENAME}..."
    geth --datadir /qdata init /qdata/genesis.json
fi

PASSWORD_FILE=/qdata/password.txt

if [ ! -d /qdata/keystore ] || [ -z "$(ls -A /qdata/keystore)" ]; then
    echo "Creating new account for ${NODENAME}..."
    geth --datadir /qdata account new --password "$PASSWORD_FILE" | grep -o '0x[0-9a-fA-F]\+' > /qdata/account.txt
fi

ACCOUNT=$(cat /qdata/account.txt)

exec geth --datadir /qdata \
    --networkid "${QUORUM_NETWORK_ID}" \
    --nodiscover \
    --verbosity 5 \
    --syncmode full \
    --mine \
    --miner.threads 1 \
    --miner.gasprice 0 \
    --emitcheckpoints \
    --http \
    --http.addr 0.0.0.0 \
    --http.port 22000 \
    --http.api admin,db,eth,debug,miner,net,shh,txpool,personal,web3,quorum \
    --unlock "$ACCOUNT" \
    --allow-insecure-unlock \
    --password "$PASSWORD_FILE"
EOF
chmod +x start-node.sh

cat > docker-compose.yml <<EOF
version: '3.8'

services:
EOF

port="$BASE_PORT"
for i in $(seq 1 "$NODE_COUNT"); do
    node_name="node$i"
    port=$(find_next_port "$port")
    create_node_files "$node_name" "$port"
    port=$((port + 1))
done

cat >> docker-compose.yml <<EOF

networks:
  quorum-network:
    driver: bridge
EOF

cleanup() {
    log_info "Cleaning up..."
    docker-compose down -v || true
    docker rm -f "$(docker ps -a -q --filter name=quorum-network_node)" 2>/dev/null || true
    docker rmi -f "$(docker images -q --filter reference='quorum-network_node*')" 2>/dev/null || true
    rm -rf Dockerfile docker-compose.yml start-node.sh node*
}
trap cleanup EXIT

if docker-compose up -d; then
    log_info "Quorum nodes have been started. Use 'docker-compose logs -f' to view logs."
else
    log_error "Error starting Quorum nodes."
    exit 1
fi

echo "Press Ctrl+C to stop the nodes and clean up."
read -r -d '' _ </dev/tty || true
