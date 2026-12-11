# Lesson S6: Batch Payouts (Bounded Loop)

## What You Built

In S6, you added **`payout()`** to `PaymentEscrow.sol` for gas-efficient batch transfers to multiple recipients — admin-only treasury operations.

---

## Key Design Decisions

### 1. Bounded Loop — MAX_BATCH_SIZE

```solidity
uint256 public constant MAX_BATCH_SIZE = 100;

if (recipients.length > MAX_BATCH_SIZE) revert BatchSizeExceeded();
```

**Why?**
- Unbounded loops can exceed block gas limit (30M on Base)
- Each ERC20 transfer ~21,000 gas + overhead
- 100 * 21k = ~2.1M gas, well under limit
- Adjustable if needed (but constant = immutable for gas)

### 2. Only Owner (Admin) — Not Permissionless

```solidity
function payout(address[] calldata recipients, uint256[] calldata amounts) external onlyOwner { ... }
```

**Why?**
- Treasury operations = platform/admin decision
- Unlike `refund()` (helps payer) or `release()` (helps merchant), payout moves platform funds
- Requires admin authorization

### 3. Pre-validate Everything Before Transfers (CEI)

```solidity
// 1. Validate lengths
if (recipients.length != amounts.length) revert InvalidBatchLength();

// 2. Validate each element
for (i...) {
    if (recipients[i] == address(0)) revert ZeroAddress();
    if (amounts[i] == 0) revert ZeroAmount();
    totalAmount += amounts[i];
}

// 3. Check contract balance
if (usdc.balanceOf(address(this)) < totalAmount) revert InsufficientBalance();

// 4. THEN transfer
for (i...) usdc.safeTransfer(recipients[i], amounts[i]);
```

**Why?** Check-Effects-Interactions — all validations before any external calls.

### 4. Full Event for Reconciliation

```solidity
event BatchPayout(
    address indexed admin,
    address[] recipients,
    uint256[] amounts,
    uint256 totalAmount
);
```

- Indexed `admin` for filtering
- Full arrays on-chain for audit/reconciliation
- `totalAmount` for quick verification

---

## Errors

| Error | When |
|-------|------|
| `InvalidBatchLength()` | lengths mismatch or empty |
| `BatchSizeExceeded()` | > MAX_BATCH_SIZE |
| `ZeroAddress()` | any recipient = address(0) |
| `ZeroAmount()` | any amount = 0 |
| `InsufficientBalance()` | contract USDC < totalAmount |

---

## Gas Considerations

| Batch Size | Est. Gas | Notes |
|------------|----------|-------|
| 10 | ~250k | Typical small batch |
| 50 | ~1.1M | Medium batch |
| 100 | ~3.1M | Max batch (under 30M limit) |

---

## Quiz

### Q1: What is `MAX_BATCH_SIZE` and why?
A) 50 — to save gas
B) 100 — ~2.1M gas for transfers, well under 30M block limit
C) 1000 — for large batches
D) Unlimited — no gas concerns on L2

### Q2: Who can call `payout()`?
A) Anyone (permissionless)
B) Only the payer
C) Only the operator/merchant
D) Only the owner (admin)

### Q3: What happens if `recipients.length != amounts.length`?
A) Uses 0 for missing amounts
B) Reverts `InvalidBatchLength()`
C) Only processes matching pairs
D) Truncates to shorter length

### Q4: When is contract balance checked?
A) After each transfer
B) Before any transfers (CEI)
C) Not checked (transfers will fail)
D) Only for first recipient

### Q5: Why validate all elements before any transfers?
A) To save gas
B) CEI pattern — avoid partial state changes on failure
C) To emit event first
D) No reason

### Q6: What does `BatchPayout` event include for reconciliation?
A) Only total amount
B) Admin, recipients[], amounts[], totalAmount
C) Just recipient addresses
D) Nothing (off-chain only)

---

## Answers

1. **B** — 100 transfers * ~21k gas = ~2.1M, well under 30M block limit.
2. **D** — Treasury operations are admin-only (`onlyOwner`).
3. **B** — `InvalidBatchLength()` — arrays must match exactly.
4. **B** — CEI: check balance before any transfers.
5. **B** — CEI: validate everything upfront; if any fails, no transfers happen.
6. **B** — Full arrays on-chain for audit/reconciliation.

---

## Common Pitfalls

| Pitfall | Fix |
|---------|-----|
| Unbounded loop | Use `MAX_BATCH_SIZE` constant |
| Not checking balance first | Check `usdc.balanceOf(address(this)) >= totalAmount` before loop |
| Partial transfers on failure | CEI: validate all, then transfer all |
| Length mismatch | Validate `recipients.length == amounts.length` upfront |
| Zero address/amount in array | Check each element in validation loop |

---

## Next: S7 — Recurring Charges / Spend Permissions (P1-07)

You'll implement spend permission-based recurring charges using EIP-7702 wallet-based permissions.