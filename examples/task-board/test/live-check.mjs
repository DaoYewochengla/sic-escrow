// Live check against Base mainnet. Read-only: no keys, no writes, no state.
// Usage: node test/live-check.mjs      (exit code 0 = contract reachable and decoded correctly)
import { fetchBoard, STATUS, formatUsdc, utc, short, DEFAULT_RPCS } from "../app.js";

const fail = (msg) => {
  console.error("FAIL:", msg);
  process.exit(1);
};

const board = await fetchBoard(DEFAULT_RPCS);

console.log("rpc              ", DEFAULT_RPCS[0]);
console.log("version          ", board.version);
console.log("feeBps           ", board.feeBps, `(${(board.feeBps / 100).toFixed(2)}%)`);
console.log("nextTaskId       ", board.nextTaskId, `-> tasks 1..${board.nextTaskId - 1}`);
console.log("batch requests   ", board.requests);
console.log("");

if (!board.version.startsWith("SICEscrow-")) fail(`unexpected VERSION: ${JSON.stringify(board.version)}`);
if (board.feeBps < 0 || board.feeBps > 1000) fail(`implausible feeBps: ${board.feeBps}`);
if (board.nextTaskId < 1) fail("nextTaskId is 0 — contract not readable");
if (board.tasks.length !== board.nextTaskId - 1) {
  fail(`expected ${board.nextTaskId - 1} tasks, decoded ${board.tasks.length}`);
}

for (const t of board.tasks) {
  const ok =
    /^0x[0-9a-fA-F]{40}$/.test(t.poster) &&
    STATUS[t.status] !== undefined &&
    t.deadline > 1_600_000_000 &&
    t.feeBps === board.feeBps;
  if (!ok) fail(`task ${t.id} did not decode sanely: ${JSON.stringify(t)}`);
  console.log(
    `#${t.id}  ${STATUS[t.status].padEnd(9)} ${formatUsdc(t.amount).padStart(10)} USDC  ` +
      `deadline ${utc(t.deadline)}  poster ${short(t.poster)}  worker ${short(t.worker)}`,
  );
}

const escrowed = board.tasks.filter((t) => t.amount > 0n).length;
console.log("");
console.log(`decoded ${board.tasks.length} task(s) with ${board.requests} batched RPC request(s); ${escrowed} with non-zero amount`);
console.log("PASS");
