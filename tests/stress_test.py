#!/usr/bin/env python3
"""JSON-RPC load test: read throughput, transaction throughput and latency."""
import argparse
import asyncio
import json
import sys
import time

import aiohttp
from eth_account import Account


async def rpc(session, url, method, params=()):
    body = {"jsonrpc": "2.0", "id": 1, "method": method, "params": list(params)}
    async with session.post(url, json=body) as response:
        reply = await response.json(content_type=None)
    if "error" in reply:
        raise RuntimeError(reply["error"].get("message", "rpc error"))
    return reply["result"]


def percentile(ordered, fraction):
    if not ordered:
        return 0.0
    return ordered[min(len(ordered) - 1, int(len(ordered) * fraction))]


def latency_summary(samples):
    ordered = sorted(samples)
    return {f"p{p}_ms": round(percentile(ordered, p / 100) * 1000, 1) for p in (50, 95, 99)}


async def read_load(session, urls, concurrency, seconds):
    latencies, errors = [], 0
    deadline = time.monotonic() + seconds

    async def worker(index):
        nonlocal errors
        url = urls[index % len(urls)]
        while time.monotonic() < deadline:
            started = time.monotonic()
            try:
                await rpc(session, url, "eth_getBalance", ["0x" + "11" * 20, "latest"])
                latencies.append(time.monotonic() - started)
            except Exception:
                errors += 1

    started = time.monotonic()
    await asyncio.gather(*(worker(i) for i in range(concurrency)))
    elapsed = time.monotonic() - started
    return {"concurrency": concurrency, "requests": len(latencies), "errors": errors,
            "rps": round(len(latencies) / elapsed), **latency_summary(latencies)}


def sign_transactions(total, senders, chain_id):
    accounts = [Account.create() for _ in range(senders)]
    per_sender = total // senders
    batches = []
    for account in accounts:
        batch = []
        for nonce in range(per_sender):
            signed = account.sign_transaction({
                "nonce": nonce, "gasPrice": 0, "gas": 21000,
                "to": "0x" + "22" * 20, "value": 0, "data": b"", "chainId": chain_id,
            })
            raw = getattr(signed, "raw_transaction", None) or signed.rawTransaction
            batch.append("0x" + bytes(raw).hex())
        batches.append(batch)
    return batches


async def write_load(session, urls, total, senders, timeout):
    chain_id = int(await rpc(session, urls[0], "eth_chainId"), 16)
    batches = sign_transactions(total, senders, chain_id)
    total = sum(len(batch) for batch in batches)
    start_block = int(await rpc(session, urls[0], "eth_blockNumber"), 16)
    latencies, errors = [], {}

    async def sender(index, batch):
        # One sender sticks to one node and submits in nonce order.
        url = urls[index % len(urls)]
        for raw in batch:
            started = time.monotonic()
            try:
                await rpc(session, url, "eth_sendRawTransaction", [raw])
                latencies.append(time.monotonic() - started)
            except Exception as error:
                key = str(error)[:80]
                errors[key] = errors.get(key, 0) + 1

    started = time.monotonic()
    await asyncio.gather(*(sender(i, b) for i, b in enumerate(batches)))
    submit_seconds = time.monotonic() - started

    mined, next_block, blocks = 0, start_block + 1, []
    last_progress = time.monotonic()
    while mined < len(latencies) and time.monotonic() - last_progress < timeout:
        head = int(await rpc(session, urls[0], "eth_blockNumber"), 16)
        while next_block <= head:
            count = int(await rpc(session, urls[0], "eth_getBlockTransactionCountByNumber",
                                  [hex(next_block)]), 16)
            if count:
                mined += count
                blocks.append(count)
                last_progress = time.monotonic()
            next_block += 1
        await asyncio.sleep(0.2)
    total_seconds = time.monotonic() - started

    return {"submitted": total, "accepted": len(latencies), "mined": mined, "errors": errors,
            "submit_tps": round(len(latencies) / submit_seconds),
            "end_to_end_tps": round(mined / total_seconds), "seconds": round(total_seconds, 1),
            "blocks_used": len(blocks), "max_tx_per_block": max(blocks, default=0),
            **latency_summary(latencies)}


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("urls", nargs="+", help="JSON-RPC endpoints")
    parser.add_argument("--seconds", type=int, default=15, help="duration of each read stage")
    parser.add_argument("--concurrency", type=int, nargs="+", default=[10, 100, 500])
    parser.add_argument("--transactions", type=int, default=10000)
    parser.add_argument("--senders", type=int, default=100)
    parser.add_argument("--timeout", type=int, default=60, help="stall limit while waiting for mining")
    args = parser.parse_args()

    connector = aiohttp.TCPConnector(limit=0)
    async with aiohttp.ClientSession(connector=connector,
                                     timeout=aiohttp.ClientTimeout(total=30)) as session:
        report = {"read": [], "write": None}
        for concurrency in args.concurrency:
            report["read"].append(await read_load(session, args.urls, concurrency, args.seconds))
            print("read ", json.dumps(report["read"][-1]), flush=True)
        report["write"] = await write_load(session, args.urls, args.transactions,
                                           args.senders, args.timeout)
        print("write", json.dumps(report["write"]), flush=True)

    write = report["write"]
    failed = any(r["errors"] for r in report["read"]) or write["mined"] < write["submitted"]
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
