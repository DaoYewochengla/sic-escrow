// SPDX-License-Identifier: MIT
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { CONTRACT, ENDPOINTS, addPosting, deadlineInfo, decodeTask,
  endpoint, matches, readBoard, usdc } from './board.mjs';

const word = n => BigInt(n).toString(16).padStart(64, '0');
const pack = (...args) => '0x' + args.map(word).join('');
const raw = (status, amount) => pack(11, status === 1 ? 0 : 22, amount, 1000, 800, 0, 50, status, 33, 0, 0);
const version = pack(32, 15, '0x' + Buffer.from('SICEscrow-0.3.0').toString('hex').padEnd(64, '0'));

test('Open tasks have no worker and can be found by exact ID, address or hash', () => {
  const task = decodeTask(7, raw(1, 1));
  assert.equal(task.worker, null);
  assert.equal(task.status, 'Open');
  assert.ok(matches(task, 'Open', '#7'));
  assert.ok(matches(task, '', task.poster.toUpperCase()));
  assert.ok(matches(task, '', task.specHash));
  assert.equal(matches(task, 'Accepted', ''), false);
  assert.equal(matches(task, '', '0'), false);
  assert.throws(() => decodeTask(7, '0x00'));
  assert.throws(() => decodeTask(7, raw(10, 1)));
});

test('posted and remaining amounts stay separate, even for a closed task', () => {
  const task = decodeTask(4, raw(5, 0));
  const event = {
    address: CONTRACT, transactionHash: pack(44), data: pack(5000000, 1000, 33, 50),
    topics: ['0x07de8ee6900cae3cc430b65d983b76e725019e9352ace666ad09cfbafe5c0c96', pack(4), pack(11)]
  };
  addPosting(task, [ { ...event, removed: true }, { ...event, data: pack(5000000, 1000, 34, 50) } ]);
  assert.equal(task.posted, null);
  assert.equal(task.tx, null);
  addPosting(task, [event]);
  assert.equal(task.status, 'Accepted');
  assert.equal(usdc(task.posted), '5.00');
  assert.equal(usdc(task.remaining), '0.00');
  assert.equal(task.tx, pack(44));
});

test('six-decimal USDC and deadlines on both sides of the current time', () => {
  assert.equal(usdc(1n), '0.000001');
  assert.equal(usdc(14925000n), '14.925');
  assert.equal(usdc(null), 'Unavailable');
  assert.equal(deadlineInfo(1000n, 1060000).relative, '1 minute ago');
  assert.equal(deadlineInfo(1000n, 940000).relative, 'in 1 minute');
  assert.equal(deadlineInfo(1797694408n).utc, '2026-12-19 15:33:28 UTC');
  assert.doesNotThrow(() => deadlineInfo(2n ** 64n - 1n));
});

test('endpoint accepts a local RPC but rejects credentials and insecure remote URLs', () => {
  assert.equal(endpoint('http://127.0.0.1:8545'), 'http://127.0.0.1:8545/');
  assert.throws(() => endpoint('https://me:secret@example.com'));
  assert.throws(() => endpoint('http://example.com'));
  assert.throws(() => endpoint('data:,hello'));
});

test('fallback after HTTP 429, unordered batches, pinned block, missing logs', async t => {
  const calls = [];
  t.mock.method(globalThis, 'fetch', async (url, opts) => {
    const requests = JSON.parse(opts.body);
    calls.push(requests);
    if (url === ENDPOINTS[0]) return new Response('', { status: 429 });
    return Response.json(requests.map(({ method, id, params }) => {
      if (method === 'eth_chainId') return { id, result: '0x2105' };
      if (method === 'eth_getBlockByNumber') return { id, result: { number: '0xabcd', timestamp: '0x384' } };
      if (method === 'eth_getLogs') return { id, error: { code: -32011 } };
      assert.equal(method, 'eth_call');
      assert.equal(params[1], '0xabcd');
      assert.equal(params[0].to, CONTRACT);
      const data = params[0].data;
      if (data === '0xffa1ad74') return { id, result: version };
      if (data === '0xfdc3d8d7') return { id, result: pack(3) };
      return { id, result: data.endsWith('2') ? raw(1, 2000000) : raw(5, 0) };
    }).reverse());
  });
  const result = await readBoard();
  assert.equal(result.fallback, true);
  assert.deepEqual(result.tasks.map(t => t.posted), [2000000n, null]);
  assert.equal(calls.length, 6);
});

test('wrong network never reaches eth_call', async t => {
  t.mock.method(globalThis, 'fetch', async () =>
    Response.json([{ id: 0, result: '0x1' }, { id: 1, result: {} }]));
  await assert.rejects(readBoard(), /Base mainnet/);
});
