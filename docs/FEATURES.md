# Feature Ledger (done = code + passing test + UI path + ✅)

| ID | Feature | Contract / function | Test | UI screen | Slice | Status |
|---|---|---|---|---|---|---|
| P1-01 | Merchant onboarding + registry contract | MerchantRegistry.onboard/updateMetadata/pause/unpause/getMerchant | MerchantRegistry.t.sol (26 tests) | Merchant onboarding | S1 | ✅ |
| P1-02 | Simple USDC payment + "request a payment" checkout | PaymentEscrow.charge (ERC-3009) | PaymentEscrow.t.sol (20 tests) | Checkout | S2 | ✅ |
| P1-03 | Authorize, capture (full/partial), void, expiry/reclaim | PaymentEscrow.authorize/capture/voidPayment/expire | PaymentEscrow.t.sol (15 tests) | Merchant payments | S3 | ✅ |
| P1-04 | Refunds within window | PaymentEscrow.refund/release (held merchant funds, 7-day window) | PaymentEscrow.t.sol (9 tests) | Refund button | S4 | ✅ |
| P1-05 | Marketplace split payments (exact bps) | PaymentEscrow.split (exact bps, no dust, on-chain records) | PaymentEscrow.t.sol (9 tests) | Order detail | S5 | ✅ |
| P1-06 | Batch payouts to sellers | PaymentEscrow.payout (bounded loop, onlyOwner, reconciliation event) | PaymentEscrow.t.sol (9 tests) | Payouts | S6 | ✅ |
| P1-07 | Recurring charges (spend permission) | PaymentEscrow.createSpendPermission/chargeOnSpendPermission/revokeSpendPermission (EIP-712, period tracking) | PaymentEscrow.t.sol (16 tests) | Subscriptions | S7 | ✅ |
| P1-08 | Event watcher: confirmations, backfill, idempotent | indexer/src/fetch.ts, process.ts (viem getLogs, 12 confirmations, reorg handling, idempotent upserts) | Manual integration test | Admin: watcher status | S9 | ✅ |
| P1-09 | Reconciliation report | indexer/src/reconcile.ts (per-merchant daily aggregation, JSON+CSV output, discrepancy flagging) | Manual integration test | Reports | S9 | ✅ |
| P1-10 | x402 API: fixed price then usage-based | PaymentEscrow.settleX402Exact/settleX402Upto/releaseX402 (EIP-3009, exact + upto schemes) | PaymentEscrow.t.sol (23 x402 tests) | API demo page | S10-11 | ✅ |
| P1-11 | Buyer agent script within spend limits | agent/src/index.ts (call, status, reset) | agent compiles + CLI works | CLI log / UI | S14 | ✅ |
| P1-12 | Soulbound purchase receipt (unit + fuzz) | PurchaseReceipt.mintReceipt/burnReceipt/tokenURI/getReceipt/getPayerReceipts (ERC-721 soulbound, Base64 URI) | PurchaseReceipt.t.sol (12 tests: mint, soulbound enforcement, tokenURI, getters, fuzz) + PaymentEscrow.t.sol (4 integration tests) | My receipts | S8 | ✅ |
| P1-13 | Builder Codes attribution | agent/src/attribution.ts (ERC-8021 suffix), x402 header | agent compiles + CLI works | n/a (tx proof) | S15 | ✅ |
| P1-14 | Admin + merchant dashboards (Next.js) | | | Dashboards | S16 | ⬜ |
