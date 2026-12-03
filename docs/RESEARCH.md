# Research: Base Sepolia (Testnet) — Current as of 2026-12-03

**Sources consulted (all from docs.base.org):**
- https://docs.base.org/llms.txt (index)
- https://docs.base.org/get-started/connect-to-base
- https://docs.base.org/get-started/get-funds
- https://docs.base.org/get-started/accept-payments
- https://docs.base.org/build-on-base/accept-payments/request-a-payment
- https://docs.base.org/build-on-base/accept-payments/authorize-a-payment
- https://docs.base.org/build-on-base/accept-payments/capture-an-authorization
- https://docs.base.org/build-on-base/accept-payments/refund-a-payment
- https://docs.base.org/build-on-base/accept-payments/void-an-authorization
- https://docs.base.org/build-on-base/accept-payments/split-a-payment
- https://docs.base.org/build-on-base/accept-payments/send-a-payout
- https://docs.base.org/build-on-base/accept-payments/watch-for-payments
- https://docs.base.org/build-on-base/accept-payments/reconcile-payments
- https://docs.base.org/build-on-base/accept-payments/charge-for-an-api
- https://docs.base.org/build-on-base/accept-payments/settle-usage-based-payments
- https://docs.base.org/build-on-base/accept-payments/call-a-paid-service
- https://docs.base.org/base-chain/network-information/ecosystem-bridges

---

## 1. Base Sepolia Network Details

| Property | Value |
|----------|-------|
| **Chain ID** | `84532` |
| **RPC endpoint** | `https://sepolia.base.org` |
| **Transaction submission** | `https://sepolia-sequencer.base.org` |
| **Currency** | ETH (test ETH) |
| **Block explorer** | https://sepolia.basescan.org |

> **Note:** Public RPC endpoints are free, rate-limited, best-effort. Not suitable for production. For `debug`/`trace`/`txpool` namespaces or higher throughput, use a dedicated RPC provider from the Builder Stack.

---

## 2. Test USDC on Base Sepolia

| Property | Value |
|----------|-------|
| **Token** | USDC (native, issued by Circle) |
| **Contract address** | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` |
| **How to get test USDC** | [Circle faucet](https://faucet.circle.com) — select **Base Sepolia** |
| **Also available from** | Coinbase Developer Platform faucet (portal.cdp.coinbase.com/onchain-tools/faucet) — up to 0.1 ETH + USDC/EURC/cbBTC per 24h |

---

## 3. Test ETH Faucets (Base Sepolia)

- **Coinbase Developer Platform** — https://portal.cdp.coinbase.com/onchain-tools/faucet (0.1 ETH/24h + USDC, programmatic via CDP SDK)
- **thirdweb** — https://thirdweb.com/base-sepolia-testnet
- **Alchemy** — https://www.alchemy.com/faucets/base-sepolia (free account required)
- **QuickNode** — https://faucet.quicknode.com/base/sepolia
- **Chainstack** — https://faucet.chainstack.com/ (API key required)
- **ethfaucet.com** — https://ethfaucet.com/networks/base

---

## 4. Commerce Payments Protocol (Base's Official Payments Stack)

Base provides the **Commerce Payments Protocol** (GitHub: `base/commerce-payments`) with a deployed `AuthCaptureEscrow` contract at **`0xf96815976523E00e65Be8f34cA5e64b4f41EB19c`** (same CREATE2 address on Base Mainnet and Base Sepolia).

### Payment Lifecycle Operations

| Stage | Operation | Doc Link |
|-------|-----------|----------|
| **Charge** | Immediate collection + settlement (`charge`) | [Request a Payment](https://docs.base.org/build-on-base/accept-payments/request-a-payment) |
| **Authorize** | Reserve funds in escrow (`authorize`) | [Authorize a Payment](https://docs.base.org/build-on-base/accept-payments/authorize-a-payment) |
| **Capture** | Settle all/part of escrow (`capture`) | [Capture an Authorization](https://docs.base.org/build-on-base/accept-payments/capture-an-authorization) |
| **Void** | Return remainder now (`void`) | [Void an Authorization](https://docs.base.org/build-on-base/accept-payments/void-an-authorization) |
| **Reclaim** | Payer reclaims after expiry (automatic) | — |
| **Refund** | Return captured value to payer (`refund`) | [Refund a Payment](https://docs.base.org/build-on-base/accept-payments/refund-a-payment) |
| **Split** | Distribute exact bps shares (`split`) | [Split a Payment](https://docs.base.org/build-on-base/accept-payments/split-a-payment) |
| **Payout** | Bounded batch to recipients (`payout`) | [Send a Payout](https://docs.base.org/build-on-base/accept-payments/send-a-payout) |
| **Verify** | Confirm events, claim once | [Verify a Payment](https://docs.base.org/build-on-base/accept-payments/verify-a-payment) |
| **Watch** | Subscribe to events, backfill | [Watch for Payments](https://docs.base.org/build-on-base/accept-payments/watch-for-payments) |
| **Reconcile** | Export charges, captures, fees, voids, refunds | [Reconcile Payments](https://docs.base.org/build-on-base/accept-payments/reconcile-payments) |

### Collectors (how payer approves token transfer)
- **ERC-3009** — USDC and tokens with native transfer authorizations
- **Permit2** — Broader ERC-20 support after payer approves Permit2
- **Pre-approval** — Standard ERC-20 allowance + payment-specific pre-approval
- **Spend permission** — Wallet-based repeated billing workflows

---

## 5. x402 Agentic Payments

| Feature | Doc Link |
|---------|----------|
| Fixed-price API (`exact`) | [Charge for an API](https://docs.base.org/build-on-base/accept-payments/charge-for-an-api) |
| Usage-based settlement (`upto`) | [Settle Usage-Based Payments](https://docs.base.org/build-on-base/accept-payments/settle-usage-based-payments) |
| Batch high-frequency (`voucher`/`channel`) | [Batch High-Frequency Payments](https://docs.base.org/build-on-base/accept-payments/batch-high-frequency-payments) |
| Call paid service (client) | [Call a Paid Service](https://docs.base.org/build-on-base/accept-payments/call-a-paid-service) |

**Flow:** Request → 402 with payment requirements → Client signs → Retry with payment header → Server verifies/settles → 200

---

## 6. Spend Permissions / Recurring Charges

The docs recommend **spend permissions** (EIP-7702 style wallet-based permissions) for recurring/scheduled charges. See [Charge on a Schedule](https://docs.base.org/build-on-base/accept-payments/charge-on-a-schedule).

---

## 7. Builder Codes Attribution

The protocol supports **Builder Codes** (attribution metadata) on transactions. See [Builder Codes](https://docs.base.org/build-on-base/builder-codes) — adds `builderCode` to payment info for on-chain attribution.

---

## 8. Retired / Moved Products (per docs)

| Product | Status | Replacement |
|---------|--------|-------------|
| **OnchainKit** | Retired | Use wagmi + viem directly |
| **MiniKit** | Retired | Use wagmi + viem directly |
| **AgentKit** | Retired | Use x402 + viem directly |
| **Base Account SDK** | Retired | Use standard EIP-7702 / smart account libraries |

**Frontend stack confirmed:** Next.js + wagmi + viem (as per PRD)

---

## 9. Decisions for This Project (Custom vs Base's Contracts)

| Feature | Base Provides? | Our Decision | Reason |
|---------|----------------|--------------|--------|
| `AuthCaptureEscrow` | Yes (deployed at `0xf968...`) | **Custom** | Learning goal — build our own escrow with same state machine |
| Merchant Registry | No | **Custom** | Required by PRD (P1-01) |
| Payment Request/Authorize/Capture/Void/Refund | Yes (via `AuthCaptureEscrow`) | **Custom** | Learning goal — implement state machine ourselves |
| Splits / Batch Payouts | Yes (protocol functions) | **Custom** | Learning goal — exact bps math, no dust |
| Event Watcher / Reconciliation | Yes (docs describe patterns) | **Custom** | Learning goal — TypeScript + viem + SQLite |
| x402 Server / Buyer Agent | Docs describe flow | **Custom** | Learning goal — implement 402 flow + spend policy |
| Soulbound Receipt | No | **Custom** | P1-12 requirement |
| Builder Codes | Protocol supports | **Custom** | P1-13 — add attribution to our txs |

**Default:** Custom (user wants to learn). We'll use Base's USDC address and network details only.

---

## 10. Key Differences from PRD Assumptions

| PRD Assumption | Docs Reality | Action |
|----------------|--------------|--------|
| "Official contracts/APIs or do we write our own?" | Base provides `AuthCaptureEscrow` + protocol | We write custom (learning), but can reference Base's ABIs |
| x402 facilitator vs self-verify | Docs describe both; facilitator = easier | Start with self-verify (learning), note facilitator option |
| Spend permissions mechanism | EIP-7702 wallet-based spend permissions | Research EIP-7702 implementation for S7 |
| USDC address on Sepolia | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` (Circle native) | Use this address in all contracts |
| Faucet for test USDC | Circle faucet + CDP faucet | Document both in setup guide |

---

## 11. Open Questions (NOT FOUND in docs)

1. **Exact `AuthCaptureEscrow` ABI** — Need to fetch from GitHub (`base/commerce-payments`) or verify on sepolia.basescan.org
2. **Spend permission EIP-7702 reference implementation** — Check if Base provides a sample contract
3. **x402 facilitator endpoint for Sepolia** — Is there a testnet facilitator URL?
4. **Builder Codes exact encoding format** — Need the spec for `builderCode` field

---

## 12. Next Step

**WAIT FOR USER APPROVAL** of this research before proceeding to **Prompt 2: Plan** (build plan with slices S0–S16, filled ledger, risks, skill mapping).