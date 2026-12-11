# S6 Spec: Batch Payouts (Bounded Loop)

## Overview
Add `payout()` function for gas-efficient batch transfers to multiple recipients. Uses bounded loop to prevent out-of-gas on large arrays.

---

## Function

### `payout(address[] calldata recipients, uint256[] calldata amounts)`

**Caller**: Only owner (admin) — platform-controlled batch payouts

**Preconditions**:
- `recipients.length == amounts.length`
- `recipients.length <= MAX_BATCH_SIZE` (gas limit protection)
- Contract has sufficient USDC balance
- No zero addresses, no zero amounts

**Actions**:
- Loop through arrays (bounded by MAX_BATCH_SIZE)
- Transfer each amount to each recipient
- Emit `BatchPayout` event with all data

---

## Constants

```solidity
uint256 public constant MAX_BATCH_SIZE = 100;  // safe for block gas limit
```

---

## Events

```solidity
event BatchPayout(
    address indexed admin,
    address[] recipients,
    uint256[] amounts,
    uint256 totalAmount
);
```

---

## Errors

```solidity
error InvalidBatchLength();
error BatchSizeExceeded();
error ZeroAmount();
error ZeroAddress();
error InsufficientBalance();
```

---

## Gas Considerations

- Max 100 transfers per tx (adjustable by owner)
- Each transfer ~21,000 gas + overhead
- 100 * 21k = ~2.1M gas, well under 30M block limit
- Could increase if using `ERC20` batch transfer pattern, but simple loop is fine for 100

---

## Test Cases

1. **Success**: 10 recipients, varying amounts
2. **Success**: Max batch size (100)
3. **Revert**: Length mismatch
4. **Revert**: Exceeds MAX_BATCH_SIZE
5. **Revert**: Zero address in array
6. **Revert**: Zero amount in array
7. **Revert**: Not owner
8. **Revert**: Insufficient contract balance