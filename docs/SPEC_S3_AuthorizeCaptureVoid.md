# S3 Spec: Authorize / Capture / Void / Expiry

## Overview
Extend PaymentEscrow with the full authorize→capture state machine (P1-03, P1-04, P1-05).

---

## State Machine

```
NONE (0)
  │
  ├─ authorize() ──► AUTHORIZED (1) ──┬─ capture() ──────► CAPTURED (2) ──► REFUNDED (4)
  │                                   │
  │                                   ├─ void() ─────────► VOIDED (3)
  │                                   │
  │                                   └─ expire() ───────► EXPIRED (5)
  │
  └─ charge() ────────────────────────► CAPTURED (2)  (immediate, no auth state)
```

**Status Enum:**
```solidity
enum PaymentStatus { NONE, AUTHORIZED, CAPTURED, VOIDED, EXPIRED, REFUNDED }
```

---

## Storage Additions

```solidity
mapping(bytes32 => PaymentStatus) public paymentStatus;
mapping(bytes32 => uint256) public escrowedAmounts;   // locked on authorize
mapping(bytes32 => uint256) public capturedAmounts;   // settled on capture
mapping(bytes32 => uint256) public refundedAmounts;   // returned on refund
mapping(bytes32 => uint256) public authorizedExpiry;  // when auth expires
```

---

## New Functions

### 1. `authorize(PaymentInfo calldata info, address collector, bytes calldata auth)`
- Same validations as `charge()` + `info.amount > 0`
- Collector pulls tokens FROM payer TO escrow
- Sets `escrowedAmounts[paymentId] = info.amount`
- Sets `paymentStatus[paymentId] = AUTHORIZED`
- Sets `authorizedExpiry[paymentId] = info.expiry`
- Emits `PaymentAuthorized(paymentId, payer, receiver, amount, expiry, collector)`

### 2. `capture(bytes32 paymentId, uint256 amount)`
- **Only** caller = `receiver` (merchant) or `operator` (need role? or permissionless?)
- **Actually:** Anyone can call if they have the paymentId (like charge)
- Must be `AUTHORIZED` and not expired
- `amount <= escrowedAmounts[paymentId]` (partial capture allowed)
- Transfer `amount - fee` to receiver, `fee` to feeReceiver
- Update: `capturedAmounts[paymentId] += amount`, `escrowedAmounts[paymentId] -= amount`
- If `escrowedAmounts[paymentId] == 0` → `status = CAPTURED`
- Emits `PaymentCaptured(paymentId, receiver, amount, feeAmount)`

### 3. `void(bytes32 paymentId)`
- Must be `AUTHORIZED`
- Returns full `escrowedAmounts[paymentId]` to `payer`
- Sets `escrowedAmounts[paymentId] = 0`, `status = VOIDED`
- Emits `PaymentVoided(paymentId, payer, amount)`

### 4. `expire(bytes32 paymentId)` (permissionless, anyone can call)
- Must be `AUTHORIZED` AND `block.timestamp > authorizedExpiry[paymentId]`
- Returns full `escrowedAmounts[paymentId]` to `payer`
- Sets `escrowedAmounts[paymentId] = 0`, `status = EXPIRED`
- Emits `PaymentExpired(paymentId, payer, amount)`

---

## Events

```solidity
event PaymentAuthorized(
    bytes32 indexed paymentId,
    address indexed payer,
    address indexed receiver,
    uint256 amount,
    uint256 expiry,
    address collector
);

event PaymentCaptured(
    bytes32 indexed paymentId,
    address indexed receiver,
    uint256 amount,
    uint256 feeAmount
);

event PaymentVoided(
    bytes32 indexed paymentId,
    address indexed payer,
    uint256 amount
);

event PaymentExpired(
    bytes32 indexed paymentId,
    address indexed payer,
    uint256 amount
);
```

---

## Custom Errors (add to existing)

```solidity
error NotAuthorized();
error NotCaptured();
error NotExpired();
error InvalidCaptureAmount();
error AlreadyCaptured();
error AlreadyVoided();
error AlreadyExpired();
error RefundExceedsCaptured();
error RefundWindowExpired();
```

---

## Integration with Existing

- `charge()` remains unchanged (immediate settlement, no AUTHORIZED state)
- `refund()` (S4) will use `capturedAmounts` and `refundWindow`
- `usedPaymentIds` still prevents replay on `authorize()` (same `paymentId` hash)

---

## Tests Required

| Test | Description |
|------|-------------|
| `testAuthorize_Success` | Full authorize flow, escrowedAmount set, status AUTHORIZED |
| `testAuthorize_Revert_Expired` | Expiry in past |
| `testAuthorize_Revert_Replay` | Same paymentId twice |
| `testCapture_Success_Full` | Capture full authorized amount |
| `testCapture_Success_Partial` | Capture partial, remainder stays escrowed |
| `testCapture_Revert_NotAuthorized` | Capture on NONE |
| `testCapture_Revert_OverCapture` | Capture > escrowed |
| `testCapture_Revert_Expired` | Capture after expiry |
| `testVoid_Success` | Void returns to payer |
| `testVoid_Revert_NotAuthorized` | Void on CAPTURED |
| `testExpire_Success` | Expire after timestamp |
| `testExpire_Revert_NotExpired` | Expire before timestamp |
| `testExpire_Revert_NotAuthorized` | Expire on VOIDED |

---

## Security Considerations

1. **Reentrancy**: `nonReentrant` on all state-changing functions
2. **CEI**: Update status/amounts BEFORE transfers
3. **Access**: `capture` permissionless (anyone with paymentId) — like `charge`
4. **Expiry**: `expire()` permissionless (anyone can reclaim expired funds)
5. **Partial capture**: Fee calculated on captured amount, not authorized
6. **Refund window**: Not yet implemented (S4) — only tracked