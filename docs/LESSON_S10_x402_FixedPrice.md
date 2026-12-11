# Lesson S10: x402 Fixed-Price API Payments

## What We Built

Extended `PaymentEscrow.sol` with **x402 "exact" scheme** support for fixed-price API calls:
- `settleX402Exact()` — verifies EIP-3009 signature, pulls USDC from payer, settles with fee
- `releaseX402()` — releases held merchant funds after refund window (permissionless)
- EIP-3009 domain separator & digest computation for off-chain verification
- New `X402Settled` event for indexing

---

## Code Tour

### `settleX402Exact(...)`
```solidity
function settleX402Exact(
    bytes32 paymentId,
    address payer,
    address payTo,
    uint256 amount,
    uint256 deadline,
    bytes calldata authorization,
    bytes calldata builderCode
) external nonReentrant returns (bool)
```

**Purpose**: Settle a fixed-price x402 payment after server verifies `X-Payment` header.

**Visibility**: `external` — called by operator (backend server), not users directly.

**Modifiers**: `nonReentrant` — sends USDC out to feeReceiver and holds for merchant.

**Validations (in order)**:
1. `amount > 0` — no zero payments
2. `payTo != address(0)` & `payer != address(0)` — no zero addresses
3. `deadline > block.timestamp` — authorization not expired
4. `!usedPaymentIds[paymentId]` — **replay protection** (critical!)
5. EIP-3009 signature verification:
   - Decode `authorization` → `TransferWithAuthorization`
   - Check `from == payer`, `to == address(this)`, `value == amount`, `validBefore == deadline`
   - `validAfter <= block.timestamp` — not future-dated
   - `ecrecover(digest) == payer` — signature matches claimed payer

**Fee Math**:
```solidity
feeAmount = amount * feeBps / 10_000  // integer division, rounds down
netAmount = amount - feeAmount
```

**State Updates (CEI pattern)**:
1. `usedPaymentIds[paymentId] = true` — **before** token movement
2. `heldForMerchant[paymentId] = netAmount` — held for refund window
3. `capturedAmounts[paymentId] = netAmount` — tracked as captured
4. `capturedTimestamp[paymentId] = block.timestamp` — starts refund window
5. `paymentStatus[paymentId] = CAPTURED`
6. `authorizedReceiver[paymentId] = payTo` — stored for `releaseX402`

**Transfers**:
- `usdc.transferWithAuthorization(...)` — submits verified EIP-3009 sig on-chain
- `usdc.safeTransfer(feeReceiver, feeAmount)` — platform fee immediately
- Net amount stays in escrow (held for merchant)

**Receipt**: Mints soulbound `PurchaseReceipt` with minimal x402 metadata.

**Event**: `X402Settled(paymentId, payer, payTo, amount, fee, net, builderCode)`

---

### `releaseX402(paymentId)`
```solidity
function releaseX402(bytes32 paymentId) external nonReentrant
```

**Purpose**: Release held merchant funds after refund window expires.

**Visibility**: `external` — **permissionless**, anyone can call (like `release()`).

**Validations**:
- `paymentStatus == CAPTURED`
- `block.timestamp > capturedTimestamp + refundWindow`
- `heldForMerchant > 0`

**Transfers**: `usdc.safeTransfer(payTo, amount)` where `payTo = authorizedReceiver[paymentId]`.

---

### `computeEIP3009Digest(...)`
```solidity
function computeEIP3009Digest(
    address from, address to, uint256 value,
    uint256 validAfter, uint256 validBefore, uint256 nonce
) public view returns (bytes32)
```

**Purpose**: Off-chain verification helper — reconstructs the exact digest the contract uses.

**Why `view`**: Reads immutable `EIP3009_DOMAIN_SEPARATOR`.

---

## Glossary

| Term | Meaning |
|------|---------|
| **x402** | HTTP 402 Payment Required flow for API monetization |
| **"exact" scheme** | Fixed price per call (vs "upto" = usage-based) |
| **EIP-3009** | `transferWithAuthorization` — off-chain signature authorizes on-chain pull |
| **PaymentRequirements** | JSON in 402 response: `{scheme, price, network, payTo, asset, ...}` |
| **X-Payment** | Header client sends: base64(EIP-3009 authorization) |
| **paymentId** | `keccak256(payer, payTo, amount, deadline, nonce)` — prevents replay |
| **Self-facilitation** | We verify + settle in our contract (no external facilitator needed) |
| **Builder Code** | Optional `bytes` attribution metadata (for S13) |

---

## Break It Exercise

**Change**: In `settleX402Exact`, move `usedPaymentIds[paymentId] = true` **after** the `transferWithAuthorization` call.

**Run**: `forge test --match-test testSettleX402Exact_ReplayAttack -vv`

**Watch**: Test fails — attacker can replay the same signature twice, draining payer.

**Why**: Checks-Effects-Interactions violated. State must update **before** external call.

---

## Attack Thinking

| Attack | How Code Stops It |
|--------|-------------------|
| **Replay same paymentId** | `usedPaymentIds` mapping checked first, set before transfer |
| **Expired authorization** | `deadline <= block.timestamp` → `X402Expired` |
| **Future-dated auth** | `validAfter > block.timestamp` → `X402InvalidSignature` |
| **Wrong payer in signature** | `ecrecover(digest) != payer` → `X402InvalidSignature` |
| **Wrong recipient (to)** | `auth.to != address(this)` → `X402InvalidSignature` |
| **Wrong amount in auth** | `auth.value != amount` → `X402InvalidSignature` |
| **Wrong deadline in auth** | `auth.validBefore != deadline` → `X402InvalidSignature` |
| **Fee manipulation** | Fee calculated on-chain from immutable `feeBps`, not from auth |
| **Merchant not onboarded** | Off-chain check via `MerchantRegistry` (indexer reconciles) |

---

## Quiz Questions

### Q1 (Conceptual)
What is the difference between x402 "exact" and "upto" schemes?

<details>
<summary>Answer</summary>
"exact" = fixed price per API call (e.g., $0.01 per request). "upto" = buyer authorizes a maximum, server settles actual usage after handler runs (usage-based).
</details>

### Q2 (Code Reading)
In `settleX402Exact`, why is `usedPaymentIds[paymentId] = true` set **before** `transferWithAuthorization`?

<details>
<summary>Answer</summary>
Checks-Effects-Interactions (CEI) pattern. If transfer fails/reverts, paymentId stays unused (can retry). If set after, a reentrancy or failure could allow double-spend. Also prevents replay attacks atomically.
</details>

### Q3 (Security)
The contract uses `IERC3009Token` instead of `IERC20` for USDC. What capability does this unlock, and why is it safe?

<details>
<summary>Answer</summary>
Unlocks `transferWithAuthorization` — the EIP-3009 method that validates the payer's off-chain signature on-chain and pulls tokens. Safe because: (1) signature verified via `ecrecover` in contract before calling, (2) `IERC3009Token` extends `IERC20` so all ERC20 methods still work, (3) only USDC (and compatible tokens) implement this.
</details>

---

## Checkpoint: Teach-Back

Explain the x402 fixed-price flow in your own words — from HTTP request to on-chain settlement — including where the signature is created, verified, and submitted.