# Lesson S4: Refunds Within Window

## What You Built

In S4, you added **refund** and **release** functionality to `PaymentEscrow.sol`:

- **`refund(paymentId, amount)`** — permissionless, returns captured funds to payer within refund window
- **`release(paymentId)`** — permissionless, releases held merchant funds after refund window expires

---

## Key Design Decisions

### 1. Merchant Portion Held in Escrow (Not Paid Immediately)

In `capture()`, the merchant portion is **NOT** transferred to the receiver immediately. Instead:

```solidity
// Fee paid immediately to feeReceiver
if (feeAmount > 0) {
    usdc.safeTransfer(feeReceiver, feeAmount);
}

// Merchant portion held in escrow for refund window
heldForMerchant[paymentId] += receiverAmount;
```

**Why?** This enables refunds. If merchant got paid immediately, they could run off with the money before the payer can request a refund.

### 2. Refunds Use `heldForMerchant`, Not `capturedAmounts`

```solidity
// In refund():
if (amount > heldForMerchant[paymentId] - refundedAmounts[paymentId]) revert RefundExceedsCaptured();
```

**Why?** The platform fee is already gone (paid to feeReceiver). Only the merchant portion can be refunded. `heldForMerchant` tracks exactly that.

### 3. Status Machine Updated

| Status | When |
|--------|------|
| `AUTHORIZED` | After `authorize()` |
| `CAPTURED` | After `capture()` (when escrowedAmounts == 0) |
| `REFUNDED` | After full refund of merchant portion |
| `VOIDED` | After `voidPayment()` |
| `EXPIRED` | After `expire()` |

### 4. Permissionless Refund & Release

```solidity
function refund(...) external nonReentrant { ... }  // anyone can call
function release(...) external nonReentrant { ... }  // anyone can call
```

**Why?** The payer might not have gas/knowledge to trigger refund. Anyone (including the merchant or a bot) can do it. Same for `release` — after window, anyone can release remaining funds to merchant.

### 5. CEI Pattern Maintained

```solidity
// In refund():
refundedAmounts[paymentId] += amount;  // STATE CHANGE FIRST
if (refundedAmounts[paymentId] == heldForMerchant[paymentId]) {
    paymentStatus[paymentId] = PaymentStatus.REFUNDED;
}
usdc.safeTransfer(payer, amount);  // TRANSFER LAST
```

---

## Math: Fee Calculation on Capture

```solidity
// feeBps = 100 (1% = 100 basis points)
// 10_000 = 100% in basis points
uint256 feeAmount = (amount * feeBps) / 10_000;
uint256 receiverAmount = amount - feeAmount;
```

- Integer division rounds down (favors platform)
- Fee calculated on **captured amount**, not authorized amount
- Partial captures pay proportional fee

---

## Refund Window

```solidity
uint256 public refundWindow = 7 days;  // configurable by owner

// In refund():
if (block.timestamp > capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
```

- Starts at `capturedTimestamp` (set on first capture)
- 7 days default, adjustable by owner via `setRefundWindow()`

---

## Events

```solidity
event PaymentRefunded(bytes32 indexed paymentId, address indexed payer, uint256 amount);
event PaymentCaptured(bytes32 indexed paymentId, address indexed receiver, uint256 amount, uint256 feeAmount); // reused for release
```

- `PaymentRefunded`: emitted on every refund (partial or full)
- `PaymentCaptured`: reused for `release()` with `feeAmount = 0`

---

## Security Checks in `refund()`

| Check | Error |
|-------|-------|
| Must be CAPTURED status | `NotCaptured()` |
| Within refund window | `RefundWindowExpired()` |
| Amount > 0 | `ZeroAmount()` |
| Amount ≤ held - already refunded | `RefundExceedsCaptured()` |

---

## Security Checks in `release()`

| Check | Error |
|-------|-------|
| Must be CAPTURED or REFUNDED | `NotCaptured()` |
| Window must have passed | `RefundWindowExpired()` |
| Must have funds to release | `ZeroAmount()` |

---

## Quiz

### Q1: Why is the merchant portion held in escrow instead of paid immediately on capture?
A) To save gas
B) To enable refunds within the window
C) To earn yield
D) To avoid reentrancy

### Q2: What does `heldForMerchant` track?
A) Total authorized amount
B) Total captured amount
C) Merchant portion (captured - fee) held for potential refund
D) Platform fees collected

### Q3: If a payment has 1 USDC captured with 1% fee, how much can be refunded?
A) 1 USDC
B) 0.99 USDC (1,000,000 - 10,000)
C) 0.01 USDC
D) Nothing, fee is not refundable

### Q4: After a full refund, what is the payment status?
A) CAPTURED
B) REFUNDED
C) VOIDED
D) AUTHORIZED

### Q5: Who can call `refund()` and `release()`?
A) Only the payer
B) Only the merchant
C) Only the owner
D) Anyone (permissionless)

### Q6: When does the refund window start?
A) At authorization
B) At first capture (capturedTimestamp)
C) At contract deployment
D) When owner sets it

### Q7: In `refund()`, why is state updated BEFORE the transfer?
A) To save gas
B) Checks-effects-interactions (CEI) pattern prevents reentrancy
C) To emit event first
D) No reason, just convention

---

## Answers

1. **B** — Holding merchant funds enables refunds. If paid immediately, merchant could disappear.
2. **C** — `heldForMerchant = capturedAmount - feeAmount`. Only this portion is refundable.
3. **B** — 1,000,000 - 10,000 = 990,000 (fee already paid to platform, not refundable).
4. **B** — Status becomes `REFUNDED` when `refundedAmounts == heldForMerchant`.
5. **D** — Both are permissionless. Anyone can trigger refund/release.
6. **B** — `capturedTimestamp` is set on first capture, window starts then.
7. **B** — CEI: update state (refundedAmounts, status) BEFORE external call (safeTransfer).

---

## Common Pitfalls

| Pitfall | Fix |
|---------|-----|
| Refunding fee amount | Only refund `heldForMerchant` (merchant portion) |
| Using `capturedAmounts` for refund limit | Use `heldForMerchant - refundedAmounts` |
| Forgetting to update status on full refund | Check `if (refundedAmounts == heldForMerchant)` |
| Refund from AUTHORIZED state | Require `paymentStatus == CAPTURED` |
| Allowing refund after window | Check `block.timestamp <= capturedTimestamp + refundWindow` |

---

## Next: S5 Marketplace Split Payments

You'll implement exact basis-point splits for marketplace payments (P1-05).