# S4 Spec: Refunds within Window

## Overview
Add `refund()` function to return captured funds to payer within the refund window.

---

## State Machine Addition

```
CAPTURED (2) ──► REFUNDED (5) (when fully refunded)
     │
     └─ refund() (partial or full)
```

---

## New Function

### `refund(bytes32 paymentId, uint256 amount)`
- **Caller**: Anyone (permissionless like capture) — merchant or payer or third party
- **Preconditions**:
  - `paymentStatus[paymentId] == PaymentStatus.CAPTURED`
  - `block.timestamp <= captureTimestamp + refundWindow` — need to track capture time!
  - `amount > 0`
  - `amount <= capturedAmounts[paymentId] - refundedAmounts[paymentId]`
- **Actions**:
  - Update `refundedAmounts[paymentId] += amount` (CEI: before transfer)
  - If `refundedAmounts[paymentId] == capturedAmounts[paymentId]` → `paymentStatus = REFUNDED`
  - Transfer `amount` from escrow to `authorizedPayer[paymentId]`
  - Emit `PaymentRefunded`

---

## Storage Addition

Need to track **when capture happened** for refund window calculation:

```solidity
mapping(bytes32 => uint256) public capturedTimestamp; // when first capture occurred
```

Or we could use `authorizedExpiry` but that's for authorize expiry, not capture time.

**Better**: Add `capturedTimestamp` mapping, set on first capture (when status goes from AUTHORIZED → CAPTURED).

---

## New Events

```solidity
event PaymentRefunded(
    bytes32 indexed paymentId,
    address indexed payer,
    uint256 amount
);
```

---

## New Errors

```solidity
error NotCaptured();
error RefundWindowExpired();
error RefundExceedsCaptured();
```

(Already defined in contract)

---

## Refund Window Logic

- `refundWindow` = configurable in constructor (default 7 days = 604800 seconds)
- Refund deadline = `capturedTimestamp + refundWindow`
- After deadline → `RefundWindowExpired()`

---

## Partial Refunds

- Can refund any amount up to `capturedAmount - refundedAmount`
- Multiple partial refunds allowed
- When `refundedAmount == capturedAmount` → status = REFUNDED

---

## CEI Pattern

```solidity
function refund(bytes32 paymentId, uint256 amount) external nonReentrant {
    // Validations
    if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
    if (block.timestamp > capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
    if (amount == 0) revert ZeroAmount();
    if (amount > capturedAmounts[paymentId] - refundedAmounts[paymentId]) revert RefundExceedsCaptured();

    // CEI: UPDATE STATE BEFORE TRANSFER
    refundedAmounts[paymentId] += amount;
    if (refundedAmounts[paymentId] == capturedAmounts[paymentId]) {
        paymentStatus[paymentId] = PaymentStatus.REFUNDED;
    }

    address payer = authorizedPayer[paymentId];
    usdc.safeTransfer(payer, amount);

    emit PaymentRefunded(paymentId, payer, amount);
}
```

---

## Tests Required

| Test | Description |
|------|-------------|
| `testRefund_Success_Full` | Full refund of captured amount |
| `testRefund_Success_Partial` | Partial refund, remainder can be refunded later |
| `testRefund_Revert_NotCaptured` | Refund on AUTHORIZED/VOIDED/EXPIRED |
| `testRefund_Revert_WindowExpired` | Refund after refundWindow |
| `testRefund_Revert_OverRefund` | Refund > captured - refunded |
| `testRefund_Revert_ZeroAmount` | Zero amount |
| `testRefund_MultiplePartial` | Multiple partial refunds until fully refunded |

---

## Integration Notes

- In `capture()`: when `escrowedAmounts[paymentId] == 0` (first full capture or final partial), set `capturedTimestamp[paymentId] = block.timestamp`
- For partial captures that don't fully capture: don't update capturedTimestamp yet? Or update on first capture?
- **Decision**: Set `capturedTimestamp` on FIRST capture (when capturedAmounts goes from 0 to > 0). This starts the refund window clock.

---

## Security

- `nonReentrant` + CEI (update refundedAmounts before transfer)
- Status check ensures only CAPTURED can be refunded
- Window check prevents late refunds
- Amount check prevents over-refunding