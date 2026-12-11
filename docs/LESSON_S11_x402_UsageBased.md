# Lesson S11: x402 Usage-Based Payments ("upto" Scheme)

## What We Built

Extended `PaymentEscrow.sol` with **x402 "upto" scheme** for usage-based API calls:
- `settleX402Upto()` — buyer authorizes max, server settles actual usage (capped at max)
- Refunds excess (max - actual) back to payer
- Fee calculated on **actual usage**, not max authorized
- New `X402UptoSettled` event for indexing

---

## Code Tour

### `settleX402Upto(...)`
```solidity
function settleX402Upto(
    bytes32 paymentId,
    address payer,
    address payTo,
    uint256 maxAmount,
    uint256 actualAmount,
    uint256 deadline,
    bytes calldata authorization,
    bytes calldata builderCode
) external nonReentrant returns (bool)
```

**Purpose**: Settle a usage-based x402 payment after server runs handler and measures usage.

**Key Difference from "exact"**:
| Aspect | "exact" | "upto" |
|--------|---------|--------|
| Authorization value | `amount` | `maxAmount` (cap) |
| Server settles | Before handler | After handler |
| Fee base | `amount` | `actualAmount` |
| Refund | None | `maxAmount - actualAmount` |

**Validations (in order)**:
1. `maxAmount > 0` & `actualAmount <= maxAmount` — **cap enforced**
2. `deadline > block.timestamp` — not expired
3. `!usedPaymentIds[paymentId]` — replay protection
4. EIP-3009 signature with `value == maxAmount` — matches authorization cap

**Flow**:
1. **Pull maxAmount** from payer via `transferWithAuthorization` (verified signature)
2. **Refund excess** to payer: `usdc.safeTransfer(payer, maxAmount - actualAmount)` (if > 0)
3. **Fee on actual**: `fee = actualAmount * feeBps / 10000`
4. **Hold net** for merchant: `heldForMerchant[paymentId] = actualAmount - fee`
5. **Emit** `X402UptoSettled` with both `maxAmount` and `actualAmount`

---

## Glossary

| Term | Meaning |
|------|---------|
| **"upto" scheme** | Usage-based: buyer authorizes max, pays actual |
| **maxAmount** | Cap authorized by buyer's signature |
| **actualAmount** | Measured usage after handler runs |
| **Refund excess** | `maxAmount - actualAmount` returned to payer |
| **Fee on actual** | Protocol fee % of `actualAmount`, not `maxAmount` |

---

## Break It Exercise

**Change**: In `settleX402Upto`, calculate fee on `maxAmount` instead of `actualAmount`:
```solidity
uint256 feeAmount = (maxAmount * feeBps) / 10_000; // WRONG!
```

**Run**: `forge test --match-test testSettleX402Upto_FeeOnActualNotMax -vv`

**Watch**: Test fails — fee should be 2,000 (1% of 200k) not 10,000 (1% of 1M).

**Why**: Buyer only pays for what they used. Fee on max would overcharge.

---

## Attack Thinking

| Attack | How Code Stops It |
|--------|-------------------|
| **Server reports actual > max** | `require(actualAmount <= maxAmount)` → `X402UptoExceedsMax` |
| **Replay same paymentId** | `usedPaymentIds` checked before transfer |
| **Expired authorization** | `deadline <= block.timestamp` → `X402Expired` |
| **Wrong signature fields** | Each field verified: from, to, value=max, deadline, validAfter |
| **Fee manipulation** | Fee calculated on-chain from `actualAmount`, immutable `feeBps` |
| **Refund not sent** | `safeTransfer` reverts on failure → whole tx reverts |
| **Server skips handler** | Off-chain: server must run handler before calling contract |

---

## Quiz Questions

### Q1 (Conceptual)
In x402 "upto", when does the server call `settleX402Upto` — before or after running the API handler?

<details>
<summary>Answer</summary>
**After** — the server runs the handler, measures actual usage, then settles the actual amount (capped at max).
</details>

### Q2 (Code Reading)
Why does the authorization signature in "upto" use `value = maxAmount` but the fee is calculated on `actualAmount`?

<details>
<summary>Answer</summary>
The signature authorizes pulling **up to maxAmount** from payer. The contract pulls max, then refunds the difference (max - actual). Fee is on actual because buyer only pays for what they used.
</details>

### Q3 (Security)
What happens if `usdc.safeTransfer(payer, refundAmount)` fails in `settleX402Upto`?

<details>
<summary>Answer</summary>
`safeTransfer` reverts on failure (unlike `transfer` which returns bool). The entire transaction reverts — no partial state, no funds stuck. This is safer than checking return value.
</details>

---

## Checkpoint: Teach-Back

Explain the "upto" flow in your own words — from 402 response to settlement — including why the refund happens and why fee is on actual.