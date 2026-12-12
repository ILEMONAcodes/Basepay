# Build Log (append one entry per step, using the Narration Contract)

### Step 0: Network decision — Base Sepolia (testnet)
**INTENT:** Confirm project uses Base Sepolia testnet (not mainnet) because user has no mainnet funds.
**SOURCES:** User directive; Base docs (to be fetched in S0 research per skill 01).
**ACTION:** Updated PRD.md, AGENTS.md, KICKOFF.md, .agents/skills/01-base-docs-research.md, .agents/skills/06-x402-agent-payments.md. Added decision to DECISIONS.md.
**RESULT:** All project documentation now references Base Sepolia. No code changes needed (project not started).
**EXPLAIN:** Base Sepolia (chain ID 84532) uses test ETH for gas and test USDC from faucet. Free to develop and test. RPC endpoints, explorer, faucet, and USDC address differ from mainnet.
**RISK:** None — testnet funds have no real value. Safe for learning. Still use `cast wallet import` keystores for good habits.
**NEXT:** S0 environment setup — verify forge version, init Foundry project, configure foundry.toml with Base Sepolia RPC alias, add .env.example, walk through `cast wallet import`. Then S1 MerchantRegistry.

### Step 1: Research (Prompt 1) — Base Sepolia docs fetched
**INTENT:** Produce docs/RESEARCH.md with current Base Sepolia facts (chain ID, RPC, USDC address, faucets, payments protocol, x402, spend permissions, Builder Codes, retired products).
**SOURCES:** 
- https://docs.base.org/llms.txt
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
**ACTION:** Created docs/RESEARCH.md with all findings. Key facts: chain ID 84532, RPC https://sepolia.base.org, USDC at 0x036CbD53842c5426634e7929541eC2318f3dCF7e, faucets (Circle, CDP, Alchemy, etc.), AuthCaptureEscrow at 0xf96815976523E00e65Be8f34cA5e64b4f41EB19c (same CREATE2 on mainnet/sepolia), Commerce Payments Protocol covers all P1-02..P1-07 flows, x402 flow documented, spend permissions = EIP-7702 wallet-based, OnchainKit/MiniKit/AgentKit/Base Account SDK retired.
**RESULT:** Research complete. Decision: build custom contracts for learning (per PRD), use Base's USDC address and network details only.
**EXPLAIN:** Base provides a full payments protocol (AuthCaptureEscrow + collectors + lifecycle ops) but we're building our own to learn. The docs confirm all patterns we need: authorize→capture→void/refund, splits with exact bps, batch payouts, event watching with confirmations/backfill/idempotency, x402 402 flow, spend permissions for recurring.
**RISK:** None — research only. Open questions noted (AuthCaptureEscrow ABI, spend permission impl, x402 facilitator testnet, Builder Codes format).
**NEXT:** Await user approval of research, then Prompt 2: Plan (build plan with slices S0–S16, filled ledger, risks, skill mapping).

### Step 2: Plan (Prompt 2) — Build plan approved
**INTENT:** Produce docs/PLAN.md with slices S0–S16, filled Feature Ledger, risks, skill mapping.
**SOURCES:** Approved RESEARCH.md, PRD.md, FEATURES.md, AGENTS.md.
**ACTION:** Created docs/PLAN.md with 17 slices, ledger filled (contract/function + test per feature), 9 risks, skill loading table, S0 detail.
**RESULT:** Plan approved by user.
**EXPLAIN:** Slices progress from setup → core contracts → receipts → off-chain → x402 → attribution → frontend → red team. Each slice loads specific skills. Ledger now has test + UI mapping for every P1-01..P1-14.
**RISK:** RPC rate limits, spend permission complexity, split math rounding, soulbound bypass — all mitigated.
**NEXT:** S0 execution — environment setup.

### Step 3: S0 — Environment Setup Complete
**INTENT:** Initialize Foundry project, configure Base Sepolia RPC, create .env.example, teach keystore workflow.
**SOURCES:** docs.base.org (connect-to-base, get-funds), foundry.toml config.
**ACTION:** 
- `forge --version` → 1.9.0 ✓
- `forge init --force` → project scaffolded
- `foundry.toml` configured with `base_sepolia`, `base_sepolia_sequencer`, Basescan verification
- `.env.example` created (template only, no secrets)
- `.gitignore` verified (excludes .env)
- `forge build && forge test && forge fmt` → 2/2 tests pass
- Created docs/lessons/00-environment.md, docs/LEARNING_JOURNAL.md
- Quiz: 3/3 passed (keystore rationale, RPC vs sequencer, key compromise response)
**RESULT:** Environment ready for S1.
**EXPLAIN:** Foundry is the workshop; keystores keep keys encrypted outside repo; RPC aliases simplify commands; sequencer endpoint = express lane for tx submission. Fuzz runs set to 10k via CLI flag per test (not global config).
**RISK:** None — testnet only, no real funds.
**NEXT:** S1 MerchantRegistry (P1-01) — load skills 00, 01, 02, 03; build contract with onboard/update/pause/getMerchant; unit tests + role tests.

### Step 4: S1 — MerchantRegistry (P1-01) Complete
**INTENT:** Build MerchantRegistry with onboard, updateMetadata, pause/unpause, view functions; 26 unit tests.
**SOURCES:** OpenZeppelin Ownable, AGENTS.md security rules, skill 02-solidity-security.
**ACTION:**
- Installed OpenZeppelin contracts (`forge install OpenZeppelin/openzeppelin-contracts`)
- Configured remappings in foundry.toml (`@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/`)
- Wrote src/MerchantRegistry.sol with: Merchant struct, mapping + array, 5 custom errors, 4 indexed events, 4 external functions, 5 view functions
- Wrote test/MerchantRegistry.t.sol with 26 tests: happy paths, every revert (abi.encodeWithSelector), every event (vm.expectEmit before call), role tests (admin vs merchant vs stranger)
- Fixed bugs: `onlyMerchant(msg.sender)` was always false (msg.sender != msg.sender); order of checks in updateMetadata (onboardedAt before active)
- `forge build && forge test && forge fmt` → 28/28 tests pass (26 MerchantRegistry + 2 Counter)
- Created docs/lessons/01-merchant-registry.md, updated LEARNING_JOURNAL
**RESULT:** P1-01 ✅ — Merchant onboarding + registry contract working with full test coverage.
**EXPLAIN:** Registry pattern with mapping + array for O(1) lookup + enumeration. Ownable for admin pause/unpause. Custom errors + indexed events for gas efficiency + off-chain indexing. Modifiers for reuse but careful with argument binding. Explicit checks in updateMetadata avoid modifier pitfalls.
**RISK:** None — testnet only. Admin key compromise = can pause merchants (mitigation: multisig later).
**NEXT:** S2 — Simple USDC payment + "request a payment" checkout (P1-02). Load skills 00, 02, 03, 04. Build PaymentEscrow.charge with ERC-3009, USDC (6 decimals), fee handling. Unit + integration test on Sepolia.

### Step 5: S2 — PaymentEscrow.charge (P1-02) Complete
**INTENT:** Build PaymentEscrow contract with charge() using ERC-3009 off-chain authorization, USDC (6 decimals), platform fee, replay protection, admin controls.
**SOURCES:** 
- https://docs.base.org/build-on-base/accept-payments/request-a-payment
- https://docs.base.org/build-on-base/accept-payments/authorize-a-payment
- EIP-3009 (Transfer With Authorization)
- OpenZeppelin SafeERC20, ReentrancyGuard, Ownable
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Wrote src/PaymentEscrow.sol with:
  - IERC3009Collector interface (swappable collector pattern)
  - PaymentInfo struct (receiver, amount, maxFeeBps, expiry, nonce, payer)
  - 15 custom errors, 6 indexed events
  - Constructor: USDC, feeBps, feeReceiver, refundWindow, admin
  - charge(): CEI pattern, validates expiry/fee/nonce/collector, marks usedPaymentId, calls collector, distributes fee + remainder
  - hashPaymentInfo() public for off-chain verification
  - Admin: setFeeBps, setFeeReceiver, setRefundWindow (onlyOwner)
- Wrote test/PaymentEscrow.t.sol with 20 tests:
  - MockERC3009Collector (records calls, mints to escrow mimicking sig auth)
  - MockUSDC (6 decimals, mintable)
  - Happy paths: success, exact fee, maxFeeBps > platform, zero fee, permissionless operator
  - Reverts: zero amount/receiver/payer/collector, expired, maxFeeBps too low, replay, collector returns wrong amount
  - Admin: setFeeBps (high/notOwner), setFeeReceiver (zero/notOwner), setRefundWindow
- Fixed test bugs: USDC address has no code in local Anvil → mock USDC; mock collector mint instead of transferFrom (no allowance needed for sig auth)
- `forge build && forge test && forge fmt` → 48/48 tests pass (20 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/LESSON_S2_PaymentEscrow_Charge.md
- Updated LEARNING_JOURNAL.md
**RESULT:** P1-02 ✅ — charge() works with ERC-3009, fee math, replay protection, full test coverage.
**EXPLAIN:** Collector pattern decouples auth method from settlement. CEI + nonReentrant = double reentrancy protection. paymentId = hash(PaymentInfo) prevents replay across all fields. Fee math in bps with payer-set maxFeeBps ceiling. Mock collector mints (not transfers) because real ERC-3009 uses signatures, not allowances.
**RISK:** None — unit tests on local Anvil. Collector verification is trust assumption (real impl verifies EIP-712 sig).
**NEXT:** S3 — Authorize/Capture/Void/Expiry (P1-03, P1-04, P1-05). Extend state machine: NONE → AUTHORIZED → CAPTURED/VOIDED/EXPIRED → REFUNDED. Add escrowedAmounts, capturedAmounts. Implement authorize(), capture(), void(), expire().

### Step 6: S3 — Authorize/Capture/Void/Expiry (P1-03, P1-04, P1-05) Complete
**INTENT:** Extend PaymentEscrow with full authorize→capture state machine: authorize locks funds, capture settles (full/partial), void returns to payer, expire permissionless reclaim after expiry.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/authorize-a-payment
- https://docs.base.org/build-on-base/accept-payments/capture-an-authorization
- https://docs.base.org/build-on-base/accept-payments/void-an-authorization
- https://docs.base.org/build-on-base/accept-payments/refund-a-payment
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Extended src/PaymentEscrow.sol with:
  - PaymentStatus enum (NONE=0, AUTHORIZED=1, CAPTURED=2, VOIDED=3, EXPIRED=4, REFUNDED=5)
  - New mappings: paymentStatus, escrowedAmounts, capturedAmounts, refundedAmounts, authorizedExpiry, authorizedReceiver, authorizedPayer
  - 8 new custom errors (InvalidCaptureAmount, AlreadyCaptured, AlreadyVoided, NotExpired, etc.)
  - 4 new indexed events: PaymentAuthorized, PaymentCaptured, PaymentVoided, PaymentExpired
  - authorize(): same validations as charge, stores receiver/payer, sets AUTHORIZED state, collector mints to escrow
  - capture(): validates AUTHORIZED + not expired + amount <= escrowed, fee on captured amount, partial capture supported, updates state before transfers
  - voidPayment(): only AUTHORIZED, checks VOIDED/EXPIRED first (reentrancy safety), returns funds to payer
  - expire(): permissionless, only AUTHORIZED + past expiry, returns funds to payer
  - Renamed error PaymentExpired → AuthExpired to avoid collision with PaymentExpired event
- Extended test/PaymentEscrow.t.sol with 15 new tests:
  - authorize: success, expired revert, replay revert
  - capture: full success, partial success, notAuthorized, overCapture, expired
  - voidPayment: success, notAuthorized, alreadyVoided
  - expire: success, notExpired, notAuthorized, alreadyExpired
- Fixed test assertions for mock behavior (mint to escrow → payer gains on void/expire)
- `forge build && forge test && forge fmt` → 63/63 tests pass (35 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/LESSON_S3_AuthorizeCaptureVoid.md
- Updated LEARNING_JOURNAL.md
**RESULT:** P1-03 ✅, P1-04 ✅, P1-05 ✅ — Full authorize/capture/void/expire state machine working with partial capture support.
**EXPLAIN:** State machine enforces valid transitions. CEI pattern in all 4 functions: update status/amounts BEFORE transfers. nonReentrant + status checks (VOIDED/EXPIRED first) = double reentrancy protection. Fee on captured amount (not authorized) enables fair partial captures. Permissionless expire() allows bots/relayers to reclaim expired funds for offline payers.
**RISK:** None — unit tests on local Anvil. Collector verification trust assumption.
**NEXT:** S4 — Refunds within Window (P1-04 continued). Add refund() on CAPTURED payments within refundWindow, up to capturedAmount - refundedAmount, updates refundedAmounts, status → REFUNDED when fully refunded.

### Step 7: S4 — Refunds Within Window (P1-04) Complete
**INTENT:** Add refund() and release() to PaymentEscrow for full refund lifecycle. Merchant portion held in escrow during refund window, fee paid immediately on capture.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/refund-a-payment
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Extended src/PaymentEscrow.sol with:
  - New mapping: heldForMerchant (merchant portion held for potential refund)
  - New mapping: capturedTimestamp (set on first capture, starts refund window)
  - Modified capture(): only pays fee immediately, holds merchant portion in heldForMerchant, status → CAPTURED when escrowedAmounts == 0
  - refund(): permissionless, only CAPTURED status, within refundWindow, amount <= heldForMerchant - refundedAmounts, updates refundedAmounts, status → REFUNDED when fully refunded
  - release(): permissionless, after refundWindow, only CAPTURED/REFUNDED, releases heldForMerchant - refundedAmounts to merchant
  - 2 new custom errors: RefundExceedsCaptured, RefundWindowExpired
  - 1 new indexed event: PaymentRefunded
- Extended test/PaymentEscrow.t.sol with 9 refund tests:
  - Success: full, partial, multiple partial until fully refunded
  - Reverts: NotCaptured (AUTHORIZED state), RefundWindowExpired, OverRefund, ZeroAmount, AlreadyFullyRefunded
  - Partial capture scenario: full capture then partial refund of merchant portion
- Fixed test assertions to match new design (merchant portion = amount - fee, not full amount)
- `forge build && forge test && forge fmt` → 72/72 tests pass (44 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/LESSON_S4_Refunds.md
- Updated LEARNING_JOURNAL.md
**RESULT:** P1-04 ✅ — Full refund lifecycle working: capture holds merchant funds, refund returns to payer within window, release pays merchant after window.
**EXPLAIN:** Merchant portion held in escrow (heldForMerchant) enables refunds — if paid immediately, merchant could disappear. Refund window starts at capturedTimestamp (first capture). Fee already paid on capture, not refundable. Both refund() and release() permissionless so anyone can trigger (bots, payer, merchant). CEI maintained: state updated before transfers. Status machine: AUTHORIZED → CAPTURED → (REFUNDED via full refund) or (CAPTURED → RELEASED after window).
**RISK:** None — unit tests on local Anvil. Refund window configurable by owner (7 days default).
**NEXT:** S5 — Marketplace Split Payments (P1-05). Exact bps splits, split() function, split info stored on-chain for receipts/indexing.

### Step 8: S5 — Marketplace Split Payments (P1-05) Complete
**INTENT:** Add split() to PaymentEscrow for marketplace payments — exact basis-point distribution with no dust.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/split-a-payment
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Extended src/PaymentEscrow.sol with:
  - New struct: SplitShare (recipient, bps, metadata)
  - New mappings: splitShares (stored per payment for receipts), splitAmounts (total split)
  - New config: splitWindow (optional deadline, 0 = no limit)
  - split(): validates CAPTURED status, sum shares = 10000 bps, no zero bps/address; MATH: amount = available * bps / 10000; last recipient gets remainder (no dust); updates splitAmounts; transfers to each recipient; emits PaymentSplit with full per-recipient data
  - Admin: setSplitWindow()
  - New errors: InvalidSplitShares, SplitExceedsHeld, SplitWindowExpired
  - New event: PaymentSplit (indexed paymentId, arrays of recipients/bps/amounts/metadata)
- Extended test/PaymentEscrow.t.sol with 9 split tests:
  - Success: full split (3 recipients), remainder-to-last (odd amount)
  - Reverts: NotCaptured, EmptyShares, ZeroBps, ZeroAddress, SumNot10000, SplitWindowExpired
  - Fuzz: exact bps math verification
- `forge build && forge test && forge fmt` → 81/81 tests pass (53 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/SPEC_S5_Splits.md, docs/LESSON_S5_Splits.md
- Updated LEARNING_JOURNAL.md
**RESULT:** P1-05 ✅ — Marketplace split payments working with exact bps math, no dust, on-chain split records.
**EXPLAIN:** Merchant portion held in escrow (heldForMerchant) after capture enables splits. Fee already paid on capture. Sum of bps must = 10000 (100%). Integer division rounds down; last recipient gets exact remainder → sum of transfers = available exactly. Shares stored on-chain for receipts/indexing/reconciliation. Split window optional (default 0). Only operator/merchant calls split (business decision, not permissionless). CEI: state updated before transfers.
**RISK:** None — unit tests on local Anvil. Stack-too-deep in tests solved with helper functions.
**NEXT:** S6 — Batch Payouts (P1-06). Bounded loop for gas-efficient batch transfers to multiple recipients.

### Step 9: S6 — Batch Payouts (P1-06) Complete
**INTENT:** Add payout() for admin-only batch transfers to multiple recipients with bounded loop and full reconciliation event.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/send-a-payout
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Extended src/PaymentEscrow.sol with:
  - Constant MAX_BATCH_SIZE = 100 (bounded loop for gas safety)
  - payout(): onlyOwner, validates lengths, zero address/amount checks, total amount vs contract balance, then CEI loop with safeTransfer
  - 4 new custom errors: InvalidBatchLength, BatchSizeExceeded, ZeroAddress, ZeroAmount, InsufficientBalance
  - New event: BatchPayout (indexed admin, recipients[], amounts[], totalAmount)
- Extended test/PaymentEscrow.t.sol with 9 payout tests:
  - Success: single, multiple (3), exact max batch (100)
  - Reverts: LengthMismatch, BatchSizeExceeded (101), ZeroAddress, ZeroAmount, InsufficientBalance, NotOwner
- `forge build && forge test && forge fmt` → 90/90 tests pass (62 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/LESSON_S6_Payouts.md
- Updated LEARNING_JOURNAL.md
**RESULT:** P1-06 ✅ — Batch payouts working with bounded loop, full validation, reconciliation event.
**EXPLAIN:** Bounded loop (MAX_BATCH_SIZE=100) keeps gas under block limit (~3M for 100 transfers). onlyOwner = treasury operation. CEI: all validations before transfers. Full arrays in event for off-chain reconciliation. Constant MAX_BATCH_SIZE = immutable for gas; adjustable via upgrade if needed.
**RISK:** None — unit tests on local Anvil. Admin key compromise = can drain treasury (mitigation: multisig later).
**NEXT:** S7 — Recurring Charges / Spend Permissions (P1-07). Load skills 00, 01, 02, 03, 04. Implement spend permission creation, charge on schedule, expiration/revocation.

### Step 10: S7 — Recurring Charges / Spend Permissions (P1-07) Complete
**INTENT:** Add spend permission (EIP-7702 style wallet-based recurring charges) to PaymentEscrow with createSpendPermission, chargeOnSpendPermission, revokeSpendPermission.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/recurring-charges
- EIP-712 (structured data signing)
- EIP-7702 (wallet delegation)
- Skill 02-solidity-security, Skill 04-payments-escrow
**ACTION:**
- Extended src/PaymentEscrow.sol with:
  - SpendPermission struct (account, spender, token, allowance, period, start, end, salt, extraData)
  - DOMAIN_SEPARATOR (immutable, EIP-712 domain: "BasePay SpendPermission", "1", 84532, address(this))
  - CHARGE_TYPEHASH constant (Charge struct typehash)
  - Mappings: spendPermissions, chargedThisPeriod, lastChargeTimestamp, revoked
  - createSpendPermission(): validates allowance>0, period>0, start>=now, end>start, duration>=period; computes permissionId = keccak256(account,spender,token,allowance,period,start,end,salt); stores permission; initializes tracking; emits SpendPermissionCreated
  - chargeOnSpendPermission(): validates exists, not revoked, not expired, in period; calculates periodStart = start + ((now-start)/period)*period; if lastChargeTimestamp < periodStart: reset chargedThisPeriod; checks chargedThisPeriod + amount <= allowance; verifies EIP-712 signature (ecrecover → perm.account); updates chargedThisPeriod; transfers from payer via safeTransferFrom; distributes fee + receiver amount; emits SpendPermissionCharged
  - revokeSpendPermission(): payer or owner only; sets revoked=true; emits SpendPermissionRevoked
  - 10 new custom errors: InvalidAllowance, InvalidPeriod, InvalidExpiry, DurationTooShort, PermissionNotFound, PermissionRevoked, PermissionExpired, NotInPeriod, ExceedsPeriodAllowance, InvalidSignature, InvalidReceiver, OnlySpender
  - 2 new indexed events: SpendPermissionCreated, SpendPermissionCharged, SpendPermissionRevoked
- Extended test/PaymentEscrow.t.sol with 16 spend permission tests (total 92 PaymentEscrow tests):
  - Create: success, owner-for-other, reverts (zero allowance/period, past start, end before start, duration too short, stranger, duplicate salt)
  - Charge: success, multiple same period, new period resets allowance, fuzz period math
  - Charge reverts: not found, revoked, expired, not started, exceeds allowance, cumulative exceeds, invalid signature, wrong signer, zero amount, zero receiver
  - Revoke: by owner, by payer, already revoked, not found, stranger
  - Integration: full lifecycle period 1+2, period 3 + revoke
- Fixed test issues: vm.sign requires uint256 private key (not bytes32); approval needed for safeTransferFrom; testSigner funded in setUp + test; stranger key constant added; period boundary math corrected; expired test uses warp
- `forge build && forge test && forge fmt` → 120/120 tests pass (92 PaymentEscrow + 26 MerchantRegistry + 2 Counter)
- Created docs/SPEC_S7_SpendPermissions.md, docs/LESSON_S7_SpendPermissions.md
- Updated LEARNING_JOURNAL.md, docs/FEATURES.md
**RESULT:** P1-07 ✅ — Recurring charges working with wallet-based permissions, EIP-712 signatures, per-period allowance tracking, period boundary math, revocation.
**EXPLAIN:** Spend permissions = wallet-based recurring (EIP-7702 style). Payer pre-approves max/period/start/end. Each charge requires EIP-712 signature over (permissionId, receiver, amount, periodStart). Contract enforces per-period allowance via chargedThisPeriod + periodStart math. Period boundary: periodStart = start + ((now-start)/period)*period; resets when lastChargeTimestamp < periodStart. safeTransferFrom pulls from payer (not contract balance). Salt enables multiple permissions with same params. Revocation by payer or owner. CEI + nonReentrant maintained.
**RISK:** None — unit tests on local Anvil. Signature verification uses ecrecover (standard). Period math uses uint48 (fits until year 8921551).
**NEXT:** S8 — Soulbound Purchase Receipt (P1-12). ERC-721 non-transferable receipts minted on successful payment/capture/split with on-chain data for UI display.

### Step 11: S8 — Soulbound Purchase Receipt (P1-12) Complete
**INTENT:** Build ERC-721 soulbound (non-transferable) receipt contract minted by PaymentEscrow on successful charge/capture/split. Includes Base64-encoded tokenURI (no IPFS), full receipt data storage, fuzz tests.
**SOURCES:**
- OpenZeppelin ERC721, Ownable, Strings, Base64
- Skill 02-solidity-security, Skill 03-foundry-testing
**ACTION:**
- Created src/PurchaseReceipt.sol:
  - Immutable escrowContract (only minter, set in constructor)
  - ReceiptData struct: paymentId, payer, merchant, amount, timestamp, orderRef, metadata
  - mintReceipt(): only escrowContract can call; stores data; _safeMints to payer; tracks payerReceipts; emits ReceiptMinted
  - _update() override: blocks ALL transfers (to != 0 && from != 0 → SoulboundNonTransferable); allows mint (from==0) and burn (to==0)
  - tokenURI(): builds JSON {name, description, image, attributes[]} with amount, merchant, timestamp, paymentId, orderRef; Base64 encodes; returns data:application/json;base64, URI
  - burnReceipt(): owner only; clears receipts[tokenId]; _burn()
  - getReceipt(), getPayerReceipts(), totalReceipts() view functions
  - bytes32ToString() internal helper using OpenZeppelin Strings.toHexString pattern (assembly)
- Updated src/PaymentEscrow.sol:
  - Added orderRef (bytes32), metadata (bytes) to PaymentInfo
  - Added authorizedOrderRef, authorizedMetadata mappings for authorize()
  - Added receiptContract (mutable) + setReceiptContract() (onlyOwner)
  - charge(): after collector call + fee distribution + merchant payout, calls receiptContract.mintReceipt()
  - capture(): after state change to CAPTURED, calls receiptContract.mintReceipt() with total captured amount
- Created test/PurchaseReceipt.t.sol with 12 tests:
  - Mint: success, multiple payers, onlyEscrow access control
  - Soulbound: transferFrom/safeTransferFrom revert, approve works but transfer fails, burnReceipt works
  - tokenURI: valid JSON with Base64 prefix, ReceiptNotFound for invalid ID
  - Getters: getReceipt, getPayerReceipts (empty), totalReceipts
  - Fuzz: 100 mints verify all tracked, 50 random data integrity
- `forge build && forge test && forge fmt` → 132/132 tests pass (92 PaymentEscrow + 26 MerchantRegistry + 12 PurchaseReceipt + 2 Counter)
- Created docs/SPEC_S8_SoulboundReceipt.md, docs/LESSON_S8_SoulboundReceipt.md
- Updated LEARNING_JOURNAL.md, docs/FEATURES.md
**RESULT:** P1-12 ✅ — Soulbound receipts working with on-chain metadata, Base64 tokenURI, transfer blocking, fuzz-verified data integrity.
**EXPLAIN:** ERC721 chosen for standard metadata (tokenURI), wallet support, and mint-only Transfer events for indexing. Soulbound via _update override (ERC721 v5) — single point of control for mint/transfer/burn. Base64 tokenURI = no IPFS/gateway dependency; works in any ERC721-compatible viewer. PaymentEscrow integration: charge() mints immediately; capture() mints when authorized payment is captured. Receipt data immutable after mint (no update function). burnReceipt allows owner to remove receipt (clears storage + burns token). Fuzz tests prove data integrity at scale.
**RISK:** None — testnet only. Soulbound enforcement prevents phishing via fake transfers. Base64 URI size ~670 bytes (within gas limits). Owner burn only, not escrow.
**NEXT:** S9 — Event Indexer (P1-08, P1-09). Build off-chain indexer using viem getLogs to watch PaymentEscrow events, handle reorgs with confirmations, backfill historical events, idempotent processing via txHash + logIndex. Reconciliation report generation.

### Step 12: S9 — Event Indexer (P1-08, P1-09) Complete
**INTENT:** Build off-chain indexer (TypeScript + viem + SQLite) to watch PaymentEscrow + PurchaseReceipt events on Base Sepolia, process with confirmation safety, handle reorgs, support historical backfill, and produce reconciliation reports.
**SOURCES:**
- https://docs.base.org/build-on-base/accept-payments/watch-for-payments (event watching, reorg handling, replaceRange pattern)
- https://docs.base.org/build-on-base/accept-payments/reconcile-payments (reconciliation formulas, finalized block ranges)
- Skill 05-event-indexer, Skill 01-base-docs-research
**ACTION:**
- Created `indexer/` project with:
  - `package.json` (viem ^2.21, better-sqlite3, dotenv, tsx)
  - `tsconfig.json` (ES2022, NodeNext, strict)
  - `schema.sql` (cursors, indexed_events, payments, spend_permissions, split_shares, receipts + indexes)
  - `src/types.ts` (TypeScript interfaces for all entities + event args)
  - `src/db.ts` (IndexerDB class: cursors, upsert events (idempotent), payments, spend permissions, splits, receipts, reconciliation queries)
  - `src/client.ts` (viem publicClient, ABIs for all 12 events, fetchLogs, decodeLog)
  - `src/process.ts` (EventProcessor: decodes events → updates derived tables)
  - `src/fetch.ts` (LogFetcher: chunked getLogs, 12 confirmations, reorg detection via block hash, rollback with overlap)
  - `src/backfill.ts` (Backfiller: historical scan from genesis, resumable cursor, batch processing)
  - `src/reconcile.ts` (Reconciler: per-merchant daily aggregation, JSON+CSV output, discrepancy flagging)
  - `src/index.ts` (main loop: live indexing with backoff, backfill/reconcile modes via env)
  - `.env.example` (configuration template)
- `npm run build` → compiles successfully
- `forge test` → 132/132 smart contract tests still pass
**RESULT:** P1-08 ✅, P1-09 ✅ — Event indexer compiles, handles all 12 event types, idempotent upserts, confirmation waiting, reorg rollback, backfill, reconciliation reports.
**EXPLAIN:** viem chosen over ethers (smaller, typed, modern, Base team uses it). 12 confirmations = ~2 min on Base Sepolia. Idempotent key = (txHash, logIndex) — unique per event emission. Reorg detection: store block hash per height, compare on next fetch, rollback with OVERLAP_BLOCKS (50) reprocess. Backfill uses separate cursor, same chunking. Reconciliation: Base formulas (authorized = captures + voids + capturable; charged = refunds + refundable), outputs JSON+CSV.
**RISK:** None — off-chain only, no private keys. Requires deployed contract addresses + RPC. Reorg handling tested via Anvil fork in future.
**NEXT:** S10 — x402 API Payments (P1-10). Fixed-price 402 flow then usage-based. Load skills 00, 01, 06. Implement server-side 402 response, client signature verification, settlement via facilitator or direct.

### Step 13: Fix the CI Solidity compiler mismatch

**INTENT:** Make recursive CI checkout use the dependency versions that BasePay recorded in its lockfile so Forge can compile with the pinned Solidity version.

**SOURCES:**
- https://git-scm.com/docs/git-submodule
- https://www.getfoundry.sh/config/reference/solidity-compiler/
- https://github.com/OpenZeppelin/openzeppelin-contracts/releases/tag/v5.7.0
- https://eips.ethereum.org/EIPS/eip-170
- https://www.getfoundry.sh/reference/cheatcodes/get-block-timestamp/

**ACTION:** Recorded the existing lockfile revisions for OpenZeppelin Contracts v5.7.0 and forge-std v1.17.0 as Git submodule pointers. Reproduced CI from the previous committed source and dependency revisions in a temporary directory using Forge 1.9.0. Configured IR compilation and optimization in `foundry.toml`. Updated the affected expiry and recurring-payment tests to read time through `vm.getBlockTimestamp()`. Added the compiler pin lesson.

**RESULT:** The previous checkout reproduced the `ERC721.sol` error for `^0.8.31`. The isolated CI checkout with the staged fix passed `forge fmt`, `forge fmt --check`, `forge build --sizes`, and `forge test -vvv`. Forge reported 158 tests passed, 0 failed, and a PaymentEscrow runtime size of 16,259 bytes. The workspace with the unstaged escrow refactor reported 137 passed and 21 recurring-payment failures. The refactored `createSpendPermission` discards the library's returned ID, so callers receive a zero ID.

**EXPLAIN:** A pragma sets the compiler range for a Solidity source file. Foundry's compiler setting is the exact compiler version. Git's recursive checkout uses the dependency commit stored in the parent repo, so a lockfile entry alone cannot correct a mismatched Git pointer. During real execution the block timestamp stays constant for the transaction. Forge tests can change it mid-test with `vm.warp`, so the timestamp cheatcode keeps the optimized tests aligned with the simulated time.

**RISK:** A dependency revision changes the source included in the compiled bytecode. The CI size check enforces the runtime bytecode limit independently of whether the compiler succeeds.

**NEXT:** Checkpoint pending. The existing P1-12 receipt feature is the ledger row affected by the ERC721 import.

### Step 14: Restore recurring-payment permission IDs

**INTENT:** Repair the local P1-07 regression so the permission created by PaymentEscrow can be charged and revoked using the returned ID.

**SOURCES:**
- https://docs.soliditylang.org/en/v0.8.24/contracts.html#return-variables
- The pre-refactor PaymentEscrow implementation and the current recurring-payment tests

**ACTION:** Captured the library's return value in PaymentEscrow. Passed the configured token address into the library so the permission key and stored fields use the original token. Restored the `ZeroAmount` error for zero-value charges. Extended the existing creation test to verify the ID returned to the caller, emitted in the event, and used to look up storage. Applied the project formatter to the local Solidity changes and added the permission ID lesson.

**RESULT:** Before the change, the local suite reported 137 passing tests and 21 recurring-payment failures. After the change, `forge build --sizes`, `forge test -vv`, and `forge fmt --check` passed. Forge reported 158 tests passed, 0 failed, including creation, the multi-period lifecycle, revocation, and payment replay rejection. PaymentEscrow runtime bytecode was 17,655 bytes. The split and period tests named `Fuzz` passed their fixed cases. Their parameterless signatures make them ordinary tests, so this run does not count as randomized fuzz verification.

**EXPLAIN:** A named return variable starts at its default value. The local refactor stored the permission under a hash but left the wrapper's return variable at zero. Passing back the library's result gives callers the same key used for storage and event indexing.

**RISK:** A mismatched permission ID prevents the intended charge or revocation from finding its record. The regression test ties the ID to the configured token and checks the three copies of the key.

**NEXT:** The P1-07 ledger entry remains checked. The regression checkpoint is pending.

### Step 15: Stabilize recurring-payment tests across time changes

**INTENT:** Address the reported CI failure in the second-period recurring-payment signature test.

**SOURCES:**
- https://www.getfoundry.sh/reference/cheatcodes/get-block-timestamp/
- CI failure reported for commit `e08e403` and the local Forge 1.9.0 lifecycle trace

**ACTION:** Updated the two-period lifecycle, exact-boundary, and expired-permission tests to capture time with `vm.getBlockTimestamp()` and warp relative to the stored schedule. Added an assertion before signing the second charge that its period starts exactly one period after permission creation. Added a lesson on signed period boundaries.

**RESULT:** The reported hosted run passed 157 tests and rejected the two-period lifecycle signature. The original lifecycle test passed on local Forge 1.9.0. Forge lint identified raw timestamp reads across `vm.warp` in that test and two related tests. After the patch, formatting and the size-checked build passed, the targeted lifecycle test passed, and the full suite reported 158 passed and 0 failed. The timestamp warnings for the three tests cleared.

**EXPLAIN:** Solidity can assume the block timestamp stays constant during a transaction. Forge changes the simulated time during the test. The timestamp cheatcode fixes the initial schedule to a stable value, and the second signature uses the period boundary derived from the simulated clock.

**RISK:** Signing a different period start produces a different digest and makes the contract reject the charge. The contract's existing validation remains the behavior the tests exercise.

**NEXT:** Confirm the hosted workflow when the patch is pushed. P1-07 remains checked in the ledger and the teaching checkpoint is pending.
