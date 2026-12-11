# Lesson S5: Marketplace Split Payments (Exact BPS)

## What You Built

In S5, you added **`split()`** to `PaymentEscrow.sol` for marketplace payments — distributing captured funds to multiple recipients with exact basis-point precision.

---

## Key Design Decisions

### 1. Split Only the Merchant Portion

```solidity
// In capture():
heldForMerchant[paymentId] += receiverAmount;  // amount - fee

// In split():
uint256 availableToSplit = heldForMerchant[paymentId] - splitAmounts[paymentId];
```

**Why?** Platform fee already paid on `capture()`. Split only distributes what belongs to the merchant (sellers, affiliates, etc.).

### 2. Exact BPS Math — No Dust

```solidity
// MATH: amount = totalToSplit * bps / 10000 (integer division rounds down)
// LAST recipient gets: totalToSplit - sum(previous)
```

| Scenario | Total | Shares (bps) | Calculation | Result |
|----------|-------|--------------|-------------|--------|
| Even | 990,000 | 5000, 5000 | 990000*5000/10000 | 495,000 each |
| Odd | 990,001 | 3333, 3333, 3334 | 990001*3333/10000 = 329,967 | 329,967, 329,967, 330,067 |

**Key**: Integer division rounds down. Last recipient gets remainder → **sum of transfers = total exactly, zero dust.**

### 3. Shares Must Sum to 10,000

```solidity
uint256 sumBps = 0;
for (i...) sumBps += shares[i].bps;
if (sumBps != 10_000) revert InvalidSplitShares();
```

**Why?** Basis points denominator = 10,000 (100%). Enforces complete distribution.

### 4. Only Operator (Merchant) Can Split — Not Permissionless

```solidity
function split(bytes32 paymentId, SplitShare[] calldata shares) external nonReentrant {
    // No "vm.prank(anyone)" — only merchant calls this
}
```

**Why?** Merchant decides how to split THEIR money. Unlike refund/release (helpful for payer), split is a business decision.

### 5. Split Window (Optional)

```solidity
uint256 public splitWindow;  // 0 = no window

if (splitWindow > 0 && block.timestamp > capturedTimestamp + splitWindow) {
    revert SplitWindowExpired();
}
```

**Why?** Merchant might want time limit on splits (e.g., "must split within 30 days"). Default 0 = no limit.

---

## State Machine Updated

```
CAPTURED (2) ──► SPLIT (6) — when fully split
     │
     └─ split() (full or partial)
```

(We don't add SPLIT status enum yet — track via `splitAmounts == heldForMerchant`)

---

## Storage

```solidity
struct SplitShare {
    address recipient;
    uint256 bps;
    bytes32 metadata;  // order ID, item ID, etc.
}

mapping(bytes32 => SplitShare[]) public splitShares;  // on-chain for receipts
mapping(bytes32 => uint256) public splitAmounts;      // total already split
uint256 public splitWindow;                            // optional deadline
```

---

## Events

```solidity
event PaymentSplit(
    bytes32 indexed paymentId,
    address[] recipients,
    uint256[] bps,
    uint256[] amounts,
    bytes32[] metadata,
    uint256 totalAmount
);
```

- Indexed `paymentId` for filtering
- Arrays for full per-recipient data (indexing, reconciliation)
- `metadata` = opaque bytes32 for order/item references

---

## CEI Pattern Maintained

```solidity
// 1. Validate
// 2. Store shares (state change)
splitShares[paymentId] = shares;

// 3. Update splitAmounts BEFORE transfers
for (...) {
    splitAmounts[paymentId] += amount;
    // 4. Transfer LAST
    usdc.safeTransfer(recipient, amount);
}
```

---

## Errors

| Error | When |
|-------|------|
| `NotCaptured()` | Status != CAPTURED |
| `InvalidSplitShares()` | Empty, sum != 10000, zero bps |
| `ZeroAddress()` | Recipient = address(0) |
| `SplitWindowExpired()` | Past deadline (if window set) |

---

## Quiz

### Q1: What portion of a captured payment does `split()` distribute?
A) Full captured amount
B) Only the platform fee
C) Only the merchant portion (heldForMerchant)
D) Only the refunded amount

### Q2: If splitting 990,001 among 3333, 3333, 3334 bps, what does the last recipient get?
A) 330,000
B) 329,967
C) 330,067
D) 330,001

### Q3: What must the sum of all shares' bps equal?
A) 100
B) 1000
C) 10000
D) The captured amount

### Q4: Who can call `split()`?
A) Anyone (permissionless)
B) Only the payer
C) Only the operator/merchant
D) Only the admin

### Q5: Why does the last recipient get the remainder?
A) To save gas
B) To avoid dust (ensure sum of transfers = total exactly)
C) To reward the last seller
D) No reason

### Q6: What does `splitWindow` control?
A) How long before capture expires
B) How long before refund expires
C) How long merchant has to call split() (0 = no limit)
D) How long payer has to authorize

### Q7: Where are split shares stored for indexing/receipts?
A) Only in events
B) In `splitShares[paymentId]` mapping
C) In a separate contract
D) Not stored (recomputed from events)

---

## Answers

1. **C** — Platform fee paid on capture; split only distributes merchant portion (`heldForMerchant`).
2. **C** — 990001 * 3333 / 10000 = 329,967 (first two), last gets 990001 - 329967 - 329967 = 330,067.
3. **C** — 10,000 = 100% in basis points.
4. **C** — Merchant controls their split. Not permissionless like refund.
5. **B** — Integer division rounds down; last gets remainder → exact total, zero dust.
6. **C** — Optional deadline for merchant to split. Default 0 = no limit.
7. **B** — `mapping(bytes32 => SplitShare[]) public splitShares` stored on-chain for receipts.

---

## Common Pitfalls

| Pitfall | Fix |
|---------|-----|
| Splitting fee portion | Use `heldForMerchant - splitAmounts`, not `capturedAmounts` |
| Shares don't sum to 10000 | Validate `sumBps == 10_000` |
| Dust left over | Last recipient gets `total - distributed` |
| Forgetting to store shares | Copy calldata → storage before transfers |
| Stack too deep in tests | Use internal helper functions |

---

## Next: S6 Batch Payouts (P1-06)

You'll implement `payout()` with bounded loop for gas-efficient batch transfers to multiple recipients.