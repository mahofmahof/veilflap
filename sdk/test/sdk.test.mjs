import assert from 'node:assert/strict';
import test from 'node:test';
import {
  CHAIN_ID, VEILFLAP_GATE, calculateClearing, calculateRefund, checkConservation,
  encodeCommitmentPayload, validateCommitmentPayload,
} from '@veilflap/sdk';

const bidder = n => `0x${n.toString(16).padStart(40, '0')}`;
const milli = 10n ** 15n; // 0.001 tBNB in wei
const config = { minPrice: milli, uniformDeposit: 10n * milli, totalSupply: 5n, maxAllocationPerWallet: 3n };
const reveal = (n, bidPrice, quantity = 3n) => ({ bidder: bidder(n), reveal: { bidPrice, quantity } });
const payload = {
  launchId: 1n, bidder: bidder(0x100), recipient: bidder(0x500), gate: VEILFLAP_GATE,
  chainId: CHAIN_ID, bidPrice: 3n * milli, quantity: 3n, salt: `0x${'ab'.repeat(32)}`,
};

test('commitment preimage uses the eight static ABI words in Solidity order', () => {
  assert.doesNotThrow(() => validateCommitmentPayload(payload, config));
  const encoded = encodeCommitmentPayload(payload, config);
  const words = encoded.slice(2).match(/.{64}/g);
  assert.equal(encoded.length, 2 + 8 * 64);
  assert.deepEqual(words.map(word => BigInt(`0x${word}`)), [
    1n, 3_000_000_000_000_000n, 3n, BigInt(payload.salt), 0x500n, 0x100n, 97n, BigInt(VEILFLAP_GATE),
  ]);
  for (const other of [{ launchId: 2n }, { bidder: bidder(3) }, { gate: bidder(4) }]) {
    assert.notEqual(encodeCommitmentPayload({ ...payload, ...other }, config), encoded);
  }
});

test('payload validation rejects invalid domains, encodings and reveal terms', () => {
  for (const patch of [
    { chainId: 56 }, { launchId: 0n }, { launchId: 1n << 256n }, { salt: '0x00' },
    { gate: '0x1' }, { bidder: bidder(0) }, { recipient: bidder(0) },
    { recipient: VEILFLAP_GATE.toLowerCase() }, { bidPrice: milli - 1n },
    { bidPrice: 4n * milli }, { quantity: 4n }, { quantity: 0n }, { quantity: 3 },
  ]) assert.throws(() => validateCommitmentPayload({ ...payload, ...patch }, config));
});

test('judge scenario: marginal partial fill, losing reveal and unrevealed reclaim', () => {
  const q = calculateClearing(config, [
    reveal(3, 15n * milli / 10n, 2n), reveal(2, 2n * milli), reveal(1, 3n * milli), { bidder: bidder(4) },
  ]);
  assert.deepEqual([q.price, q.sold, q.raised, q.totalDeposited, q.totalRefunds],
    [2n * milli, 5n, 10n * milli, 40n * milli, 30n * milli]);
  assert.deepEqual(q.positions.map(({ filled, refund, revealed }) => [filled, refund / milli, revealed]), [
    [3n, 4n, true], [2n, 6n, true], [0n, 10n, true], [0n, 10n, false],
  ]);
  assert.equal(checkConservation(q), true);
});

test('ties rank by numeric address independently of reveal order and address casing', () => {
  const a = { ...reveal(0xa, 2n * milli), bidder: bidder(0xa).replace(/a$/, 'A') };
  const b = reveal(0x10, 2n * milli);
  const input = Object.freeze([b, a]);
  const quote = calculateClearing(config, input);
  assert.deepEqual(quote.positions.map(x => [x.bidder, x.filled]), [[bidder(0xa), 3n], [bidder(0x10), 2n]]);
  assert.deepEqual(calculateClearing(config, [a, b]), quote);
});

test('reserve clears on undersubscription or no reveals', () => {
  for (const bids of [[], [{ bidder: bidder(1) }], [reveal(1, 3n * milli)]]) {
    const q = calculateClearing(config, bids);
    assert.equal(q.price, milli);
    assert.equal(q.sold, bids[0]?.reveal ? 3n : 0n);
    assert.equal(checkConservation(q), true);
  }
});

test('64 maximum deposits stay exact at the uint256 boundary; reject invalid inputs', () => {
  const deposit = ((1n << 256n) - 1n) / 64n;
  const big = { minPrice: deposit, uniformDeposit: deposit, totalSupply: 64n, maxAllocationPerWallet: 1n };
  const bids = Array.from({ length: 64 }, (_, i) => reveal(i + 1, deposit, 1n));
  const q = calculateClearing(big, bids);
  assert.equal(q.raised, 64n * deposit);
  assert.equal(q.totalRefunds, 0n);
  assert.equal(checkConservation(q), true);
  assert.throws(() => calculateClearing(big, [...bids, reveal(65, deposit, 1n)]), /Too many/);
  assert.throws(() => calculateClearing({ ...big, uniformDeposit: deposit + 1n }, bids), /configuration/);
  assert.throws(() => calculateClearing(config, [reveal(10, milli), { bidder: bidder(10).replace(/a$/, 'A') }]), /Duplicate/);
  assert.throws(() => calculateClearing(config, [reveal(1, milli, 4n)]), /lot cap/);
});

test('standalone refund rejects underflow; conservation rejects tampering', () => {
  assert.equal(calculateRefund(10n * milli, 3n, 2n * milli), 4n * milli);
  assert.throws(() => calculateRefund(milli, 2n, milli), /exceeds deposit/);
  assert.throws(() => calculateRefund(milli, -1n, milli), /uint256/);
  const q = calculateClearing(config, [reveal(1, 2n * milli)]);
  assert.equal(checkConservation({ ...q, totalRefunds: q.totalRefunds + 1n }), false);
  assert.equal(checkConservation({ ...q, positions: [{ ...q.positions[0], revealed: false }] }), false);
  assert.equal(checkConservation({ ...q, raised: q.raised + 1n, totalRefunds: q.totalRefunds - 1n }), false);
});
