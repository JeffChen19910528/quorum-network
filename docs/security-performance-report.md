# 壓力測試、弱點掃描與滲透測試報告

測試日期：2026-12-05
環境：Windows 11 + Docker Desktop（20 CPU 分配給 Docker），所有節點與壓測工具在同一台機器。
數字僅供同一環境下的相對比較，不代表正式環境容量。

## 1. 原版基準

原版（commit `245c1b3`）的多節點網路**無法啟動**，吞吐量為 0：

| 嘗試 | 結果 |
|---|---|
| 原樣執行（`ethereum/client-go:latest`） | 三個節點結束：`flag provided but not defined: -mine` |
| 改用 `quorumengineering/quorum:24.4.1` | 三個節點結束：`Fatal: Consensus not specified` |

設計上另有：genesis 的 `extraData` 全為 0（沒有任何 validator）、各節點之間沒有任何連線設定。

## 2. 風險與修正（原版）

| 等級 | 問題 | 修正 |
|---|---|---|
| 嚴重 | HTTP RPC 綁 `0.0.0.0`，開放 `admin,debug,miner,personal`，並解鎖帳戶（`--allow-insecure-unlock`） | 只發佈到 127.0.0.1；僅允許 `eth,net,web3,txpool`；不解鎖任何帳戶 |
| 高 | 結束時 `rm -rf node*`，會刪掉目前目錄下任何 `node` 開頭的檔案（例如 `node_modules`） | 產出物集中在 `network/`，有標記檔才刪除 |
| 高 | 映像與腳本不相容、沒有 validator，網路無法運作 | 重新設計（第 4 節） |
| 高 | 映像弱點（`quorum:24.4.1`：geth 執行檔 2 嚴重 / 51 高 / 65 中，Alpine 套件 3 / 33 / 40） | 自建映像：更新 Go 工具鏈、Go 模組與 Alpine |
| 中 | 節點名稱未驗證（可路徑穿越）；`CHAIN_ID` 直接帶入 `sed` 運算式 | 白名單驗證；改用 bash 字串替換 |
| 中 | 任意名稱的節點目錄不在 `.gitignore`，金鑰與密碼可能被提交 | 固定放在已忽略的 `data/`、`network/` |
| 中 | 從未固定版本的分支 clone 後直接編譯 | 固定 tag 並比對 commit hash |
| 中 | 容器以 root 執行、無任何限制 | 非 root、唯讀檔案系統、移除所有 capability、資源上限 |
| 中 | 沒有 `lsof` 時，埠檢查一律回報「可用」 | 支援 `ss`/`lsof`/`netstat`，三者皆無則中止 |
| 中 | 區塊 gas 上限約 37.6 億，大量交易會產生超大區塊（調校中觀察到換輪） | 上限設為 268,435,456 |
| 中 | `core.autocrlf` 使腳本在工作目錄變成 CRLF，Linux 上無法執行 | 加入 `.gitattributes` 強制 LF |

## 3. 掃描與滲透測試結果（修正後）

| 工具 | 結果 |
|---|---|
| ShellCheck | 通過（原版 LF 版本亦無警告） |
| Semgrep（secrets、dockerfile、security-audit、command-injection 等） | 0 項（預設忽略 `tests/`） |
| Gitleaks | 未發現密鑰 |
| `tests/script_security_test.sh`（惡意輸入） | 全數通過 |
| `tests/pentest.py`（JSON-RPC 攻擊） | 4 節點 56/56、7 節點 98/98 通過 |
| `tests/host_security_test.sh`（容器設定、惡意節點加入） | 全數通過 |
| Trivy：`quorum-hardened` | OS 套件 0；Go 相依套件 0；**go-ethereum 核心仍有 1 嚴重 / 12 高 / 8 中** |
| Trivy：壓測工具映像（僅測試用） | 剩餘 47 高 / 62 中，皆為 Debian 尚無修補版本 |

### 未能修除的殘餘風險

Trivy 對 GoQuorum 的 go-ethereum 核心回報 21 項中以上弱點。依版本號比對，其中 6 項的修補版本早於
GoQuorum 所基於的 1.10.3（很可能是偽版本號造成的誤報），其餘 15 項在本 repo 內無法修補
（需要上游合併或改寫核心）。**未逐一驗證各 CVE 的可利用性。**
目前以縮小暴露面緩解：P2P 不對外、節點白名單、RPC 僅限本機。
若要用於正式環境，應評估改用仍在維護的客戶端（例如 Hyperledger Besu 的 QBFT）。

另外：能連到 RPC 的人可以送出零 gas 交易填滿交易池，這是零 gas price 私鏈的固有特性。
若開放給本機以外使用，需在前面加上驗證與限流的反向代理。

## 4. 重構設計

- 單一 genesis，`extraData` 內含 QBFT validator 清單，每次啟動產生新金鑰。
- validator（預設最多 4 個）彼此全連接；其餘節點為 follower，只連 validator。
- 啟動腳本等到**每個節點**都同步到區塊才回報成功。

### 時間複雜度

N = 節點數，V = validator 數，S = 系統監聽中的埠數，k = 檢查的候選埠數。

| 項目 | 之前 | 之後 |
|---|---|---|
| 埠檢查 | 每個候選埠啟動一次 `lsof`：O(k·S) | 一次快照加雜湊查詢：O(S + k) |
| P2P 連線數（相對於全連接設計） | N(N−1)/2；N=100 時 4,950 | V(V−1)/2 + (N−V)·V；N=100、V=4 時 390 |
| 映像建置 | 每個服務各建一次：N 次 | 全部共用 1 個映像 |
| 金鑰產生 | — | 1 個容器產生全部 N 組 |
| 套件安裝 | 每個缺少的相依各跑一次 `apt update` | 最多一次 |

節點白名單檔案每個節點各存一份 N 筆資料（總量 O(N²)），在上限 100 節點下可忽略。

## 5. 壓力測試

### 寫入（60,000 筆交易、300 個傳送者、4 節點）

| 設定 | end-to-end TPS | 備註 |
|---|---|---|
| 原版 | 0 | 無法啟動 |
| 新拓樸、未調校（5 秒出塊、預設交易池、verbosity 5） | 1,799 | 單次 |
| 調校後，gas 上限 268M、逾時 4 秒（**採用**） | 4,117 / 4,008 | 全部上鏈 |
| gas 上限 268M、逾時 10 秒 | 4,124 / 4,186 | 與 4 秒差異不大 |
| gas 上限 134M、逾時 4 秒 | 2,581 / 2,046 | 較差 |
| gas 上限 134M、逾時 10 秒 | 2,647 / 2,685 | 較差 |
| 調校後、未限制 gas（約 37.6 億） | 4,252 | 單次，出現 1 次換輪 |

未限制 gas 的重複測試因系統記憶體不足被中止，沒有補跑。同一設定的結果會浮動：
268M 設定曾有一次在高併發讀取測試之後只量到 2,339 TPS（6 次換輪）。

### 最終版本（4 節點）

| 測試 | 結果 |
|---|---|
| 讀取，併發 100 | 約 16,000 req/s，p99 8 ms，0 錯誤 |
| 讀取，併發 500（前一版映像） | 約 13,100 req/s，p99 57 ms，0 錯誤 |
| 寫入 30,000 筆 | 30,000 全部上鏈，約 3,600 TPS，送出 p99 40 ms |

### 容錯與擴充（調校過程中的版本）

- 4 個 validator 停掉 1 個：仍持續出塊（約 20 秒出 9 塊，低於正常），期間 10,000 筆交易全部上鏈。
- 4 validator + 3 follower：只對 follower 送出的 5,000 筆交易全部上鏈。

## 6. 未測試的部分

- `install_quorum.sh` 未在 Debian/Ubuntu 上完整執行（相同的編譯步驟已由 Docker 映像建置驗證）。
- `setup_new_node.sh` 是在 Alpine 容器中以映像內的執行檔驗證。
- 未在原生 Linux 的 Docker Engine 上測試。
- 超過 7 個節點的網路未實際啟動。

## 7. 重現方式

```bash
bash tests/script_security_test.sh
DETACH=1 ./scripts/setup_quorum_nodes.sh
./tests/run.sh pentest
./tests/run.sh host
./tests/run.sh stress --transactions 60000 --senders 300
./scripts/teardown.sh
```
