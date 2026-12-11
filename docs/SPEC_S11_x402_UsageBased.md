# SPEC S11: x402 Usage-Based Payments — "upto" Scheme (P1-10)

## Overview
Implement the **x402 "upto" scheme** for usage-based API calls on Base Sepolia.
- Buyer authorizes a **maximum amount** (cap)
- Server runs the API handler, measures actual usage
- Server settles **actual usage** (capped at max) via `settleX402Upto()`
- If actual < max, difference is NOT charged (buyer only pays for what they used)

---

## 1. Smart Contract: PaymentEscrow.sol Extensions

### New Function
```solidity
function settleX402Upto(
    bytes32 paymentId,
    address payer,
    address payTo,
    uint256 maxAmount,
    uint256 actualAmount,
    uint256 deadline,
    bytes memory authorization,
    bytes memory builderCode
) external returns (bool);
```

### Parameters
| Param | Source | Notes |
|-------|--------|-------|
| `paymentId` | `keccak256(abi.encode(payer, payTo, maxAmount, deadline, nonce))` | Unique per authorization |
| `payer` | From EIP-3009 `from` field | Must match signature |
| `payTo` | Merchant address (from route config) | Must be onboarded merchant |
| `maxAmount` | Dollar cap → USDC units (6 decimals) | Authorization covers up to this |
| `actualAmount` | Measured usage → USDC units | Must be ≤ maxAmount |
| `deadline` | Unix timestamp | Must be > block.timestamp |
| `authorization` | Full EIP-3009 `TransferWithAuthorization` struct | `(from, to, value, validAfter, validBefore, nonce, v, r, s)` — `value` = `maxAmount` |
| `builderCode` | Optional attribution bytes | Pass through to event |

### Behavior
1. **Replay check**: `require(!usedPaymentIds[paymentId], "Already used")`
2. **Deadline check**: `require(deadline > block.timestamp, "Expired")`
3. **Merchant check**: `require(merchantRegistry.isActiveMerchant(payTo), "Not merchant")`
4. **Amount check**: `require(actualAmount <= maxAmount, "Exceeds authorized max")`
5. **Signature verification**: Reconstruct EIP-3009 digest with `value = maxAmount`, `ecrecover` → must match `payer`
6. **Transfer**: `usdc.transferWithAuthorization(...)` with the verified signature — pulls `maxAmount` from payer
7. **Refund excess**: If `actualAmount < maxAmount`, transfer `(maxAmount - actualAmount)` back to `payer`
8. **Fee on actual**: `fee = actualAmount * protocolFeeBps / 10000`; `net = actualAmount - fee`
9. **Accounting**:
   - `escrowedAmounts[paymentId] = actualAmount`
   - `capturedAmounts[paymentId] = net` (immediate capture)
   - `heldForMerchant[payTo] += net`
   - `protocolFeesCollected += fee`
10. **Emit**: `X402UptoSettled(paymentId, payer, payTo, maxAmount, actualAmount, fee, net, builderCode)`
11. **Mark used**: `usedPaymentIds[paymentId] = true`
12. **Return**: `true`

### Events
```solidity
event X402UptoSettled(
    bytes32 indexed paymentId,
    address indexed payer,
    address indexed payTo,
    uint256 maxAmount,
    uint256 actualAmount,
    uint256 fee,
    uint256 net,
    bytes builderCode
);
```

### Custom Errors
```solidity
error X402UptoExceedsMax(uint256 actual, uint256 max);
error X402UptoRefundFailed(); // if refund transfer reverts
// Reuse: X402AlreadyUsed, X402Expired, X402InvalidSignature, X402MerchantNotActive
```

---

## 2. Server: x402 Middleware — Upto Flow

### Route Configuration
```typescript
interface X402UptoRouteConfig {
  path: string;
  method: string;
  maxPrice: string;           // "$0.10" (cap)
  payTo: `0x${string}`;
  network: "eip155:84532";
  asset?: `0x${string}`;
  description?: string;
  mimeType?: string;
  scheme: "upto";
  meter: (req, res, result) => number; // Returns actual usage units
}
```

### Flow
```
1. Client → Server: Request (no X-Payment)
2. Server → Client: 402 with scheme="upto", maxPrice="$0.10"
3. Client → Server: Retry with X-Payment (authorizes maxAmount)
4. Server: Verify signature off-chain
5. Server: Run actual handler, capture result
6. Server: meter(req, res, result) → actualUsage (e.g., 5000 USDC units)
7. Server: Call settleX402Upto(paymentId, ..., maxAmount, actualUsage, ...)
8. Contract: Pulls maxAmount, refunds (max - actual), takes fee on actual
9. Server: Returns 200 + X-Payment-Response (with actualAmount)
```

### X-Payment-Response (Upto)
```json
{
  "success": true,
  "transaction": "0x...",
  "network": "eip155:84532",
  "payer": "0x...",
  "maxAmount": "100000",
  "actualAmount": "50000",
  "asset": "0x036CbD53842c5426634e7929541eC2318f3dCF7e"
}
```

---

## 3. Metering Examples

| API Type | Meter Function |
|----------|----------------|
| Token-based LLM | `result.usage.total_tokens * pricePerToken` |
| Compute time | `result.durationMs * pricePerMs` |
| Data transferred | `result.bytes * pricePerByte` |
| Fixed per call | Always returns same value (degenerates to exact) |

---

## 4. Test Matrix

| Test | Description |
|------|-------------|
| `settleX402Upto_HappyPath` | Valid sig, actual < max, refund works |
| `settleX402Upto_ExactMax` | actual == max, no refund |
| `settleX402Upto_ExceedsMax` | actual > max → reverts |
| `settleX402Upto_ReplayAttack` | Same paymentId twice → reverts |
| `settleX402Upto_Expired` | Deadline passed → reverts |
| `settleX402Upto_InvalidSig` | Wrong signer → reverts |
| `settleX402Upto_InactiveMerchant` | payTo not onboarded → reverts |
| `settleX402Upto_FeeOnActual` | Fee calculated on actualAmount, not max |
| `settleX402Upto_RefundToPayer` | Excess returned to payer |
| `settleX402Upto_EventEmitted` | X402UptoSettled with correct params |
| `Middleware_UptoFlow` | 402 → sign → handler runs → settle actual → 200 |

---

## 5. Acceptance Criteria

- [ ] `forge build && forge test` passes (all new + existing tests)
- [ ] `settleX402Upto` pulls max, refunds excess, fees on actual
- [ ] Replay attack blocked
- [ ] Actual > max reverts
- [ ] Fee calculated on actualAmount (not maxAmount)
- [ ] Event emitted and indexable
- [ ] Lesson file written, quiz passed, ledger ticked (P1-10 "upto" ✅)