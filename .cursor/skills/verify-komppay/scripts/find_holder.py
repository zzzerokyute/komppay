#!/usr/bin/env python3
"""Find a real $KOMP holder on the fork from the token's own Transfer logs.

usage: find_holder.py <rpc-url> <token> <min-wei> <to-block>

Reads Transfer logs backwards from <to-block>, collects every sender and
recipient, and asks the fork for each balance. Prints "<address> <balance>"
for the largest plain account (no code) holding at least <min-wei>. Contracts
and EIP-7702 delegated accounts are skipped. Exits 1 when none is found within
KOMP_HOLDER_SCAN_BLOCKS (default 400000) blocks.
"""

import json
import os
import sys
import urllib.request

RPC, TOKEN, MIN_WEI, TO_BLOCK = sys.argv[1], sys.argv[2].lower(), int(sys.argv[3]), int(sys.argv[4])
TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
SKIP = {"0x" + "0" * 40, "0x000000000000000000000000000000000000dead", TOKEN}
MAX_SCAN = int(os.environ.get("KOMP_HOLDER_SCAN_BLOCKS", "400000"))


def call(payload):
    req = urllib.request.Request(RPC, json.dumps(payload).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        return json.load(resp)


def batch(method, params_list):
    if not params_list:
        return []
    out = call([{"jsonrpc": "2.0", "id": i, "method": method, "params": p} for i, p in enumerate(params_list)])
    by_id = {r["id"]: r for r in out}
    results = []
    for i in range(len(params_list)):
        r = by_id[i]
        if "error" in r:
            raise RuntimeError("%s: %s" % (method, r["error"]))
        results.append(r["result"])
    return results


seen = set()
best = None
span = 20000
to = TO_BLOCK
scanned = 0
while scanned < MAX_SCAN and to > 0:
    frm = max(0, to - span + 1)
    res = call({"jsonrpc": "2.0", "id": 1, "method": "eth_getLogs",
                "params": [{"address": TOKEN, "topics": [TRANSFER], "fromBlock": hex(frm), "toBlock": hex(to)}]})
    if "error" in res:
        if span <= 500:
            sys.exit("find_holder: eth_getLogs failed: %s" % res["error"])
        span //= 2
        continue
    addrs = []
    for entry in res["result"]:
        for topic in entry["topics"][1:3]:
            addr = "0x" + topic[-40:]
            if addr not in seen and addr not in SKIP:
                seen.add(addr)
                addrs.append(addr)
    data = ["0x70a08231" + "0" * 24 + a[2:] for a in addrs]
    balances = batch("eth_call", [[{"to": TOKEN, "data": d}, "latest"] for d in data])
    rich = [(int(b, 16), a) for a, b in zip(addrs, balances) if int(b, 16) >= MIN_WEI]
    codes = batch("eth_getCode", [[a, "latest"] for _, a in rich])
    for (bal, addr), code in zip(rich, codes):
        if code in ("0x", "0x0", "") and (best is None or bal > best[0]):
            best = (bal, addr)
    print("find_holder: blocks %d..%d, %d new addresses, best so far %s" % (frm, to, len(addrs), best), file=sys.stderr)
    if best is not None:
        break
    scanned += to - frm + 1
    to = frm - 1

if best is None:
    sys.exit("find_holder: no plain account with at least %d wei in the last %d blocks" % (MIN_WEI, scanned))
print(best[1], best[0])
