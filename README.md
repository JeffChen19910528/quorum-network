# quorum-network

Shell scripts for building [GoQuorum](https://github.com/Consensys/quorum) and bootstrapping a
local QBFT test network, either as a single standalone node or as a multi-node network running
under Docker Compose.

## Project layout

```
quorum-network/
├── config/
│   └── genesis.template.json     # shared QBFT genesis template
├── docker/
│   ├── Dockerfile                # hardened GoQuorum image (patched toolchain and modules)
│   └── patched-modules.txt       # module versions shared by the image and install_quorum.sh
├── scripts/
│   ├── lib/
│   │   ├── common.sh             # logging, input validation, ports, genesis rendering
│   │   ├── qbft.sh               # validator extraData (RLP) encoding
│   │   ├── keygen.sh             # node identity generation
│   │   └── network.sh            # Compose file generation and network lifecycle
│   ├── chmod_shell_scripts.sh
│   ├── install_quorum.sh         # builds a pinned, patched GoQuorum from source
│   ├── setup_new_node.sh         # starts a single standalone node
│   ├── setup_quorum_nodes.sh     # starts an N-node network via Docker Compose
│   └── teardown.sh               # removes the Compose network and generated files
├── tests/                        # script security tests, penetration test, load test
└── docs/
    └── security-performance-report.md
```

## Prerequisites

- `setup_quorum_nodes.sh`: bash 4+, Docker with Compose v2. Nothing else; the Quorum image is
  built automatically on first run.
- `install_quorum.sh` / `setup_new_node.sh`: Debian/Ubuntu-like Linux and **Go 1.25+**
  (distribution packages are often older; see <https://go.dev/dl/>).

## Usage

Run from the repository root.

### Multi-node network (Docker)

```bash
./scripts/setup_quorum_nodes.sh              # 4 validators; Ctrl+C stops and deletes it
DETACH=1 ./scripts/setup_quorum_nodes.sh     # keep running in the background
./scripts/teardown.sh                        # stop and delete a detached network
NODE_COUNT=10 ./scripts/setup_quorum_nodes.sh # 4 validators + 6 follower (RPC) nodes
```

RPC endpoints are written to `network/endpoints.txt` (default `http://127.0.0.1:22000` upward).
The script returns success only after the chain is actually producing blocks.

### Single node (native)

```bash
./scripts/install_quorum.sh
source ~/.bashrc
NODE_NAME=alpha ./scripts/setup_new_node.sh   # data in data/alpha/, stop with: kill $(cat data/alpha/geth.pid)
```

### Sending transactions

Nodes hold **no unlocked accounts**. Sign transactions in your client and submit them with
`eth_sendRawTransaction` (gas price is 0). Administrative calls are available over IPC only:

```bash
cd network && docker compose exec node1 geth attach /qdata/geth.ipc
```

## Configuration

| Variable          | Used by      | Default                 | Notes |
|-------------------|--------------|-------------------------|-------|
| `CHAIN_ID`        | both         | `10`                    | |
| `NODE_COUNT`      | network      | `4`                     | 1–100 |
| `VALIDATOR_COUNT` | network      | `min(NODE_COUNT, 4)`    | 1–10; 4+ needed to tolerate a faulty node |
| `BASE_PORT`       | network      | `22000`                 | busy ports are skipped |
| `BLOCK_PERIOD`    | both         | `1`                     | seconds |
| `REQUEST_TIMEOUT` | both         | `max(4, 2×BLOCK_PERIOD)`| QBFT round timeout, seconds |
| `BLOCK_GAS_LIMIT` | both         | `268435456`             | about 12,700 plain transfers per block |
| `RPC_BIND`        | both         | `127.0.0.1`             | non-loopback also needs `ALLOW_REMOTE_RPC=1` |
| `RPC_API`         | both         | `eth,net,web3`          | only `eth`, `net`, `web3`, `txpool` are accepted |
| `SUBNET_PREFIX`   | network      | `172.28.240`            | change if the /24 clashes with an existing one |
| `NODE_MEMORY`     | network      | `1g`                    | per-node memory limit |
| `QUORUM_IMAGE`    | network      | `quorum-hardened:24.4.1`| set `REBUILD=1` to rebuild |
| `DETACH`          | network      | `0`                     | |
| `NODE_NAME`       | single node  | prompt                  | |
| `NETWORK_ID`      | single node  | `10`                    | |
| `HTTP_PORT`       | single node  | `22000`                 | |
| `P2P_PORT`        | single node  | `30303`                 | |

## Design

- **One shared genesis** containing the QBFT validator set, generated for every run.
- **Bounded validator set.** Validators are fully meshed; followers dial only validators. With
  `V` validators and `N` nodes the network has `V(V−1)/2 + (N−V)·V` connections, linear in `N`,
  instead of `N(N−1)/2`.
- **Single-pass generation.** One container creates all node keys, one image serves all nodes, and
  listening ports are read once and then looked up in constant time.

## Tests

```bash
bash tests/script_security_test.sh            # hostile input; no Docker needed
DETACH=1 ./scripts/setup_quorum_nodes.sh
./tests/run.sh pentest                        # JSON-RPC attacks
./tests/run.sh host                           # container hardening and rogue-peer attempt
./tests/run.sh stress                         # read and transaction load
./scripts/teardown.sh
```

## Security notes

- JSON-RPC is published on loopback only and exposes no `personal`, `admin`, `debug`, `miner` or
  `istanbul` namespace. P2P is not published, and the network is permissioned.
- Containers run as an unprivileged user with a read-only root filesystem and no capabilities.
- Node keys live under `network/` or `data/` with owner-only permissions; both are git-ignored.
- **GoQuorum's core is based on an old go-ethereum release** and carries advisories that this
  repository cannot patch. See the report in `docs/`. Use this for local development and testing,
  not as a production deployment.
