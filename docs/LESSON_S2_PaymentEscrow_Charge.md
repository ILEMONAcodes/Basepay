# S2 Lesson: PaymentEscrow.charge with ERC-3009 Authorization

## What We Built

`PaymentEscrow.sol` — a contract that accepts **off-chain ERC-3009 signatures** and immediately settles USDC payments to merchants, taking a platform fee.

### Key Files
- `src/PaymentEscrow.sol` — main contract with `charge()` function
- `test/PaymentEscrow.t.sol` — 20 tests covering happy paths, reverts, events, admin

---

## Core Concepts

### 1. ERC-3009: Off-Chain Authorization

**What it is**: A standard (EIP-3009) for "Transfer With Authorization" — payer signs a message off-chain, operator submits it on-chain, collector contract verifies signature and pulls tokens.

**Why it matters for BasePay**:
- No `approve()` + `transferFrom()` flow (2 transactions, gas for payer)
- Payer signs once off-chain → operator calls `charge()` → done in 1 tx
- Better UX for merchants: "Pay with USDC" = sign message, not approve token

**Flow**:
```
Payer (off-chain)                    Operator (on-chain)
    │                                     │
    │  Signs PaymentInfo (EIP-712)        │
    │ ──────────────────────────────────► │
    │                                     │ Calls charge(info, collector, auth)
    │                                     │ ─────────────────────────────────►
    │                                     │        Collector.verify() + pull tokens
    │                                     │ ◄─────────────────────────────────
    │                                     │
    ▼                                     ▼
```

### 2. The Collector Pattern

**Why separate interface (`IERC3009Collector`)**:
- Swap collectors without changing core logic
- Could use: ERC-3009 (signatures), Permit2 (Uniswap), PreApproval (Coinbase), custom
- Core `PaymentEscrow` doesn't care *how* tokens are pulled, only *that* they are

```solidity
interface IERC3009Collector {
    function collect(
        address token,
        address from,
        address to,
        uint256 amount,
        bytes calldata auth
    ) external returns (uint256);
}
```

### 3. PaymentInfo Struct

```solidity
struct PaymentInfo {
    address receiver;      // Merchant receiving funds (minus fee)
    uint256 amount;        // Total amount including fee
    uint256 maxFeeBps;     // Max fee payer allows (bps)
    uint256 expiry;        // Deadline (timestamp)
    uint256 nonce;         // Unique per payment (replay protection)
    address payer;         // Who pays (for signature verification)
}
```

**Why each field**:
| Field | Purpose |
|-------|---------|
| `receiver` | Where money goes (merchant) |
| `amount` | Gross amount; fee calculated on top |
| `maxFeeBps` | Payer protection: "I won't pay more than X% fee" |
| `expiry` | Signature expires; prevents stale payments |
| `nonce` | Unique per signature; prevents replay |
| `payer` | Who signed; verified by collector |

### 4. Checks-Effects-Interactions (CEI)

**The Pattern**: Validate → Update State → External Calls

```solidity
function charge(...) external nonReentrant {
    // 1. CHECKS (validations)
    if (info.amount == 0) revert ZeroAmount();
    if (block.timestamp > info.expiry) revert PaymentExpired();
    if (info.maxFeeBps < feeBps) revert InvalidFeeBps();
    bytes32 paymentId = hashPaymentInfo(info);
    if (usedPaymentIds[paymentId]) revert PaymentAlreadyUsed(paymentId);

    // 2. EFFECTS (state changes)
    usedPaymentIds[paymentId] = true;  // MARK USED FIRST!

    // 3. INTERACTIONS (external calls)
    uint256 collected = collector.collect(...);
    usdc.safeTransfer(feeReceiver, feeAmount);
    usdc.safeTransfer(info.receiver, receiverAmount);
}
```

**Why CEI prevents reentrancy**:
- If we transferred first, malicious receiver could call back into `charge()`
- `usedPaymentIds` would still be `false` → double spend!
- Marking `usedPaymentIds[paymentId] = true` BEFORE transfers blocks reentry

**Plus**: `nonReentrant` modifier from `ReentrancyGuard` adds second layer.

### 5. Fee Math (Basis Points)

```solidity
// MATH: fee = amount * feeBps / 10000 (integer division, rounds down)
uint256 feeAmount = (info.amount * feeBps) / 10_000;
uint256 receiverAmount = info.amount - feeAmount;
```

**Key points**:
- `10_000` = 100% (100 bps = 1%)
- Integer division rounds **down** (favors platform slightly)
- `feeBps` is mutable via `setFeeBps()` (admin only)
- Payer sets `maxFeeBps` in `PaymentInfo` — contract enforces `maxFeeBps >= feeBps`

### 6. Replay Protection

```solidity
bytes32 paymentId = hashPaymentInfo(info);
if (usedPaymentIds[paymentId]) revert PaymentAlreadyUsed(paymentId);
usedPaymentIds[paymentId] = true;
```

- `paymentId = keccak256(abi.encode(...))` — deterministic hash of all payment fields
- Changing ANY field (nonce, amount, receiver, etc.) = new paymentId
- Mapping lookup = O(1) gas

### 7. Custom Errors (Not Strings)

```solidity
error ZeroAmount();
error PaymentExpired();
error PaymentAlreadyUsed(bytes32 paymentId);
error InvalidFeeBps();
error InvalidCollector();
error AmountExceedsMax();
```

**Why custom errors**:
- Cheaper: 4 bytes vs full string in calldata
- Easier to test: `vm.expectRevert(Error.selector)`
- Include data: `PaymentAlreadyUsed(paymentId)` tells you *which* payment

---

## Testing Patterns Used

### Mock Collector
```solidity
contract MockERC3009Collector is IERC3009Collector {
    // Records what was called
    address public lastToken;
    address public lastFrom;
    // ...
    
    // Mints to escrow (mimics signature-based pull)
    function collect(...) external returns (uint256) {
        MockUSDC(token).mint(to, amount);
        return returnAmount;
    }
}
```

**Why mint instead of transferFrom**:
- Real ERC-3009 uses **signature auth**, not ERC20 allowance
- `safeTransferFrom` would need approval setup → complex tests
- Minting directly to escrow = same net effect, simpler test

### Mock USDC
```solidity
contract MockUSDC is ERC20 {
    constructor() ERC20("USD Coin", "USDC") {
        _mint(msg.sender, 1_000_000_000_000);
    }
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
```

**Why not `deal()` on real USDC address**:
- `deal()` only works if contract code exists at address
- Local Anvil has no USDC deployed at `0x036CbD...`
- Fork tests (later) will use real USDC via RPC

### Event Testing
```solidity
vm.expectEmit(true, true, true, true);  // match all indexed args
emit PaymentEscrow.PaymentCharged(paymentId, payer, receiver, amount, feeAmount, collector);
escrow.charge(...);
```

### Revert Testing
```solidity
vm.expectRevert(PaymentEscrow.ZeroAmount.selector);
vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.PaymentAlreadyUsed.selector, paymentId));
```

---

## Security Checklist

| Check | Status | Notes |
|-------|--------|-------|
| Reentrancy guard | ✅ | `nonReentrant` + CEI |
| Replay protection | ✅ | `usedPaymentIds` mapping |
| Signature verification | ✅ | Delegated to collector |
| Expiry enforcement | ✅ | `block.timestamp > info.expiry` |
| Fee bounds | ✅ | `maxFeeBps >= feeBps` checked |
| Zero address checks | ✅ | `receiver`, `payer`, `collector` |
| Amount validation | ✅ | `collected == info.amount` |
| Integer overflow | ✅ | Solidity 0.8.24 built-in |
| Access control | ✅ | Admin functions `onlyOwner` |

---

## Quiz: Prove You Understand

1. **Why does `charge()` mark `usedPaymentIds[paymentId] = true` BEFORE calling `collector.collect()`?**
   - A) Gas optimization
   - B) Prevents reentrancy double-spend if collector calls back
   - C) Required by ERC-3009 spec
   - D) Event emission order

2. **What happens if `mockCollector.setReturnAmount(500_000)` but `info.amount = 1_000_000`?**
   - A) Charge succeeds, receiver gets 500k
   - B) Charge reverts `AmountExceedsMax`
   - C) Charge succeeds, fee receiver gets 500k
   - D) Silent failure

3. **Why use `keccak256(abi.encode(...))` for `paymentId` instead of just `info.nonce`?**
   - A) Nonce alone could collide across different payers
   - B) Nonce is not unique
   - C) Gas optimization
   - D) abi.encode is required by EIP-3009

4. **The contract checks `info.maxFeeBps < feeBps` and reverts. Why does payer set `maxFeeBps` if platform controls `feeBps`?**
   - A) Payer can override platform fee
   - B) Payer sets maximum they're willing to pay; platform can charge less
   - C) It's a legacy field
   - D) Platform must charge exactly `maxFeeBps`

5. **Why does `MockERC3009Collector.collect()` mint tokens instead of `safeTransferFrom`?**
   - A) Minting is cheaper gas
   - B) Real ERC-3009 uses signatures, not allowances; mint mimics the net effect
   - C) `safeTransferFrom` doesn't work in tests
   - D) MockUSDC doesn't implement allowance

---

## Answers

1. **B** — CEI: if we transferred first, a malicious receiver (or collector) could re-enter `charge()` before `usedPaymentIds` is set, causing double-spend.

2. **B** — Contract checks `collected == info.amount` and reverts `AmountExceedsMax` if mismatch.

3. **A** — `paymentId` must be unique across ALL fields. Two different payers could use same nonce; different amounts/receivers would collide if only nonce used.

4. **B** — `maxFeeBps` is payer's ceiling. Platform can charge less (e.g., promo = 0.5%, payer allowed 1%). Prevents surprise fee hikes.

5. **B** — ERC-3009 authorization is a **signature**, not an ERC20 approval. The collector verifies the sig and pulls tokens. Minting in mock = same result without approval complexity.

---

## Next: S3 — Authorize/Capture/Void/Expiry

Extend the state machine:
- `NONE` → `AUTHORIZED` (funds locked) → `CAPTURED` / `VOIDED` / `EXPIRED`
- Add `escrowedAmounts`, `capturedAmounts` mappings
- Implement `authorize()`, `capture()`, `void()`, `expire()` functions