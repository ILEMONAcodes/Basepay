# Learning Journal

Track: **mastered** / **shaky** / **not yet seen**

| Concept | Status | Slice | Notes |
|---------|--------|-------|-------|
| Foundry toolchain (forge, cast, anvil, chisel) | mastered | S0 | |
| Keystore vs .env security | mastered | S0 | |
| RPC aliases in foundry.toml | mastered | S0 | |
| Sequencer vs regular RPC | mastered | S0 | |
| Base Sepolia network details (chain ID, RPC, USDC) | mastered | S0 | |
| Fuzz testing basics | not yet seen | S0 | Will see in S2+ |
| Forge-std cheatcodes (prank, deal, warp, expectRevert, expectEmit) | mastered | S1 | |
| Solidity events & indexed params | mastered | S1 | |
| Access control (Ownable, roles) | mastered | S1 | |
| Custom errors (selector, abi.encodeWithSelector) | mastered | S1 | |
| Modifier bug: onlyMerchant(msg.sender) always false | mastered | S1 | |
| ERC-20 / USDC (6 decimals) | mastered | S2 | |
| ERC-3009 authorization | mastered | S2 | Off-chain sig → on-chain collect |
| Escrow state machine (authorize→capture→void/refund) | mastered | S3 | NONE→AUTHORIZED→CAPTURED/VOIDED/EXPIRED→REFUNDED |
| Checks-effects-interactions pattern | mastered | S2 | Mark usedPaymentId BEFORE transfers |
| Reentrancy guard (nonReentrant) | mastered | S2 | Double layer with CEI |
| Partial capture / remainder return | mastered | S3 | Capture ≤ escrowed, remainder stays locked |
| Reentrancy: status check first (VOIDED/EXPIRED before AUTHORIZED) | mastered | S3 | Prevents reentry after state change |
| Permissionless expire (anyone can reclaim) | mastered | S3 | For offline payer fund recovery |
| Refund time window | mastered | S4 | capturedTimestamp + refundWindow |
| Merchant portion held in escrow (heldForMerchant) | mastered | S4 | Enables refunds; fee paid immediately on capture |
| Refund state machine (CAPTURED → REFUNDED) | mastered | S4 | Full refund = status REFUNDED; partial = stays CAPTURED |
| Permissionless refund & release | mastered | S4 | Anyone can trigger; bots, payer, merchant |
| Refund limit = heldForMerchant - refundedAmounts | mastered | S4 | Fee not refundable; only merchant portion |
| release() after window | mastered | S4 | Pays remaining heldForMerchant to merchant |
| Exact bps split math (no dust) | mastered | S5 | amount = total * bps / 10000; last gets remainder |
| Shares sum validation (sumBps == 10000) | mastered | S5 | Enforces complete distribution |
| Split shares stored on-chain for receipts | mastered | S5 | mapping(bytes32 => SplitShare[]) |
| split() only operator (not permissionless) | mastered | S5 | Merchant controls their split |
| Split window (optional deadline) | mastered | S5 | splitWindow, default 0 = no limit |
| Stack-too-deep workaround (helper fns) | mastered | S5 | Internal functions to reduce stack usage |
| Batch payouts (bounded loop) | mastered | S6 | MAX_BATCH_SIZE=100; onlyOwner; CEI validation before transfers |
| Spend permissions / EIP-7702 | mastered | S7 | Wallet-based recurring charges; per-period allowance + EIP-712 signatures |
| EIP-712 structured data signing (DOMAIN_SEPARATOR, TYPEHASH, ecrecover) | mastered | S7 | Charge struct: permissionId, receiver, amount, periodStart |
| Period math (start + ((now - start) / period) * period) | mastered | S7 | Integer division finds period boundary; resets chargedThisPeriod |
| chargedThisPeriod / lastChargeTimestamp tracking | mastered | S7 | Enforces per-period allowance; resets on new period |
| Signature replay protection via periodStart in hash | mastered | S7 | Same signature invalid in different period |
| safeTransferFrom (pull from payer) vs safeTransfer (push from contract) | mastered | S7 | Charge pulls from payer's USDC balance |
| DurationTooShort validation (end - start >= period) | mastered | S7 | Ensures at least one full period fits |
| Salt for permissionId uniqueness | mastered | S7 | Allows multiple permissions with same params |
| Soulbound tokens (ERC-721 non-transferable) | mastered | S8 | ERC721 + _update override blocks transfers; mint/burn allowed |
| Base64-encoded tokenURI (no IPFS) | mastered | S8 | JSON → Base64 → data:application/json;base64, |
| ERC721 v5 _update signature (to, tokenId, auth) | mastered | S8 | Single override point for mint/transfer/burn |
| PaymentEscrow integration (mint on charge/capture) | mastered | S8 | receiptContract.mintReceipt() with full receipt data |
| bytes32ToString via assembly (OZ Strings pattern) | mastered | S8 | Loop with _HEX_DIGITS, shift right 4 bits per char |
| Fuzz testing for data integrity (100+ mints) | mastered | S8 | Verify all fields match after mint |
| Event indexing (viem getLogs, topics, ABI decode) | mastered | S9 | viem parseEventLogs + decodeEventLog with ABIs |
| Confirmations & reorg handling | mastered | S9 | 12 confirmations (Base Sepolia), block hash comparison, rollback with overlap |
| Idempotency (txHash + logIndex) | mastered | S9 | Primary key prevents double-processing; ON CONFLICT DO NOTHING |
| Reconciliation (charges = captures + voids + refunds) | mastered | S9 | Base formulas: authorized=captures+voids+capturable; charged=refunds+refundable |
| Backfill & resumable cursors | mastered | S9 | Separate cursor per mode; chunked scanning; persists across restarts |
| viem vs ethers | mastered | S9 | Smaller, typed, modern, Base team uses it; PublicClient + parseEventLogs |
| better-sqlite3 for indexer DB | mastered | S9 | Sync, fast, WAL mode, no async complexity |
| Reconciliation report (JSON + CSV) | mastered | S9 | Per-merchant daily aggregation; discrepancy flagging |
| x402 payment flow (402 → sign → verify → settle) | not yet seen | S12 | |
| Usage-based settlement (upto) | not yet seen | S13 | |
| Buyer agent spend policy | not yet seen | S14 | |
| Builder Codes attribution | not yet seen | S15 | |
| Next.js + wagmi + viem frontend | not yet seen | S16 | |
| Red-team review methodology | not yet seen | S17 | |
| Compiler pragmas and Git submodule pins | not yet seen | CI compiler fix | Checkpoint pending |
| Named returns and stable spend permission IDs | not yet seen | P1-07 regression fix | Checkpoint pending |
| Test clock changes and signed period boundaries | not yet seen | P1-07 CI follow-up | Checkpoint pending |
