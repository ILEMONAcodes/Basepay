# SPEC S10: x402 Fixed-Price API Payments (P1-10)

## Overview
Implement the **x402 "exact" scheme** for fixed-price API calls on Base Sepolia.
- Server returns `402 Payment Required` with payment requirements
- Client signs EIP-3009 authorization, retries with `X-Payment` header
- Server verifies signature, settles via `PaymentEscrow.settleX402Exact()`, returns `200`

---

## 1. Smart Contract: PaymentEscrow.sol Extensions

### New Function
```solidity
function settleX402Exact(
    bytes32 paymentId,
    address payer,
    address payTo,
    uint256 amount,
    uint256 deadline,
    bytes memory authorization,
    bytes memory builderCode
) external returns (bool);
```

### Parameters
| Param | Source | Notes |
|-------|--------|-------|
| `paymentId` | `keccak256(abi.encode(payer, payTo, amount, deadline, nonce))` | Unique per request; prevents replay |
| `payer` | From EIP-3009 `from` field | Must match signature |
| `payTo` | Merchant address (from route config) | Must be onboarded merchant |
| `amount` | Dollar price → USDC units (6 decimals) | Protocol fee taken on top |
| `deadline` | Unix timestamp | Must be > block.timestamp |
| `authorization` | Full EIP-3009 `TransferWithAuthorization` struct | `(from, to, value, validAfter, validBefore, nonce, v, r, s)` |
| `builderCode` | Optional attribution bytes | Pass through to event, used in S13 |

### Behavior
1. **Replay check**: `require(!usedPaymentIds[paymentId], "Already used")`
2. **Deadline check**: `require(deadline > block.timestamp, "Expired")`
3. **Merchant check**: `require(merchantRegistry.isActiveMerchant(payTo), "Not merchant")`
4. **Signature verification**: Reconstruct EIP-3009 digest, `ecrecover` → must match `payer`
5. **Transfer**: `IERC20(USDC).transferFrom(payer, address(this), amount)` via `SafeERC20`
6. **Fee**: `fee = amount * protocolFeeBps / 10000`; `net = amount - fee`
7. **Accounting**:
   - `escrowedAmounts[paymentId] = amount`
   - `capturedAmounts[paymentId] = net` (immediate capture for fixed-price)
   - `heldForMerchant[payTo] += net`
   - `protocolFeesCollected += fee`
8. **Emit**: `X402Settled(paymentId, payer, payTo, amount, fee, net, builderCode)`
9. **Mark used**: `usedPaymentIds[paymentId] = true`
10. **Return**: `true`

### Events
```solidity
event X402Settled(
    bytes32 indexed paymentId,
    address indexed payer,
    address indexed payTo,
    uint256 amount,
    uint256 fee,
    uint256 net,
    bytes builderCode
);
```

### Custom Errors
```solidity
error X402AlreadyUsed(bytes32 paymentId);
error X402Expired(uint256 deadline);
error X402InvalidSignature();
error X402MerchantNotActive(address payTo);
error X402TransferFailed();
```

---

## 2. Server: x402 Middleware (Node.js/TypeScript)

### Location
`x402-server/` — standalone package, not part of Next.js yet.

### Route Configuration
```typescript
interface X402RouteConfig {
  path: string;
  method: string;
  price: string;           // "$0.01"
  payTo: `0x${string}`;    // Merchant address
  network: "eip155:84532";
  asset?: `0x${string}`;   // Default: Base Sepolia USDC
  description?: string;
  mimeType?: string;
  scheme: "exact";
}
```

### 402 Response (Payment Required)
```json
{
  "error": "Payment Required",
  "accepts": [{
    "scheme": "exact",
    "price": "$0.01",
    "network": "eip155:84532",
    "payTo": "0x...",
    "asset": "0x036CbD53842c5426634e7929541eC2318f3dCF7e",
    "description": "Market Report API",
    "mimeType": "application/json"
  }]
}
```

### X-Payment Header (Client → Server)
Base64-encoded EIP-3009 authorization:
```
X-Payment: <base64(abi.encode(authorization))>
```

### Verification & Settlement Flow
```typescript
async function handleX402Request(req, res, next) {
  const config = routeConfigs[req.path]?.[req.method];
  if (!config) return next(); // Not an x402 route

  // 1. Check for X-Payment header
  const paymentHeader = req.headers["x-payment"];
  if (!paymentHeader) {
    return res.status(402).json(paymentRequirementsResponse(config));
  }

  // 2. Decode & verify signature (off-chain first, then on-chain)
  const auth = decodeAuthorization(paymentHeader);
  const paymentId = computePaymentId(auth);

  // 3. Call contract: settleX402Exact(...)
  const tx = await paymentEscrow.settleX402Exact(
    paymentId,
    auth.from,
    config.payTo,
    auth.value,
    auth.validBefore,
    paymentHeader, // raw authorization bytes
    config.builderCode || "0x"
  );

  // 4. Wait for confirmation (1 block on Anvil, 12 on Sepolia)
  await tx.wait();

  // 5. Return 200 with settlement response
  res.setHeader("X-Payment-Response", encodeSettlementResponse(tx));
  next(); // Continue to actual handler
}
```

### Settlement Response Header (X-Payment-Response)
```json
{
  "success": true,
  "transaction": "0x...",
  "network": "eip155:84532",
  "payer": "0x...",
  "amount": "10000",
  "asset": "0x036CbD53842c5426634e7929541eC2318f3dCF7e"
}
```

---

## 3. Client: x402 Fetch Wrapper (for testing)

### Location
`x402-client/` — used in tests and S11/S12.

### Usage
```typescript
const client = new X402Client(wallet)
  .registerScheme("exact", new ExactEVMScheme(wallet));

const response = await client.fetch("/api/report", {
  method: "GET",
  // Automatically handles 402 → sign → retry
});
```

---

## 4. Price Conversion (Dollar → USDC Units)

```typescript
// Fixed for testnet: $1 = 1 USDC = 1_000_000 base units (6 decimals)
function priceToUSDCUnits(price: string): bigint {
  const dollars = parseFloat(price.replace("$", ""));
  return BigInt(Math.round(dollars * 1_000_000));
}
```

---

## 5. Test Matrix

| Test | Description |
|------|-------------|
| `settleX402Exact_HappyPath` | Valid signature, active merchant, correct amount |
| `settleX402Exact_ReplayAttack` | Same paymentId twice → reverts |
| `settleX402Exact_Expired` | Deadline < block.timestamp → reverts |
| `settleX402Exact_InvalidSig` | Wrong signer → reverts |
| `settleX402Exact_InactiveMerchant` | payTo not onboarded → reverts |
| `settleX402Exact_FeeCalculation` | Protocol fee bps correct |
| `settleX402Exact_EventEmitted` | X402Settled with correct params |
| `settleX402Exact_BuilderCode` | Optional builderCode passed through |
| `Middleware_Returns402` | No header → 402 with requirements |
| `Middleware_VerifiesAndSettles` | Valid header → 200 + X-Payment-Response |
| `Middleware_Idempotent` | Same paymentId can't settle twice |
| `Client_AutoRetries` | 402 → sign → retry → 200 |

---

## 6. Integration Points

| Component | Integration |
|-----------|-------------|
| `PaymentEscrow` | New function + event + error |
| `MerchantRegistry` | `isActiveMerchant(payTo)` check |
| `Indexer` | New `X402Settled` event → `x402_settlements` table (S11) |
| `Reconciliation` | Include x402 settlements in daily report |

---

## 7. Out of Scope for S10

- Usage-based (`upto` scheme) → S11
- Batch settlement (`batch-settlement` scheme) → S11
- Buyer agent with spend limits → S12
- Production facilitator (CDP/self-hosted) → we self-facilitate
- Next.js dashboard integration → S14

---

## 8. Dependencies

| Package | Version | Purpose |
|---------|---------|---------|
| `viem` | ^2.21 | EIP-3009 encoding, ecrecover, RPC |
| `express` | ^4.18 | Middleware framework |
| `@openzeppelin/contracts` | ^5.0 | SafeERC20, Ownable, ReentrancyGuard |

---

## 9. Acceptance Criteria

- [ ] `forge build && forge test` passes (all new + existing tests)
- [ ] x402 middleware returns 402 for unpaid requests
- [ ] Valid `X-Payment` header → contract settlement → 200 response
- [ ] Replay attack blocked (same paymentId rejected)
- [ ] Protocol fee deducted correctly
- [ ] Event emitted and indexable
- [ ] Lesson file written, quiz passed, ledger ticked