# S3 Lesson: Authorize / Capture / Void / Expiry State Machine

## What We Built

Extended `PaymentEscrow.sol` with the full authorize→capture state machine:
- `authorize()` — Lock funds in escrow (no settlement yet)
- `capture()` — Settle authorized funds (full or partial)
- `voidPayment()` — Return locked funds to payer (merchant-initiated)
- `expire()` — Permissionless reclaim after expiry (anyone can call)

---

## State Machine

```
NONE (0)
  │
  ├─ authorize() ──► AUTHORIZED (1) ──┬─ capture() ──────► CAPTURED (2) ──► REFUNDED (5)
  │                                   │
  │                                   ├─ voidPayment() ──► VOIDED (3)
  │                                   │
  │                                   └─ expire() ───────► EXPIRED (4)
  │
  └─ charge() ────────────────────────► CAPTURED (2)  (immediate, no auth state)
```

---

## Key Concepts

### 1. State Storage

```solidity
enum PaymentStatus { NONE, AUTHORIZED, CAPTURED, VOIDED, EXPIRED, REFUNDED }
mapping(bytes32 => PaymentStatus) public paymentStatus;
mapping(bytes32 => uint256) public escrowedAmounts;   // locked on authorize
mapping(bytes32 => uint256) public capturedAmounts;   // settled on capture
mapping(bytes32 => uint256) public refundedAmounts;   // returned on refund (S4)
mapping(bytes32 => uint256) public authorizedExpiry;  // when auth expires
mapping(bytes32 => address) public authorizedReceiver; // for capture
mapping(bytes32 => address) public authorizedPayer;    // for void/expire
```

**Why separate mappings**: O(1) lookups; gas efficient vs struct array.

### 2. `authorize()` — Lock Funds

```solidity
function authorize(PaymentInfo calldata info, address collector, bytes calldata auth)
    external nonReentrant
{
    // Same validations as charge()
    // ...
    
    // CEI: SET STATE BEFORE COLLECTOR CALL
    usedPaymentIds[paymentId] = true;
    escrowedAmounts[paymentId] = info.amount;
    paymentStatus[paymentId] = PaymentStatus.AUTHORIZED;
    authorizedExpiry[paymentId] = info.expiry;
    authorizedReceiver[paymentId] = info.receiver;
    authorizedPayer[paymentId] = info.payer;

    // Collector pulls tokens INTO escrow
    uint256 collected = collector.collect(address(usdc), info.payer, address(this), info.amount, auth);
    
    emit PaymentAuthorized(paymentId, info.payer, info.receiver, info.amount, info.expiry, collector);
}
```

**Key points**:
- Collector pulls tokens FROM payer TO escrow (not to merchant yet)
- State updated BEFORE collector call (CEI) — if collector reenters, `usedPaymentIds` already true
- Stores `receiver` and `payer` for later `capture()`/`voidPayment()`/`expire()`

### 3. `capture()` — Settle (Full or Partial)

```solidity
function capture(bytes32 paymentId, uint256 amount) external nonReentrant {
    // Validations
    if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
    if (block.timestamp > authorizedExpiry[paymentId]) revert AuthExpired();
    if (amount == 0) revert ZeroAmount();
    if (amount > escrowedAmounts[paymentId]) revert InvalidCaptureAmount();

    // Fee on CAPTURED amount (not authorized)
    // MATH: fee = amount * feeBps / 10000
    uint256 feeAmount = (amount * feeBps) / 10_000;
    uint256 receiverAmount = amount - feeAmount;

    // CEI: UPDATE STATE BEFORE TRANSFERS
    escrowedAmounts[paymentId] -= amount;
    capturedAmounts[paymentId] += amount;
    if (escrowedAmounts[paymentId] == 0) {
        paymentStatus[paymentId] = PaymentStatus.CAPTURED;
    }

    address receiver = authorizedReceiver[paymentId];
    
    // Distribute
    if (feeAmount > 0) usdc.safeTransfer(feeReceiver, feeAmount);
    if (receiverAmount > 0) usdc.safeTransfer(receiver, receiverAmount);

    emit PaymentCaptured(paymentId, receiver, amount, feeAmount);
}
```

**Partial capture**: Capture ≤ authorized amount. Remainder stays escrowed for later capture.
- Fee calculated on **captured amount**, not authorized amount
- If `escrowedAmounts` hits 0 → status = CAPTURED
- Multiple partial captures allowed until fully captured or voided/expired

### 4. `voidPayment()` — Merchant Cancels

```solidity
function voidPayment(bytes32 paymentId) external nonReentrant {
    // Check already voided/expired FIRST (status = VOIDED or EXPIRED)
    if (paymentStatus[paymentId] == PaymentStatus.VOIDED || 
        paymentStatus[paymentId] == PaymentStatus.EXPIRED) revert AlreadyVoided();
    if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();

    uint256 amount = escrowedAmounts[paymentId];
    address payer = authorizedPayer[paymentId];

    // CEI: CLEAR STATE BEFORE TRANSFER
    escrowedAmounts[paymentId] = 0;
    paymentStatus[paymentId] = PaymentStatus.VOIDED;

    usdc.safeTransfer(payer, amount);
    emit PaymentVoided(paymentId, payer, amount);
}
```

**Why check VOIDED/EXPIRED first**: Prevents reentrancy after state change but before transfer completes.

### 5. `expire()` — Permissionless Auto-Reclaim

```solidity
function expire(bytes32 paymentId) external nonReentrant {
    if (paymentStatus[paymentId] == PaymentStatus.VOIDED || 
        paymentStatus[paymentId] == PaymentStatus.EXPIRED) revert AlreadyVoided();
    if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
    if (block.timestamp <= authorizedExpiry[paymentId]) revert NotExpired();

    uint256 amount = escrowedAmounts[paymentId];
    address payer = authorizedPayer[paymentId];

    // CEI: CLEAR STATE BEFORE TRANSFER
    escrowedAmounts[paymentId] = 0;
    paymentStatus[paymentId] = PaymentStatus.EXPIRED;

    usdc.safeTransfer(payer, amount);
    emit PaymentExpired(paymentId, payer, amount);
}
```

**Why permissionless**: Payer might be offline; anyone (bots, relayers) can call to reclaim expired funds.

---

## Fee Math: Capture vs Charge

| Scenario | Fee Base | Formula |
|----------|----------|---------|
| `charge()` | Full amount | `fee = amount * feeBps / 10000` |
| `capture()` | Captured amount | `fee = capturedAmount * feeBps / 10000` |

**Why**: Merchant might partial capture; fee should match value actually settled.

---

## Security Patterns Reinforced

| Pattern | Where Used |
|---------|------------|
| **CEI** | All 4 functions: state updates before transfers |
| **nonReentrant** | All 4 functions (ReentrancyGuard) |
| **Status checks first** | `voidPayment`/`expire` check VOIDED/EXPIRED before AUTHORIZED |
| **Replay protection** | `usedPaymentIds` on `authorize()` (same as `charge()`) |
| **Expiry enforcement** | `capture()` checks `block.timestamp > authorizedExpiry` |
| **Partial capture safety** | `amount <= escrowedAmounts[paymentId]` |

---

## Testing Patterns

### Mock Collector Still Mints
```solidity
function collect(...) external returns (uint256) {
    MockUSDC(token).mint(to, amount); // mints to escrow
    return returnAmount;
}
```

**Why**: Real ERC-3009 uses signatures, not allowances. Mint = same net effect.

### Balance Assertions Adjust for Mock Behavior
```solidity
// Mock mints to escrow on authorize, then void/expire transfers escrow → payer
// So payer GAINS the amount (10M → 11M)
assertEq(usdc.balanceOf(payer), 11_000_000);
```

---

## Quiz: Prove You Understand

1. **In `authorize()`, why do we set `paymentStatus = AUTHORIZED` BEFORE calling `collector.collect()`?**
   - A) Gas optimization
   - B) If collector reenters, replay protection already active
   - C) Event emission order
   - D) Required by ERC-3009

2. **When capturing partially (e.g., 0.4 USDC of 1 USDC authorized), what happens to the remainder?**
   - A) Auto-voids after first capture
   - B) Stays in `escrowedAmounts` for future capture/void/expire
   - C) Sent to fee receiver
   - D) Burned

3. **Why does `voidPayment()` check `paymentStatus == VOIDED || EXPIRED` FIRST, before checking `AUTHORIZED`?**
   - A) Gas optimization
   - B) Prevents reentrancy after state change but before transfer
   - C) Error precedence
   - D) Required by spec

4. **What's the fee calculation difference between `charge()` and `capture()`?**
   - A) Same formula, same base
   - B) `charge()` uses authorized amount, `capture()` uses captured amount
   - C) `capture()` charges double fee
   - D) `charge()` has no fee

5. **Why is `expire()` permissionless (anyone can call)?**
   - A) Gas optimization
   - B) Payer might be offline; bots/relayers can reclaim
   - C) Reduces admin burden
   - D) Required by ERC-3009

---

## Answers

1. **B** — CEI: if we transferred first, a malicious collector could re-enter `authorize()` before `usedPaymentIds` is set, causing double-spend.

2. **B** — Partial capture leaves remainder escrowed. Merchant can capture again later, or void/expire the remainder.

3. **B** — After state changes to VOIDED but before transfer completes, a reentrant call would see `VOIDED` status and correctly revert `AlreadyVoided` instead of incorrectly passing `NotAuthorized`.

4. **B** — `charge()` fee = `amount * feeBps / 10000`. `capture()` fee = `capturedAmount * feeBps / 10000`. Different bases because capture can be partial.

5. **B** — Expired funds need a way back to payer even if payer is offline. Permissionless = anyone (bots, relayers, merchant) can trigger the reclaim.

---

## Next: S4 — Refunds within Window

Add `refund()` function:
- Only on `CAPTURED` payments
- Within `refundWindow` (e.g., 7 days)
- Returns up to `capturedAmount - refundedAmount` to payer
- Updates `refundedAmounts` and status → `REFUNDED` when fully refunded