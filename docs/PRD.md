# PRD: BasePay (Project 1)

## One-liner
A merchant platform on Base Sepolia where shoppers pay in USDC, funds sit in escrow until delivery,
the platform splits money among sellers, and a separate paid API charges per request via x402.

## Users
- **Shopper:** pays, gets a soulbound receipt, can be refunded within the window.
- **Merchant/Seller:** onboards, requests payments, captures/voids, receives payouts.
- **Platform admin:** sets fee, sees all payments, runs reconciliation.
- **API buyer (agent):** pays per request under spend limits.

## Scope
In: features P1-01..P1-14 (see FEATURES.md). Out: mainnet, fiat on/off-ramps, upgradeable contracts, real money.

## Tech
Foundry (Solidity 0.8.x), OpenZeppelin (ask first), TypeScript + viem for watcher/agent/API, Next.js + wagmi + viem UI,
SQLite for the watcher (ask first). Network: Base Sepolia only.

## Key invariants (must hold, tested by invariant/fuzz)
1. Escrow token balance == sum of all open (authorized, uncaptured) amounts + unclaimed balances.
2. Split outputs always sum exactly to the input amount (no dust lost, ever).
3. A payment can never be captured after void/expiry, nor refunded after the window.
4. A paymentId can be used once.
5. The watcher processes each (txHash, logIndex) at most once.
6. Receipt tokens are non-transferable.

## Roles
Admin (sets fee/params, pause), Merchant (own payments only), Shopper (own funds only). Document who can stop whom in docs/ROLES.md.

## Success
See "Project definition of done" in AGENTS.md.
