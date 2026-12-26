export const CHAIN_ID = 97;
export const VEILFLAP_GATE = '0xcFBEDa544766429A5062C1cb6C54C06a512f86b3';
export const DEMO_TOKEN = '0xcf1a722d42C2245B7E089240e085a40D6F20aaf1';
export const MOCK_FLAP_PORTAL = '0xAf8A5530a1F1D94538af127BCaD331138Dd3A21B';
export const FLAP_POOL_LAUNCH_PORTAL = '0x000042108465206185A077Edc3F3fd2b49060000';
export const FLAP_VAULT_PORTAL_TESTNET = '0x027e3704fC5C16522e9393d04C60A3ac5c0d775f';
export const FLAP_TOKEN_LOCKER = '0x0000A8B6741441BB4Ba0DFE313a2bc7b2Cf10000';
export const FLAP_TOKEN_REGISTRY = '0x0000e9f9F5e469f0EEC27F192B4DdDE04D4c0000';
export const MAX_COMMITMENTS = 64;

const UINT256_MAX = (1n << 256n) - 1n;
const ZERO_ADDRESS = /^(?:0x)0{40}$/;
const isUint = (v: unknown): v is bigint => typeof v === 'bigint' && v >= 0n && v <= UINT256_MAX;
const min = (a: bigint, b: bigint) => a < b ? a : b;

function requireUint(name: string, v: unknown): asserts v is bigint {
  if (!isUint(v)) throw new RangeError(`${name} must be a uint256 bigint`);
}

function address(name: string, v: string): `0x${string}` {
  if (typeof v !== 'string' || !/^0x[0-9a-fA-F]{40}$/.test(v) || ZERO_ADDRESS.test(v)) {
    throw new TypeError(`${name} must be a nonzero 20-byte hex address`);
  }
  return v.toLowerCase() as `0x${string}`;
}

export interface AuctionConfig {
  readonly minPrice: bigint;
  readonly uniformDeposit: bigint;
  readonly totalSupply: bigint;
  readonly maxAllocationPerWallet: bigint;
}

export interface BidTerms {
  readonly bidPrice: bigint;
  readonly quantity: bigint;
}

export interface CommitmentPayload extends BidTerms {
  readonly launchId: bigint;
  readonly salt: string;
  readonly recipient: string;
  readonly bidder: string;
  readonly chainId: typeof CHAIN_ID;
  readonly gate: string;
}

/** Each successful commit, including those that never revealed. */
export interface Commitment {
  readonly bidder: string;
  readonly reveal?: BidTerms;
}

export interface Position {
  readonly bidder: string;
  readonly revealed: boolean;
  readonly filled: bigint;
  readonly paid: bigint;
  readonly refund: bigint;
}

export interface ClearingQuote {
  readonly price: bigint;
  readonly sold: bigint;
  readonly raised: bigint;
  readonly uniformDeposit: bigint;
  readonly totalDeposited: bigint;
  readonly totalRefunds: bigint;
  readonly positions: readonly Position[];
}

function validateConfig(c: AuctionConfig): void {
  requireUint('minPrice', c.minPrice);
  requireUint('uniformDeposit', c.uniformDeposit);
  requireUint('totalSupply', c.totalSupply);
  requireUint('maxAllocationPerWallet', c.maxAllocationPerWallet);
  if (c.minPrice === 0n || c.uniformDeposit < c.minPrice ||
      c.uniformDeposit > UINT256_MAX / BigInt(MAX_COMMITMENTS) ||
      c.maxAllocationPerWallet === 0n || c.maxAllocationPerWallet > c.totalSupply) {
    throw new RangeError('Invalid auction math configuration');
  }
}

function validateTerms(terms: BidTerms, c: AuctionConfig): void {
  const { bidPrice, quantity } = terms;
  requireUint('bidPrice', bidPrice);
  requireUint('quantity', quantity);
  if (bidPrice < c.minPrice || quantity === 0n || quantity > c.maxAllocationPerWallet ||
      bidPrice > c.uniformDeposit / quantity) {
    throw new RangeError('Bid must meet reserve, lot cap and deposit coverage');
  }
}

/** Throws for invalid inputs; does not check chain state or salt entropy. */
export function validateCommitmentPayload(payload: CommitmentPayload, config: AuctionConfig): void {
  validateConfig(config);
  validateTerms(payload, config);
  requireUint('launchId', payload.launchId);
  if (payload.launchId === 0n) throw new RangeError('launchId must be positive');
  if (payload.chainId !== CHAIN_ID) throw new RangeError('Expected BSC Testnet (chain 97)');
  const gate = address('gate', payload.gate);
  address('bidder', payload.bidder);
  if (address('recipient', payload.recipient) === gate) throw new TypeError('Recipient cannot be the gate');
  if (typeof payload.salt !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(payload.salt)) {
    throw new TypeError('salt must be 32-byte hex');
  }
}

/** The ABI-encoded preimage, NOT the commitment. Hash with Ethereum Keccak-256 before commit. */
export function encodeCommitmentPayload(payload: CommitmentPayload, config: AuctionConfig): `0x${string}` {
  validateCommitmentPayload(payload, config);
  const word = (v: bigint | string) => (typeof v === 'bigint' ? v.toString(16) : v.slice(2)).padStart(64, '0');
  return `0x${[
    payload.launchId, payload.bidPrice, payload.quantity, payload.salt,
    payload.recipient, payload.bidder, BigInt(payload.chainId), payload.gate,
  ].map(word).join('').toLowerCase()}`;
}

/** Returns the bid's exact refund. Use zero filled lots for an unrevealed commitment. */
export function calculateRefund(deposit: bigint, filled: bigint, price: bigint): bigint {
  requireUint('deposit', deposit);
  requireUint('filled', filled);
  requireUint('price', price);
  const paid = filled * price;
  if (paid > deposit) throw new RangeError('Payment exceeds deposit');
  return deposit - paid;
}

/** Mirrors the gate for the complete set of commitments and accepted reveals. Does not mutate inputs. */
export function calculateClearing(config: AuctionConfig, commitments: readonly Commitment[]): ClearingQuote {
  validateConfig(config);
  if (commitments.length > MAX_COMMITMENTS) throw new RangeError('Too many commitments');
  const seen = new Set<string>();
  const ranked = commitments.map(({ bidder: raw, reveal }) => {
    const bidder = address('bidder', raw);
    if (seen.has(bidder)) throw new TypeError('Duplicate bidder');
    seen.add(bidder);
    if (reveal !== undefined) validateTerms(reveal, config);
    return { bidder, reveal };
  }).sort((a, b) => {
    const ap = a.reveal?.bidPrice ?? 0n;
    const bp = b.reveal?.bidPrice ?? 0n;
    // Fixed-width lowercase hex sorts in numeric address order.
    return ap !== bp ? (ap > bp ? -1 : 1) : (a.bidder < b.bidder ? -1 : 1);
  });
  let remaining = config.totalSupply;
  let price = config.minPrice;
  const fills = ranked.map(({ reveal }) => {
    if (!reveal || remaining === 0n) return 0n;
    const filled = min(min(reveal.quantity, config.maxAllocationPerWallet), remaining);
    remaining -= filled;
    if (remaining === 0n) price = reveal.bidPrice;
    return filled;
  });
  const { uniformDeposit } = config;
  const positions = ranked.map(({ bidder, reveal }, i): Position => ({
    bidder, revealed: reveal !== undefined, filled: fills[i], paid: fills[i] * price,
    refund: calculateRefund(uniformDeposit, fills[i], price),
  }));
  const sold = config.totalSupply - remaining;
  return {
    price, sold, raised: price * sold, uniformDeposit, positions,
    totalDeposited: uniformDeposit * BigInt(positions.length),
    totalRefunds: positions.reduce((sum, p) => sum + p.refund, 0n),
  };
}

/** Checks internal accounting, not ranking correctness or proof of on-chain balances. */
export function checkConservation(quote: ClearingQuote): boolean {
  const { price, sold, raised, uniformDeposit, totalDeposited, totalRefunds, positions } = quote;
  if (![price, sold, raised, uniformDeposit, totalDeposited, totalRefunds].every(isUint) ||
      positions.length > MAX_COMMITMENTS || totalDeposited !== uniformDeposit * BigInt(positions.length)) return false;
  let fills = 0n, payments = 0n, refunds = 0n;
  for (const p of positions) {
    if (![p.filled, p.paid, p.refund].every(isUint) || (!p.revealed && p.filled !== 0n) ||
        p.paid !== p.filled * price || p.paid + p.refund !== uniformDeposit) return false;
    fills += p.filled;
    payments += p.paid;
    refunds += p.refund;
  }
  return sold === fills && raised === payments && totalRefunds === refunds && raised + totalRefunds === totalDeposited;
}
