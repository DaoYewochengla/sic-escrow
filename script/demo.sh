#!/usr/bin/env bash
# Local two-agent SIC demo. Starts Anvil, deploys MockUSDC + SICEscrow, settles one task.
# The key below is Anvil account #0 from the Foundry book. It is public and has no value.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ -d "${HOME}/.foundry/bin" ]]; then
  export PATH="${HOME}/.foundry/bin:${PATH}"
fi

PORT=18545
RPC="http://127.0.0.1:${PORT}"
ANVIL_DEPLOYER_KEY="0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"

for cmd in forge anvil cast node npm; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing ${cmd}. Install Foundry (https://book.getfoundry.sh) and Node.js 20+." >&2
    exit 1
  fi
done

if [[ ! -d lib/forge-std || ! -d lib/openzeppelin-contracts ]]; then
  echo "Missing Foundry dependencies under lib/ (forge-std / openzeppelin-contracts). Run 'make deps' first." >&2
  exit 1
fi

if timeout 1 bash -c "echo >/dev/tcp/127.0.0.1/${PORT}" 2>/dev/null; then
  echo "Port ${PORT} is already in use." >&2
  exit 1
fi

ANVIL_PID=""
cleanup() {
  if [[ -n "${ANVIL_PID}" ]] && kill -0 "${ANVIL_PID}" 2>/dev/null; then
    kill "${ANVIL_PID}" 2>/dev/null || true
    wait "${ANVIL_PID}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

echo "Starting Anvil on ${RPC}"
anvil --host 127.0.0.1 --port "${PORT}" --chain-id 31337 --silent > /tmp/sic-anvil.log 2>&1 &
ANVIL_PID=$!

ready=0
for _ in $(seq 1 50); do
  if cast chain-id --rpc-url "${RPC}" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.1
done
if [[ "${ready}" -ne 1 ]]; then
  echo "Anvil did not become ready. Log:" >&2
  cat /tmp/sic-anvil.log >&2 || true
  exit 1
fi

echo "Deploying MockUSDC and SICEscrow"
export PRIVATE_KEY="${ANVIL_DEPLOYER_KEY}"
forge script script/DeployLocal.s.sol:DeployLocal \
  --rpc-url "${RPC}" \
  --broadcast \
  --non-interactive

if [[ ! -d sdk/node_modules ]]; then
  echo "Installing SDK dependencies"
  npm install --prefix sdk --no-fund --no-audit
fi

echo "Running the two-agent task"
(
  cd sdk
  SIC_RPC_URL="${RPC}" npx tsx scripts/two-agent-demo.ts
)
