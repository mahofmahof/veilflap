# @veilflap/sdk

Dependency-free at runtime. The SDK models BSC Testnet (chain 97) VeilFlap commitments, allocations and refunds. It does not connect to a wallet, read chain state, or call Flap. Canonical Flap address exports are references, not compatible adapters for the gate's mock hook.

## Build and use

From this directory with Node 22:

```sh
npm ci
npm run build
node --test
npm pack
```

Install the resulting `veilflap-sdk-0.1.0.tgz` in a consuming project. See the [repository README](../README.md#veilflapsdk) for a clearing example.

## Commitments

- `validateCommitmentPayload(payload, config)` throws on invalid types, domain or reveal terms. Pass the gate's actual auction math config. All uint256 values are `bigint`; `chainId` is the number `97`. Addresses are validated as nonzero 20-byte hex, not by checksum.
- `encodeCommitmentPayload(payload, config)` returns the Solidity ABI-encoded **preimage**, in this order: `launchId, bidPrice, quantity, salt, recipient, bidder, chainId, gate`. Pass it to your existing Ethereum **Keccak-256** implementation (not SHA3-256) and publish only the resulting hash. Use a fresh, cryptographically random `bytes32` salt and keep the preimage private until reveal. Validation checks salt length, not entropy, and cannot verify on-chain phase or commitment state.
- `VEILFLAP_GATE`, `DEMO_TOKEN`, `MOCK_FLAP_PORTAL` and `FLAP_*` identify the deployment and canonical references documented in the repository.

## Settlement and accounting

- `calculateClearing(config, commitments)` takes the full set of accepted commitments, with an optional `reveal: { bidPrice, quantity }` for each accepted reveal. Omit `reveal` for unrevealed bids. It returns `price`, `sold`, `raised`, quote totals and per-bidder `positions` ranked by price then numeric address, with unrevealed bidders last. It assumes reveal validity beyond the math fields (e.g. recipient and commitment match) has already been checked by the gate.
- `calculateRefund(deposit, filled, price)` returns `deposit - filled * price`; use zero fill for an unrevealed or losing bid.
- `checkConservation(quote)` checks totals and each uniform-price payment/refund. It is not a verification of ranking, deposit history, or on-chain balances.

Prices are wei per lot, deposits and refunds are wei, and quantities are lots, not ERC-20 units. No fees, gas, or token transfers are modeled.
