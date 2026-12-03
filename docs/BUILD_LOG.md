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
