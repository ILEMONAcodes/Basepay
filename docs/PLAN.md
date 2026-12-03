# Build Plan: BasePay (Project 1) — Base Sepolia

**Based on:** Approved RESEARCH.md | PRD.md | FEATURES.md | AGENTS.md
**Date:** 2026-12-03

---

## Slice Map (S0–S16)

| Slice | Features | Skills Loaded | Est. Lines |
|-------|----------|---------------|------------|
| **S0** | Environment: forge, Foundry init, foundry.toml (Base Sepolia RPC), .env.example, cast wallet import | 00, 01, 03 | ~50 |
| **S1** | P1-01 MerchantRegistry (onboard, update, pause, query) | 00, 01, 02, 03 | ~120 |
| **S2** | P1-02 Simple USDC pay + "request a payment" checkout (charge flow) | 00, 02, 03, 04 | ~150 |
| **S3** | P1-03 Escrow: authorize, capture (full/partial), void, expiry/reclaim | 00, 02, 03, 04 | ~200 |
| **S4** | P1-04 Refunds within window (partial/full, time-bound) | 00, 02, 03, 04 | ~120 |
| **S5** | P1-05 Marketplace splits (exact bps, platform fee, no dust) | 00, 02, 03, 04 | ~180 |
| **S6** | P1-06 Batch payouts (bounded loop, one bad ≠ block rest) | 00, 02, 03, 04 | ~150 |
| **S7** | P1-07 Recurring charges (spend permission, max/period) | 00, 02, 03, 04 | ~200 |
| **S8** | P1-12 Soulbound receipt (ERC-721 non-transferable, unit + fuzz) | 00, 02, 03 | ~150 |
| **S9** | P1-08 Watcher core: viem getLogs, ABI decode, SQLite, idempotent (txHash, logIndex) | 00, 01, 05 | ~200 |
| **S10** | P1-08 Watcher: confirmations (Base finality), reorg detection (block hash), backfill (lastProcessedBlock) | 00, 05 | ~150 |
| **S11** | P1-09 Reconciliation report (CSV + JSON, per merchant/period, totals match on-chain) | 00, 05 | ~180 |
| **S12** | P1-10 x402 server: fixed-price paywall (402 → verify → settle → 200) | 00, 01, 06 | ~180 |
| **S13** | P1-10 x402 server: usage-based (upto, meter → settle aggregate) | 00, 06 | ~150 |
| **S14** | P1-11 Buyer agent: spend policy (per-request max, session max, allowlist), CLI + UI log | 00, 06 | ~150 |
| **S15** | P1-13 Builder Codes attribution (add builderCode to txs) | 00, 09 | ~80 |
| **S16** | P1-14 Admin + Merchant dashboards (Next.js + wagmi + viem) | 00, 07 | ~300 |
| **S17** | Final red-team review (skill 08), ledger review, README | 00, 08 | — |

---

## Feature Ledger (Filled: contract/function + test)

| ID | Feature | Contract / Function | Test | UI Screen | Slice | Status |
|----|---------|---------------------|------|-----------|-------|--------|
| P1-01 | Merchant onboarding + registry | `MerchantRegistry.onboard(address,string)`, `updateMetadata`, `pause`, `getMerchant` | Unit: onboard emits, pause blocks, only admin pauses | Merchant onboarding | S1 | ⬜ |
| P1-02 | Simple USDC payment + request checkout | `PaymentEscrow.charge(paymentInfo, amount, collector, data)`, `prepareErc3009Payment` off-chain | Unit: charge emits PaymentCharged, settles to receiver, fee taken; Integration: Sepolia end-to-end | Checkout | S2 | ⬜ |
| P1-03 | Authorize, capture (full/partial), void, expiry/reclaim | `PaymentEscrow.authorize`, `capture`, `void`, `reclaim`; state machine NONE→AUTH→CAPTURED/VOIDED/EXPIRED | Unit: each transition; invalid reverts; partial capture ≤ authorized; reclaim after expiry; fuzz state machine | Merchant payments | S3 | ⬜ |
| P1-04 | Refunds within window | `PaymentEscrow.refund(paymentId, amount)`, `refundWindow` param | Unit: refund ≤ captured; after window reverts; partial refund; fuzz refund math | Refund button | S4 | ⬜ |
| P1-05 | Marketplace splits (exact bps) | `PaymentEscrow.split(paymentId, receiverShares[])`, platform fee bps | Unit: shares sum = 10000 bps; last gets remainder; no dust; fuzz bps math | Order detail | S5 | ⬜ |
| P1-06 | Batch payouts to sellers | `PaymentEscrow.payout(recipients[], amounts[], reference)` | Unit: bounded loop; one revert ≠ block others; events per recipient; fuzz batch size | Payouts | S6 | ⬜ |
| P1-07 | Recurring charges (spend permission) | `PaymentEscrow.createSpendPermission(account, spender, asset, maxPerPeriod, period)`, `chargeWithSpendPermission` | Unit: enforces max/period; rejects over-limit; spend permission revocation | Subscriptions | S7 | ⬜ |
| P1-08 | Event watcher: confirmations, backfill, idempotent | `WatcherService.processLogs(fromBlock, toBlock)`, `lastProcessedBlock`, `processedLogs` table (txHash, logIndex PK) | Unit: idempotent insert; backfill chunking; reorg detection (block hash mismatch) | Admin: watcher status | S9-10 | ⬜ |
| P1-09 | Reconciliation report | `Reconciler.generate(merchant, periodStart, periodEnd)` → CSV + JSON | Unit: charges = captures + voids + refunds + fees; net payout matches on-chain; fixture test | Reports | S11 | ⬜ |
| P1-10 | x402 API: fixed price then usage-based | `X402Middleware.fixedPrice(price)`, `X402Middleware.usageBased(maxPerRequest, maxPerSession)` | Unit: 402 response shape; valid payment header → 200; replay protection; mock facilitator | API demo page | S12-13 | ⬜ |
| P1-11 | Buyer agent script within spend limits | `BuyerAgent.callPaidApi(url, policy)` — policy: perReqMax, sessionMax, allowlist | Unit: refuses over-limit; logs refusal; allowlist enforced; mock server responses | CLI log / UI | S14 | ⬜ |
| P1-12 | Soulbound purchase receipt | `ReceiptToken.mint(to, paymentId)`, `transferFrom` reverts, `burn` on refund | Unit: mint on capture; transfer reverts; fuzz non-transferable; burn on refund | My receipts | S8 | ⬜ |
| P1-13 | Builder Codes attribution | `PaymentEscrow` functions accept `builderCode`, emit in events | Unit: builderCode indexed in events; off-chain indexer captures | n/a (tx proof) | S15 | ⬜ |
| P1-14 | Admin + merchant dashboards | Next.js pages: /admin, /merchant/:id, /receipts, /api/* | Integration: wagmi reads, viem writes; E2E on Sepolia | Dashboards | S16 | ⬜ |

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|------------|--------|------------|
| **Base Sepolia RPC rate limits** | High | Medium | Use Alchemy/QuickNode free tier for S0; document in .env.example |
| **Test USDC faucet unavailable** | Medium | Medium | Multiple faucets documented (Circle, CDP, Alchemy); pre-fund test wallets |
| **AuthCaptureEscrow ABI mismatch** | Low | Medium | Fetch from GitHub `base/commerce-payments` or verify on sepolia.basescan.org before S2 |
| **Spend permission (EIP-7702) complexity** | Medium | High | Start S7 with simple time-windowed allowance; upgrade to EIP-7702 if wallet support ready |
| **x402 facilitator testnet endpoint** | Medium | Medium | Self-verify first (no facilitator); add facilitator config as option |
| **Reorg handling on Sepolia** | Low | High | Wait 2 confirmations (Base finality ~2 blocks); store block hash; re-scan on mismatch |
| **Split math rounding errors** | Low | Critical | Fuzz test at 100k runs; last recipient gets remainder; bps = 10000 |
| **Soulbound transfer bypass** | Low | Critical | Override `transferFrom`, `safeTransferFrom`, `_update`; fuzz all paths |
| **Frontend wallet connection issues** | Medium | Medium | Use wagmi connectors (Coinbase Wallet, MetaMask); test on Sepolia early (S16) |

---

## Skill Loading Per Slice

| Slice | Skills (load before slice) |
|-------|----------------------------|
| S0 | 00-teaching-mode, 01-base-docs-research, 03-foundry-testing |
| S1 | 00, 01, 02-solidity-security, 03 |
| S2 | 00, 02, 03, 04-payments-escrow |
| S3 | 00, 02, 03, 04 |
| S4 | 00, 02, 03, 04 |
| S5 | 00, 02, 03, 04 |
| S6 | 00, 02, 03, 04 |
| S7 | 00, 02, 03, 04 |
| S8 | 00, 02, 03 |
| S9 | 00, 01, 05-event-indexer |
| S10 | 00, 05 |
| S11 | 00, 05 |
| S12 | 00, 01, 06-x402-agent-payments |
| S13 | 00, 06 |
| S14 | 00, 06 |
| S15 | 00, 09-builder-codes |
| S16 | 00, 07-frontend-wagmi-viem |
| S17 | 00, 08-red-team-review |

---

## S0 Detail (First Slice — Do This Next)

### S0: Environment Setup
**Goal:** Working Foundry project configured for Base Sepolia, testnet wallet ready.

**Steps:**
1. `forge --version` (verify ≥ 1.9.0)
2. `forge init --force` (in /Volumes/the main/basepay)
3. Configure `foundry.toml`:
   - `[rpc_endpoints]` → `base_sepolia = "https://sepolia.base.org"`
   - `[profile.default]` → `fuzz_runs = 10000` (high for invariant tests)
   - `solc_version = "0.8.24"` (or latest stable)
4. Create `.env.example` with:
   ```
   BASE_SEPOLIA_RPC=https://sepolia.base.org
   ETHERSCAN_API_KEY=  # for verification, optional
   PRIVATE_KEY=        # NEVER commit real key; use cast wallet import instead
   ```
5. Walk through `cast wallet import`:
   - `cast wallet import deployer --interactive` (prompts for password, stores keystore in ~/.foundry/keystores)
   - `cast wallet list` to verify
   - `cast wallet address deployer` to get address
   - Fund from faucet (Circle for USDC, CDP/Alchemy for ETH)
6. `forge build && forge test && forge fmt` (baseline pass)

**Teach:** What each tool does (forge, cast, anvil, chisel), why keystores not .env, RPC alias purpose, fuzz runs.

**Quiz:** 3 questions before S1.

---

## Approval

**WAIT FOR USER APPROVAL** of this plan before starting S0.

---

## Next: S0 Execution

Once approved → S0: verify forge, init Foundry, configure foundry.toml, .env.example, cast wallet import walkthrough, quiz.