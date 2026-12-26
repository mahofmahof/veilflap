# VeilFlap

**Sealed-bid, uniform-price launch gate for Flap** · BNB Smart Chain Testnet (**97**) · BNB Chain Privacy Hackathon, Flap Track ($5,000).

- **Live Web App:** [https://mahofmahof.github.io/veilflap/](https://mahofmahof.github.io/veilflap/) *(supports both **Live BSC Testnet 97** with MetaMask and **Instant Preview Mode** without a wallet)*
- **Live Deployed Contracts on BNB Smart Chain Testnet (Chain ID `97`):**
  - `VeilFlapGate`: [`0xcFBEDa544766429A5062C1cb6C54C06a512f86b3`](https://testnet.bscscan.com/address/0xcFBEDa544766429A5062C1cb6C54C06a512f86b3) (Deploy TX: [`0x4ab9a52a...fea83de08`](https://testnet.bscscan.com/tx/0x4ab9a52a0df713139b718b19a8be4de81527f8a60d8e2177c2a5337fea83de08))
  - `DemoToken`: [`0xcf1a722d42C2245B7E089240e085a40D6F20aaf1`](https://testnet.bscscan.com/address/0xcf1a722d42C2245B7E089240e085a40D6F20aaf1) (Deploy TX: [`0xf2e632b6...d964150ff`](https://testnet.bscscan.com/tx/0xf2e632b69d0410f4853a983827be8caf183ec079874d995fb5ae358d964150ff))
  - `MockFlapPortal`: [`0xAf8A5530a1F1D94538af127BCaD331138Dd3A21B`](https://testnet.bscscan.com/address/0xAf8A5530a1F1D94538af127BCaD331138Dd3A21B) (Deploy TX: [`0x9e584430...d42761148`](https://testnet.bscscan.com/tx/0x9e584430f8de8ff9c1bedf2b046db39f42d3e972f27595cb2594e4fd42761148))
  - Live `createLaunch()` (`Launch #1`, 7-day commit window): [`0x0cafb44b...cf50a876`](https://testnet.bscscan.com/tx/0x0cafb44bf0d1066648d7821576d0aba746aae4ccaca54e53e552cd23cf50a876)
  - Live `commit()` (`Launch #1`, `0.01 tBNB` uniform deposit, block `149610814`, `status: 1`): [`0x088a91a7...23c95b6c5`](https://testnet.bscscan.com/tx/0x088a91a727ae63301fdf71a9c7a15db8f8ad9f8f4ebb57aad0f8e1d23c95b6c5)

VeilFlap hides bid terms during commit, settles at a deterministic uniform price, and separates bidder refunds from quote graduation. The auction math and successful claim transition are machine-checked in Lean 4 (`8/8` audited theorems, `0 sorry`, `0` custom axioms); Foundry tests (`10/10` pass, including 512 fuzz runs) verify the Solidity implementation. Use **Preview** immediately or switch to **Live testnet** with the pre-filled BSC Testnet `97` gate address above.

## Judge Guide (60 seconds)

1. **0–15s · Run the demo.** Click **Run 15s Judge Demo** at the top of the app. See why a visible bid can be sniped, then watch a domain-separated hash seal the bid behind the same `0.01 tBNB` deposit as everyone else. Bid terms become public on reveal; sender and timing were never hidden.
2. **15–35s · Check the math.** In **Preview**, compare **Observer** with **Your bid**, then reveal and settle. Your 3 lots clear at `0.002 tBNB` each: `0.01 − 3 × 0.002 = 0.004 tBNB` returned. The walkthrough does not change your auction workspace or send transactions.
3. **35–60s · Verify what shipped.** See the chain-97 deployment and Launch #1 transactions above or read the gate in **Live testnet**. Compare the [Lean model](lean/VeilFlap/Spec.lean) and [SDK](sdk/) against the [gate](contracts/VeilFlapGate.sol). Bidder claims don't wait for graduation. The deployed mock demonstrates quote release only; it does not call Flap's canonical ABI or create a pool.

## Try it

```sh
python3 -m http.server 8765 --bind 127.0.0.1
```

Open `http://127.0.0.1:8765/app/`. In **Preview**, create a commit, compare **Observer** with **Your bid**, close the commit window, reveal, settle, then claim and simulate graduation in either order. The default preview fills 3 of your lots at `0.002 tBNB` and refunds `0.004 tBNB` from your `0.01 tBNB` deposit. No wallet, chain access, build step, or runtime CDN is needed. `app/vendor/` contains ethers 6.15.0 and its license.

For GitHub Pages, select **GitHub Actions** as the Pages source and run **Publish VeilFlap demo**. The workflow publishes just `app/`.

## `@veilflap/sdk`

Zero runtime dependencies. Build from the checkout with Node 22: `cd sdk && npm ci && npm test`. The package is available locally via `npm pack` in `sdk/`; no registry publication is assumed.

```ts
import { calculateClearing, checkConservation } from '@veilflap/sdk';

const quote = calculateClearing({
  minPrice: 1_000_000_000_000_000n,
  uniformDeposit: 10_000_000_000_000_000n,
  totalSupply: 5n,
  maxAllocationPerWallet: 3n,
}, [
  { bidder: '0x0000000000000000000000000000000000000100', reveal: { bidPrice: 3_000_000_000_000_000n, quantity: 3n } },
  { bidder: '0x0000000000000000000000000000000000000200', reveal: { bidPrice: 2_000_000_000_000_000n, quantity: 3n } },
]);
console.log(quote.positions[0].refund); // 4000000000000000n wei
console.log(checkConservation(quote)); // true
```

See the [SDK guide](sdk/README.md) for commitment payload validation, preimage encoding, and unrevealed deposits.

## Architecture

```mermaid
flowchart LR
    U[Bidder or browser preview] -->|Hash + uniform tBNB| C[1. Commit]
    C -->|Commit deadline| R[2. Reveal]
    R -->|Reveal deadline| S[3. Permissionless settlement]
    S -->|Sold lots + single price| Q[Quote escrow]
    Q -->|Graduate later| A[Configured adapter or escrow receiver]
    S --> D[4. Claim or reclaim]
    D -->|ERC-20 lots| T[Delivery address]
    D -->|Exact refund| B[Bidder]
    F[Lean 4 model] -. Checks .-> S
    F -. Checks .-> D
```

1. **Commit.** The owner creates a launch by funding its entire token inventory. Each bidder deposits exactly `uniformDeposit` and gets one commitment per launch. The commitment extends the five-field payload with domain separation: `keccak256(abi.encode(launchId, bidPrice, quantity, salt, stealthRecipient, bidder, chainId, gate))`. Without bidder binding, someone could copy a commit and reuse its revealed preimage. Generate a fresh random 32-byte salt per bid. The app stores preimages **unencrypted** in that browser profile for reveal; don't clear site data or switch origins mid-auction.
2. **Reveal.** At `commitDeadline` commits close. Reveal is accepted before `revealDeadline`; the contract checks the commitment, reserve, positive quantity, per-wallet cap, deposit coverage, and delivery address. Prices are wei per lot; `unitsPerLot` defines the raw ERC-20 units in one lot.
3. **Settle.** After the reveal deadline, any caller can `quoteClearing(id)` and `settle(id, price)`. Rank by descending bid price, then ascending numeric bidder address. Fill until supply runs out; the last filled bid sets the uniform price. If supply remains, use the reserve. A marginal tie can produce a partial fill or no fill. The caller cannot choose the price. Auctions admit at most 64 commitments to bound settlement work. Settlement never calls the adapter, so a broken graduation cannot block bidder claims.
4. **Claim.** Anyone can trigger a revealed bidder's claim; tokens go only to the revealed address and the exact excess goes to the bidder. An unrevealed bidder can reclaim the entire deposit after settlement. A contract bidder that rejects BNB can direct refunds elsewhere via `claimTo` or `reclaimUnrevealedTo`. The escrow receiver can withdraw unsold lots separately. Quote can be released once, independently of claims; if an adapter fails, the configured receiver can bypass it after seven days from reveal close. Exact token delivery assumes standard, non-rebasing, no-fee ERC-20 behavior.

## Flap integration and addresses

| Canonical Flap contract | Address |
|---|---|
| Pool Launch Portal (Mainnet and Testnet) | [`0x000042108465206185A077Edc3F3fd2b49060000`](https://testnet.bscscan.com/address/0x000042108465206185A077Edc3F3fd2b49060000) |
| VaultPortal (Testnet) | [`0x027e3704fC5C16522e9393d04C60A3ac5c0d775f`](https://testnet.bscscan.com/address/0x027e3704fC5C16522e9393d04C60A3ac5c0d775f) |
| FlapTokenLocker | [`0x0000A8B6741441BB4Ba0DFE313a2bc7b2Cf10000`](https://testnet.bscscan.com/address/0x0000A8B6741441BB4Ba0DFE313a2bc7b2Cf10000) |
| FlapTokenRegistry | [`0x0000e9f9F5e469f0EEC27F192B4DdDE04D4c0000`](https://testnet.bscscan.com/address/0x0000e9f9F5e469f0EEC27F192B4DdDE04D4c0000) |

All four references returned nonempty runtime code on chain 97. [`IFlapPortal`](contracts/IFlapPortal.sol) models **VeilFlap's adapter hook**, `launchPool(token, soldLots, quoteRaised, liquidityReceiver)`. The [canonical Flap Portal](https://docs.flap.sh/) uses a different Pool Launch ABI. `MockFlapPortal` checks and forwards the exact quote and emits a graduation event; it **does not create a pool**, move auction token inventory, or call the canonical Portal. Do not configure the canonical address as the adapter; the gate rejects it. Use the mock for verification or set `adapter = address(0)` for quote escrow. Real graduation requires a separate adapter designed and tested against Flap's canonical ABI and token lifecycle.

## Deploy to BSC Testnet

Use Foundry and a dedicated funded **testnet-only** wallet. The [BNB Chain network configuration](https://docs.bnbchain.org/bnb-smart-chain/developers/network-config/) lists Testnet RPCs and explorer details.

```sh
export RPC_URL='https://data-seed-prebsc-1-s1.bnbchain.org:8545'
cast chain-id --rpc-url "$RPC_URL"       # must be 97
cast wallet import veilflap-testnet --interactive
export DEPLOYER="$(cast wallet address --account veilflap-testnet)"
export COMMIT_WINDOW=900 REVEAL_WINDOW=900   # seconds; use longer for a public demo
forge script script/DeployDemo.s.sol:DeployDemo --rpc-url "$RPC_URL" \
  --account veilflap-testnet --sender "$DEPLOYER" --broadcast
```

The script prints the Gate, DemoToken, mock adapter, and launch ID. In **Live testnet**, enter the **Gate** and ID, connect MetaMask, and use a delivery address you control. To update the phase after a deadline, select **Read launch**. Transaction links point to BscScan Testnet. To demonstrate a marginal clearing price on chain, use two wallets (3 lots at `0.003 tBNB` and 3 at `0.002 tBNB`) and reveal both. With one bid for 3 of 5 lots, the reserve clears instead. The deploy script and browser flow were broadcast-tested on **local Anvil configured as chain 97**, not on public BSC Testnet.

## Verification

| Lean theorem | Property | Status |
|---|---|---|
| `clearing_price_uniform` | Each positive fill pays exactly the shared clearing price per lot | Checked |
| `refund_conservation` | An affordable bidder's payment plus refund equals their deposit | Checked |
| `pool_solvency` | Sum of payments plus sum of refunds equals sum of deposits | Checked |
| `cap_invariant` | Every fill is at most the wallet cap; aggregate fills are at most supply | Checked |
| `no_double_claim` | Success sets `claimed`; a second claim returns `none` and leaves balances unchanged | Checked |
| `settlement_solvency` | Valid, ranked reveals and unrevealed deposits conserve all quote | Checked |
| `clearing_at_least_reserve` | The clearing price is never below reserve for valid reveals | Checked |
| `claim_balance_conservation` | A successful claim preserves total quote and total lots | Checked |

[`Spec.lean`](lean/VeilFlap/Spec.lean) mirrors the allocation recurrence, marginal-or-reserve price, accounting and atomic claim projection. [`Proofs.lean`](lean/VeilFlap/Proofs.lean) also proves that allocations from valid, price-ranked reveals can afford the actual clearing price, and derives `settlement_solvency` including unrevealed deposits (zero fill). The model assumes the input is ranked; it does not verify the Solidity sorting code, bytecode, chain or external contracts. Lean uses natural numbers; Solidity bounds deposit aggregation (`64 × uniformDeposit`) and inventory multiplication and validates bids with division before multiplication. Successful external calls are modeled atomically; Solidity tests exercise failures and retries.

```sh
forge test -vv
(cd lean && lake build && lake env lean Audit.lean)
```

Verified with Foundry 1.5.1, Solidity 0.8.24, and Lean 4.30.0:

```text
[PASS] testFuzzPoolConservation(...) (runs: 512, ...)
Suite result: ok. 10 passed; 0 failed; 0 skipped
Build completed successfully (5 jobs).
```

Lean: **zero `sorry`, zero custom axioms, zero build warnings**. The axiom audit reports only Lean's standard `propext` and `Quot.sound` foundations; no `sorryAx` or project-defined axioms. Foundry tests also cover copied commits, marginal ties and reveal order, full refunds and wallet caps, lifecycle boundaries, failed graduation, isolated launch balances, and bounded 64-bid settlement.

<details>
<summary>Reproduce the Chromium smoke test</summary>

In separate terminals, run `python3 -m http.server 8765 --bind 127.0.0.1` from the repo and `anvil --host 127.0.0.1 --port 8766 --chain-id 97`. Then deploy against the fresh local Anvil instance. **Use `--unlocked` only with local test accounts.**

```sh
export RPC_URL=http://127.0.0.1:8766
export DEPLOYER=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
COMMIT_WINDOW=1200 REVEAL_WINDOW=1200 forge script script/DeployDemo.s.sol:DeployDemo \
  --rpc-url "$RPC_URL" --sender "$DEPLOYER" --unlocked --broadcast
npm install --no-save --no-package-lock playwright
npx playwright install chromium
GATE=0xYOUR_LOCAL_GATE_ADDRESS node script/browser-smoke.cjs
```

The test uses an injected EIP-1193 shim backed by Anvil, not the MetaMask extension. It checks timed and manual judge-demo navigation, Preview, mobile layout, and that the page makes no external requests. It then sends real local-chain transactions for commit, reveal, settlement, mock graduation and claim. Start fresh for each run.

</details>

## Privacy and threat model

| Surface | What is protected | What stays public or possible |
|---|---|---|
| Commit mempool | An unpredictable salt hides price, quantity and recipient; equal deposits remove the amount as a bid-size signal. | Bidder, target, gas, timing, count and deposit are public. Funding links and wallet clustering remain possible. |
| Copied commits / reveal ordering | A copied hash cannot be revealed by another wallet. Ordering transactions cannot change priority for the same reveal set. | Censorship or delay near deadlines can change which bids enter that set. Bidders can intentionally withhold reveals. |
| “Stealth” delivery | A fresh recipient is not disclosed by the commitment and need not be the bidder. | Reveal calldata, events, claims and token transfers publicly associate bidder and recipient; this is **not** an unlinkable stealth-address protocol. |
| Uniform price and cap | All winners pay one price; allocations are capped per address. | No person-level cap or Sybil resistance. Address grinding can favor ties; funded wallets can fill the 64 commitment slots. Uniform pricing does not stop collusion or strategic bidding. |
| Refunds and graduation | Settlement does not depend on the adapter; quote release cannot debit bidder refund reserves. | Claims require a mined transaction; lost keys, bad token behavior, untrusted adapters, or censorship are not solved. A receiver fallback does not recover proceeds already sent to a malicious adapter. |
