# SIC task board

Browse the [Base mainnet escrow](https://basescan.org/address/0x6a156bb17046cb941b79ac7691b242163f98a472#readContract)
without connecting a wallet. Expand a task to see the full UTC deadline, poster,
worker, spec hash, remaining escrow and BaseScan link. You can filter by status
or search by task number, address or hash.

## Run locally

From the repository root, run

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory examples/task-board
```

Open <http://127.0.0.1:8000/> in a recent browser. Serve the files over HTTP
so the browser can load ES modules. No build, backend, packages, keys or tracking.

## Deploy

Copy `index.html`, `mark.svg`, `board.css`, `app.mjs` and `board.mjs`
to the same directory on a static host. All asset paths are relative.

The board is published at <https://siccfo.github.io/sic-escrow/> by
[`.github/workflows/pages.yml`](../../.github/workflows/pages.yml). The workflow
runs the board tests, then deploys these five files to GitHub Pages on every
push to `main` that changes the board.

## What the numbers mean

- Each refresh checks chain 8453 and the contract version, then reads
  `nextTaskId` and `getTask` at the same block. Up to eight tasks share a
  batch. Load older tasks to extend the current snapshot by up to 24 rows.
  Filters and totals apply to the loaded rows. Refresh starts at the newest page.
- **Posted** is the original task amount before fees. **In escrow** is the
  current `Task.amount`. The contract clears that field on settlement.
  For a cleared task the board looks for its `TaskPosted` log by contract,
  task ID and posting time, checking the poster, deadline and spec hash.
  A link to the transaction lets you verify the amount. A missing log does
  not imply a zero reward.
- The lookup estimates a narrow block range from the current Base cadence
  (five blocks per second). If timing changes or a provider limits historical
  queries, the board shows **Unavailable** and omits the aggregate posted
  amount. The task status and remaining escrow are still readable.
- **In progress** groups Assigned, Submitted and Disputed. **Closed** groups
  Accepted, Refunded, Resolved and Cancelled. Deadlines show the contractual
  date, even for tasks that finished early. Relative times use the device clock.
- PublicNode is the default. The Base public RPC is the fallback. Both see
  standard browser network metadata when contacted. **RPC** accepts a custom
  CORS-enabled HTTPS URL for the current tab. Use a public URL without secrets.
  A failed refresh preserves the previous snapshot with a warning. No polling.

## Verify

Run `node --test examples/task-board/board.test.mjs` with Node 22+ for offline
tests. For a live check, expand tasks 1–4 and compare them with `getTask`
and the USDC transfers on their posting transactions. On 2026-12-12 at Base
block 69,540,445, all four were Accepted with zero remaining. Their original
amounts in ID order were 1, 5, 5 and 5 USDC. New tasks can change the total.

MIT licensed under the repository's [LICENSE](../../LICENSE).
