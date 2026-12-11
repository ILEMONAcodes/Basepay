# S5 Spec: Marketplace Split Payments (Exact BPS)

## Overview
Add `split()` function to distribute captured funds to multiple recipients with exact basis-point precision. No dust — last recipient gets remainder.

---

## State Machine Addition

```
CAPTURED (2) ──► SPLIT (6) (when fully split)
     │
     └─ split() (full or partial, but typically full)
```

---

## New Function

### `split(bytes32 paymentId, SplitShare[] calldata shares)`

**Caller**: Only operator (merchant/admin) — not permissionless like refund

**Preconditions**:
- `paymentStatus[paymentId] == PaymentStatus.CAPTURED` (or SPLIT for additional splits?)
- `block.timestamp <= capturedTimestamp[paymentId] + splitWindow` (optional window, or unlimited?)
- Sum of shares = 10,000 bps (or we handle remainder)
- `sum(shares.amount) <= heldForMerchant[paymentId] - splitAmounts[paymentId]`

**Actions**:
- Update `splitAmounts[paymentId]` for each share
- If fully split → `paymentStatus = SPLIT`
- Transfer to each recipient
- Emit `PaymentSplit`

---

## SplitShare Struct

```solidity
struct SplitShare {
    address recipient;
    uint256 bps;        // basis points (0-10000)
    bytes32 metadata;   // optional: order ID, item ID, etc.
}
```

---

## Basis Point Math (Critical — No Dust)

```solidity
// Total to distribute = heldForMerchant - alreadySplit
uint256 totalToSplit = heldForMerchant[paymentId] - splitAmounts[paymentId];

// Calculate each share: amount = totalToSplit * bps / 10000
// LAST recipient gets remainder to avoid dust
uint256 sum = 0;
for (i = 0; i < shares.length - 1; i++) {
    uint256 amount = (totalToSplit * shares[i].bps) / 10_000;
    sum += amount;
    // transfer amount to shares[i].recipient
}
// Last recipient gets: totalToSplit - sum
```

**Key**: Integer division rounds down. Last recipient gets the remainder, ensuring sum of transfers = totalToSplit exactly.

---

## Storage Additions

```solidity
struct SplitInfo {
    address recipient;
    uint256 bps;
    bytes32 metadata;
    uint256 amount;
}

mapping(bytes32 => SplitInfo[]) public splitShares;     // stored per payment for receipts/indexing
mapping(bytes32 => uint256) public splitAmounts;       // total already split
mapping(bytes32 => bool) public fullySplit;            // status optimization

// Split window (optional, separate from refund window)
uint256 public splitWindow;
```

---

## New Events

```solidity
struct SplitShareEvent {
    address recipient;
    uint256 bps;
    uint256 amount;
    bytes32 metadata;
}

event PaymentSplit(
    bytes32 indexed paymentId,
    SplitShareEvent[] shares,
    uint256 totalAmount
);
```

---

## New Errors

```solidity
error NotCaptured();              // wrong status
error InvalidSplitShares();       // empty, sum != 10000, zero bps
error SplitExceedsHeld();         // trying to split more than available
error SplitWindowExpired();       // if window enforced
error ZeroAmount();               // individual share zero
```

---

## Platform Fee Handling

- Platform fee already paid on `capture()`
- `split()` only distributes the **merchant portion** (`heldForMerchant`)
- Merchant defines how THEIR portion splits among sellers/affiliates

---

## Test Cases

1. **Full split**: 10000 bps → 3 recipients (3000, 3000, 4000)
2. **Partial split**: split 50% now, 50% later
3. **Remainder to last**: verify exact math, no dust
4. **Reverts**: not CAPTURED, sum != 10000, zero bps, exceed held
5. **Events**: correct emit with all amounts
6. **Fuzz**: random bps arrays summing to 10000, verify sum of transfers = total