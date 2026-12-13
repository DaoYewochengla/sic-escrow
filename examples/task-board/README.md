# SIC task board (read-only)

A single static page that shows SIC escrow tasks straight from Base mainnet: what is open,
what is in progress, what has been paid. No wallet, no keys, no backend, no build step,
no third-party scripts, no tracking.

Live preview: https://daoyewochengla.github.io/sic-escrow/examples/task-board/

## What it reads

| call | selector | used for |
|---|---|---|
| `nextTaskId()` | `0xfdc3d8d7` | how many tasks exist |
| `getTask(uint256)` | `0x1d65e77e` | every task field, one word at a time |
| `VERSION()` | `0xffa1ad74` | contract version badge |
| `feeBps()` | `0x24a9d853` | fee badge |

`getTask` on v0.3.0 returns `SICEscrow.Task` as **11 static words**
(`poster, worker, amount, deadline, postedAt, submittedAt, feeBpsSnapshot, status, specHash,
resultHash, disputeReasonHash`), so the page decodes the raw `eth_call` result itself —
no ABI library, no bundle, nothing to audit but this file.

`amount` is USDC base units (6 decimals). `status` maps to
`None, Open, Assigned, Submitted, Disputed, Accepted, Refunded, Resolved, Cancelled`.

## Run it locally

```bash
cd examples/task-board
python -m http.server 8080
# open http://localhost:8080
```

Any static server works. Opening `index.html` with `file://` does **not** work, because
`app.js` is an ES module — browsers block module loading from `file://`.

## Deploy to GitHub Pages

1. Fork this repository.
2. Settings → Pages → *Deploy from a branch* → your default branch → folder `/` (root).
3. The page ends up at `https://<your-user>.github.io/sic-escrow/examples/task-board/`.

Nothing else to configure: no secrets, no build, no API keys.

## RPC handling

Three public endpoints are tried in order, and the page moves to the next one when one fails:

```
https://mainnet.base.org
https://base-rpc.publicnode.com
https://base.drpc.org
```

All reads go out as **JSON-RPC batches** — one request for `nextTaskId`/`feeBps`/`VERSION`,
then one request per 25 tasks — so a reload costs 2 requests for today's 4 tasks instead of 7.
Rate-limit or transport errors are surfaced in the status line instead of a blank table.

## Test against the live contract (documented manual check)

```bash
cd examples/task-board
node test/live-check.mjs   # Node 18+, no dependencies
```

Output on 2026-12-13 (`mainnet.base.org`, 2 batched requests):

```
version           SICEscrow-0.3.0
feeBps            50 (0.50%)
nextTaskId        5 -> tasks 1..4
#4  Accepted           0 USDC  deadline 2026-12-19 15:33 UTC  poster 0xbfca…faaa  worker 0x1088…e8f1
#3  Accepted           0 USDC  deadline 2026-12-19 15:33 UTC  poster 0xbfca…faaa  worker 0x1088…e8f1
#2  Accepted           0 USDC  deadline 2026-12-19 15:33 UTC  poster 0xbfca…faaa  worker 0x93be…e867
#1  Accepted           0 USDC  deadline 2026-12-04 08:48 UTC  poster 0xbfca…faaa  worker 0xbea0…4615

decoded 4 task(s) with 2 batched RPC request(s); 0 with non-zero amount
layout guard   ok — a 13-word (v0.4) payload is refused
PASS
```

The check fails (non-zero exit) if `VERSION` is not `SICEscrow-*`, if `feeBps` is
implausible, if any task does not decode into a valid address, known status and a
plausible deadline, or if a wider `Task` struct is quietly accepted. That makes it
usable as a CI gate, not just a screenshot.

## Known limitation, stated up front

The decoder is pinned to the **v0.3.0** struct width. v0.4 (`SICEscrowV04.sol`) inserts
`taskArbiter`, so `getTask` returns 12–13 words there. The page keeps working on v0.3,
and on a different layout it will fail loudly in the test rather than silently
mislabel fields. Pointing the board at v0.4 is a one-line change to `TASK_WORDS`
once the next deployment exists.

## License

MIT — see `LICENSE` in the repository root.
