# quorum-network

Shell scripts for installing [ConsenSys Quorum](https://github.com/ConsenSys/quorum) and
bootstrapping a local Quorum (QBFT) test network, either as a single standalone node or as a
multi-node network running under Docker Compose.

## Project layout

```
quorum-network/
├── config/
│   └── genesis.template.json   # shared genesis template (chainId is substituted at runtime)
└── scripts/
    ├── lib/
    │   └── common.sh            # shared helpers: dependency checks, port lookup, genesis
    │                             # rendering, random password generation
    ├── chmod_shell_scripts.sh   # marks all *.sh files in the repo executable (755)
    ├── install_quorum.sh        # installs build deps, clones and compiles Quorum (geth)
    ├── setup_new_node.sh        # initializes and starts a single standalone node
    └── setup_quorum_nodes.sh    # generates Dockerfile/docker-compose.yml and starts an
                                   # N-node network via Docker Compose
```

All node-setup scripts share genesis creation and port-selection logic through
`scripts/lib/common.sh` instead of duplicating it, so changes (e.g. a different chain ID or
genesis config) only need to be made in one place.

## Prerequisites

- Debian/Ubuntu-like environment with `sudo` and `apt` (used by `install_quorum.sh`)
- `git`, `make`, Go (installed automatically if missing)
- Docker and Docker Compose (only required for `setup_quorum_nodes.sh`)

## Usage

Run the scripts from the repository root, in order:

```bash
./scripts/chmod_shell_scripts.sh   # 1. make all scripts executable
./scripts/install_quorum.sh        # 2. install dependencies, clone & build Quorum
```

Then pick one of the following depending on what you want to run:

```bash
./scripts/setup_new_node.sh        # 3a. start a single standalone node
# or
./scripts/setup_quorum_nodes.sh    # 3b. start a local N-node network via Docker Compose
```

### Configuration

Scripts read overridable environment variables instead of hardcoded values:

| Variable       | Used by                    | Default |
|----------------|-----------------------------|---------|
| `CHAIN_ID`     | `setup_new_node.sh`, `setup_quorum_nodes.sh` | `10` |
| `NETWORK_ID`   | `setup_new_node.sh`         | `10` |
| `HTTP_PORT`    | `setup_new_node.sh`         | `22000` |
| `NODE_COUNT`   | `setup_quorum_nodes.sh`     | `3` |
| `BASE_PORT`    | `setup_quorum_nodes.sh`     | `22000` |
| `QUORUM_REPO`  | `install_quorum.sh`         | `https://github.com/ConsenSys/quorum.git` |

Example: `NODE_COUNT=5 BASE_PORT=23000 ./scripts/setup_quorum_nodes.sh`

## Security notes

- Each node gets a **randomly generated** account password, written to a `password.txt` file
  (mode `600`) inside that node's data directory — no shared hardcoded password.
- `chmod_shell_scripts.sh` sets scripts to `755` (owner read/write/execute, group/other
  read/execute), not world-writable `777`.
- Generated node data directories, `password.txt`, `genesis.json`, and the Docker artifacts
  produced by `setup_quorum_nodes.sh` are all git-ignored — see `.gitignore`.
- These scripts stand up an **insecure local test network** (unlocked accounts, zero gas price,
  no discovery). Do not use it for anything beyond local development/testing.
