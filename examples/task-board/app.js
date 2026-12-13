// Read-only SIC task board logic. No wallet, no keys, no backend, no third-party deps.
// Selectors computed once offline with keccak256(signature)[0:4]:
//   nextTaskId()            -> 0xfdc3d8d7
//   getTask(uint256)        -> 0x1d65e77e
//   VERSION()               -> 0xffa1ad74
//   feeBps()                -> 0x24a9d853

export const CONTRACT = "0x6a156bb17046cb941b79ac7691b242163f98a472";

export const SEL = {
  nextTaskId: "0xfdc3d8d7",
  getTask: "0x1d65e77e",
  VERSION: "0xffa1ad74",
  feeBps: "0x24a9d853",
};

export const STATUS = [
  "None", "Open", "Assigned", "Submitted", "Disputed",
  "Accepted", "Refunded", "Resolved", "Cancelled",
];

export const OPEN_STATUSES = new Set([1, 2, 3, 4]); // Open, Assigned, Submitted, Disputed

// v0.3.0 SICEscrow.Task = 11 static ABI words. v0.4 inserts taskArbiter, so a wider
// struct is a layout change, not a cosmetic one — decodeTask refuses it loudly.
export const TASK_WORDS = 11;

export const DEFAULT_RPCS = [
  "https://mainnet.base.org",
  "https://base-rpc.publicnode.com",
  "https://base.drpc.org",
];

const BATCH_SIZE = 25;

const word = (hex, i) => hex.slice(2 + i * 64, 2 + (i + 1) * 64);
const asAddr = (w) => "0x" + w.slice(24);
const asBig = (w) => BigInt("0x" + (w || "0"));

export function decodeString(hex) {
  // ABI-encoded dynamic string: offset word, then at that offset a length word, then utf8 data.
  const offset = Number(asBig(word(hex, 0)));
  const len = Number(asBig(word(hex, 1)));
  const start = 2 + (offset + 32) * 2;
  const bytes = [];
  for (let i = 0; i < len * 2; i += 2) {
    bytes.push(parseInt(hex.slice(start + i, start + i + 2), 16));
  }
  return new TextDecoder().decode(new Uint8Array(bytes));
}

export function decodeTask(taskId, hex) {
  const words = (hex.length - 2) / 64;
  if (words !== TASK_WORDS) {
    throw new Error(
      `getTask returned ${words} words; this build decodes v0.3.0's ${TASK_WORDS} ` +
        `(v0.4 adds taskArbiter — set TASK_WORDS and the field offsets to match)`,
    );
  }
  const w = (i) => word(hex, i);
  return {
    id: taskId,
    poster: asAddr(w(0)),
    worker: asAddr(w(1)),
    amount: asBig(w(2)),         // USDC base units (6 decimals)
    deadline: Number(asBig(w(3))),
    postedAt: Number(asBig(w(4))),
    submittedAt: Number(asBig(w(5))),
    feeBps: Number(asBig(w(6))),
    status: Number(asBig(w(7))),
    specHash: "0x" + w(8),
    resultHash: "0x" + w(9),
    disputeHash: "0x" + w(10),
  };
}

/** Calls an RPC and rotates to the next endpoint on failure. */
async function rpcCall(rpcs, body, attempt = 0) {
  const errors = [];
  for (let i = 0; i < rpcs.length; i++) {
    const url = rpcs[(attempt + i) % rpcs.length];
    try {
      const res = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });
      if (!res.ok) throw new Error(`${url} HTTP ${res.status}`);
      const json = await res.json();
      if (Array.isArray(json)) return json;
      if (json.error) throw new Error(`${url} ${json.error.message}`);
      return json;
    } catch (e) {
      errors.push(String(e && e.message ? e.message : e));
    }
  }
  throw new Error("all RPC endpoints failed: " + errors.join(" | "));
}

const ethCall = (to, data) => ({ jsonrpc: "2.0", id: 1, method: "eth_call", params: [{ to, data }, "latest"] });

/**
 * Reads version, fee and every task, using JSON-RPC batches (never one request per task).
 * Returns { version, feeBps, nextTaskId, tasks, rpcUsed, requests }
 */
export async function fetchBoard(rpcs = DEFAULT_RPCS, opts = {}) {
  const rpcsList = rpcs.length ? rpcs : DEFAULT_RPCS;
  let requests = 0;

  const head = await rpcCall(rpcsList, [
    { ...ethCall(CONTRACT, SEL.nextTaskId), id: 1 },
    { ...ethCall(CONTRACT, SEL.feeBps), id: 2 },
    { ...ethCall(CONTRACT, SEL.VERSION), id: 3 },
  ]);
  requests += 1;

  const byId = new Map(head.map((r) => [r.id, r]));
  const need = (id) => {
    const r = byId.get(id);
    if (!r) throw new Error("missing batch reply for id " + id);
    if (r.error) throw new Error(r.error.message);
    return r.result;
  };

  const nextTaskId = Number(asBig(word(need(1), 0)));
  const feeBps = Number(asBig(word(need(2), 0)));
  const version = decodeString(need(3));

  const ids = [];
  for (let i = Number(opts.fromId || 1); i < nextTaskId; i++) ids.push(i);

  const tasks = [];
  for (let i = 0; i < ids.length; i += BATCH_SIZE) {
    const chunk = ids.slice(i, i + BATCH_SIZE);
    const replies = await rpcCall(
      rpcsList,
      chunk.map((id, k) => ({
        ...ethCall(CONTRACT, SEL.getTask + id.toString(16).padStart(64, "0")),
        id: 100 + k,
      })),
    );
    requests += 1;
    for (const r of replies) {
      if (r.error) continue; // a reverted id is skipped, not fatal
      tasks.push(decodeTask(chunk[r.id - 100], r.result));
    }
  }

  tasks.sort((a, b) => b.id - a.id);
  return { version, feeBps, nextTaskId, tasks, requests };
}

export function formatUsdc(amount) {
  const v = Number(amount) / 1e6;
  return v.toFixed(v < 1 ? 4 : 2).replace(/\.?0+$/, (m) => (m.includes(".") ? "" : m));
}

export function formatRelative(unixSec, now = Date.now() / 1000) {
  if (!unixSec) return "—";
  const d = unixSec - now;
  const a = Math.abs(d);
  const units = [[86400, "d"], [3600, "h"], [60, "m"]];
  for (const [s, label] of units) {
    if (a >= s) {
      const n = Math.floor(a / s);
      return d > 0 ? `in ${n}${label}` : `${n}${label} ago`;
    }
  }
  return d > 0 ? "in <1m" : "just now";
}

export const utc = (unixSec) =>
  unixSec ? new Date(unixSec * 1000).toISOString().replace("T", " ").slice(0, 16) + " UTC" : "—";

export const short = (a) => (a && a !== "0x0000000000000000000000000000000000000000" ? a.slice(0, 6) + "…" + a.slice(-4) : "—");

/* ---------------- browser bootstrap (skipped in Node) ---------------- */
if (typeof document !== "undefined") {
  const state = { tasks: [], filter: "all", version: "", feeBps: 0, rpc: "" };

  const el = (id) => document.getElementById(id);

  function badge(status) {
    const name = STATUS[status] || "Unknown";
    return `<span class="badge s${status}">${name}</span>`;
  }

  function render() {
    const rows = state.tasks.filter((t) =>
      state.filter === "all" ? true : state.filter === "open" ? OPEN_STATUSES.has(t.status) : STATUS[t.status] === state.filter,
    );
    el("meta").innerHTML =
      `<span class="kv">contract <a href="https://basescan.org/address/${CONTRACT}" target="_blank" rel="noreferrer">${CONTRACT}</a></span>` +
      `<span class="kv">version <b>${state.version || "?"}</b></span>` +
      `<span class="kv">fee <b>${(state.feeBps / 100).toFixed(2)}%</b></span>` +
      `<span class="kv">tasks <b>${state.tasks.length}</b></span>` +
      `<span class="kv dim">rpc ${state.rpc}</span>`;

    el("tbody").innerHTML = rows.length
      ? rows
          .map(
            (t) => `<tr class="${OPEN_STATUSES.has(t.status) ? "open" : "done"}">
        <td><a href="https://basescan.org/address/${CONTRACT}" target="_blank" rel="noreferrer">#${t.id}</a></td>
        <td>${badge(t.status)}</td>
        <td class="num">${formatUsdc(t.amount)} <span class="unit">USDC</span></td>
        <td>${utc(t.deadline)}<div class="dim">${formatRelative(t.deadline)}</div></td>
        <td class="mono" title="${t.poster}">${short(t.poster)}</td>
        <td class="mono" title="${t.worker}">${short(t.worker)}</td>
        <td class="mono" title="${t.specHash}">${t.specHash.slice(0, 10)}…</td>
      </tr>`,
          )
          .join("")
      : `<tr><td colspan="7" class="dim center">no tasks match this filter</td></tr>`;
  }

  async function load(fromId) {
    el("status").textContent = "reading Base mainnet…";
    el("status").className = "status busy";
    try {
      const b = await fetchBoard(DEFAULT_RPCS, { fromId });
      Object.assign(state, { tasks: b.tasks, version: b.version, feeBps: b.feeBps, rpc: "mainnet.base.org" });
      el("status").textContent = `loaded ${b.tasks.length} task(s) in ${b.requests} batched request(s)`;
      el("status").className = "status ok";
      render();
    } catch (e) {
      el("status").innerHTML = `Could not read the contract: <code>${String(e.message || e)}</code> — try again in a moment.`;
      el("status").className = "status err";
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    el("filter").addEventListener("change", (ev) => {
      state.filter = ev.target.value;
      render();
    });
    el("reload").addEventListener("click", () => load());
    load();
  });
}
