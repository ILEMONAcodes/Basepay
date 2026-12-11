# LESSON S7: Spend Permissions (Recurring Charges)

## What We Built

**Spend Permissions** let a payer (buyer) pre-authorize recurring charges from a merchant, with:
- **Per-period allowance**: max amount that can be charged each period (e.g., $100/month)
- **Period length**: how often charges can happen (e.g., 30 days)
- **Start/end timestamps**: when the permission is active
- **EIP-712 signatures**: each charge requires a signed authorization from the payer
- **On-chain tracking**: contract tracks `chargedThisPeriod` and `lastChargeTimestamp` to enforce per-period limits

This is **not** ERC-20 approval (which is infinite or one-time). It's a **wallet-based permission** (EIP-7702 style) where the payer signs each charge, and the contract verifies the signature + enforces period limits.

---

## Key Concepts

### 1. SpendPermission Struct
```solidity
struct SpendPermission {
    address account;      // payer (who signs)
    address spender;      // this contract (PaymentEscrow)
    address token;        // USDC
    uint160 allowance;    // max per period (e.g., 100_000_000 = 100 USDC)
    uint48 period;        // period length in seconds (e.g., 30 days)
    uint48 start;         // start timestamp (>= block.timestamp)
    uint48 end;           // end timestamp (> start, duration >= period)
    uint256 salt;         // unique nonce for permissionId
    bytes extraData;      // future extensibility
}
```

**PermissionId** = `keccak256(abi.encode(account, spender, token, allowance, period, start, end, salt))`

---

### 2. Period Math
```
periodStart = start + ((block.timestamp - start) / period) * period
```
- Integer division rounds down → finds the **start of the current period**
- When `block.timestamp` crosses into a new period, `periodStart` increases
- Contract resets `chargedThisPeriod = 0` when `lastChargeTimestamp < periodStart`

**Example**: start = day 0, period = 30 days
- Day 0-29: periodStart = 0
- Day 30: periodStart = 30 days
- Day 60: periodStart = 60 days

---

### 3. EIP-712 Charge Signature
Each charge requires a signature over:
```solidity
struct Charge {
    bytes32 permissionId;
    address receiver;
    uint256 amount;
    uint256 periodStart;
}
```

**Domain separator** (immutable, set in constructor):
```
EIP712Domain("BasePay SpendPermission", "1", 84532, address(this))
```

**Why EIP-712?**
- Structured data signing (human-readable in wallets)
- Replay protection via `permissionId` + `periodStart` in the hash
- Standard wallet support (MetaMask, Coinbase Wallet, etc.)

---

### 4. Charge Flow (`chargeOnSpendPermission`)
```
1. Load permission from storage
2. Validate: exists, not revoked, not expired, in period
3. Calculate periodStart
4. If new period (lastChargeTimestamp < periodStart): reset chargedThisPeriod
5. Check: chargedThisPeriod + amount <= allowance
6. Verify EIP-712 signature (ecrecover → must match perm.account)
7. Update state: chargedThisPeriod += amount
8. Transfer: USDC from payer → escrow → feeReceiver (fee%) + receiver (remainder)
9. Emit SpendPermissionCharged event
```

---

### 5. State Mappings
```solidity
mapping(bytes32 => SpendPermission) spendPermissions;
mapping(bytes32 => uint256) chargedThisPeriod;
mapping(bytes32 => uint256) lastChargeTimestamp;
mapping(bytes32 => bool) revoked;
```

---

## Security Decisions

| Decision | Rationale |
|---|---|
| `nonReentrant` on charge | Sends USDC out — reentrancy guard |
| CEI pattern | State updated **before** `safeTransferFrom` |
| `onlySpender` (payer or owner) for create/revoke | Self-custody: payer controls their permission; owner can manage custodial |
| `start >= block.timestamp` | Prevents creating permissions that are already "started" in the past |
| `end - start >= period` | Ensures at least one full period fits |
| `chargedThisPeriod` reset on new period | Core invariant: per-period allowance |
| Signature covers `permissionId`, `receiver`, `amount`, `periodStart` | Binds charge to specific period, prevents replay across periods |

---

## Gas Optimizations

- `DOMAIN_SEPARATOR` and `CHARGE_TYPEHASH` are **immutable/constant** (computed once)
- `permissionId` is computed from all params — no separate storage for "id"
- `uint48` for timestamps (fits until year 8921551, saves storage slots)
- `uint160` for allowance (fits 100M USDC with 6 decimals, saves slot)

---

## Test Coverage (16 tests)

| Test | What It Proves |
|---|---|
| `testCreateSpendPermission_Success` | Happy path: permission created, tracking initialized |
| `testCreateSpendPermission_OwnerCanCreateForOther` | Owner can create custodial permission |
| `testCreateSpendPermission_Revert_ZeroAllowance` | allowance > 0 required |
| `testCreateSpendPermission_Revert_ZeroPeriod` | period > 0 required |
| `testCreateSpendPermission_Revert_PastStart` | start >= now |
| `testCreateSpendPermission_Revert_EndBeforeStart` | end > start |
| `testCreateSpendPermission_Revert_DurationTooShort` | duration >= period |
| `testCreateSpendPermission_Revert_StrangerCannotCreate` | Only payer or owner |
| `testCreateSpendPermission_Revert_DuplicateSalt` | Same params = same permissionId |
| `testChargeOnSpendPermission_Success` | Charge within allowance, fee distributed |
| `testChargeOnSpendPermission_MultipleChargesSamePeriod` | Cumulative tracking within period |
| `testChargeOnSpendPermission_NewPeriodResetsAllowance` | Period boundary resets chargedThisPeriod |
| `testChargeOnSpendPermission_Revert_Expired` | block.timestamp >= end → revert |
| `testChargeOnSpendPermission_Revert_NotStarted` | block.timestamp < start → revert |
| `testChargeOnSpendPermission_Revert_ExceedsAllowance` | Single charge > allowance |
| `testChargeOnSpendPermission_Revert_ExceedsPeriodAllowance_Cumulative` | Sum of charges > allowance |
| `testChargeOnSpendPermission_Revert_InvalidSignature` | Wrong signer |
| `testChargeOnSpendPermission_Revert_WrongSigner` | Malformed signature (wrong permissionId) |
| `testChargeOnSpendPermission_Revert_ZeroAmount` | amount > 0 |
| `testChargeOnSpendPermission_Revert_ZeroReceiver` | receiver != address(0) |
| `testChargeOnSpendPermission_Fuzz_PeriodMath` | Period boundary calculations |
| `testRevokeSpendPermission_Success_ByOwner` | Owner can revoke |
| `testRevokeSpendPermission_Success_ByPayer` | Payer can self-revoke |
| `testRevokeSpendPermission_Revert_AlreadyRevoked` | Idempotent revoke |
| `testRevokeSpendPermission_Revert_NotFound` | Unknown permission |
| `testRevokeSpendPermission_Revert_StrangerCannotRevoke` | Only payer or owner |
| `testSpendPermission_FullLifecycle_Period1And2` | Multi-period charges across periods |
| `testSpendPermission_FullLifecycle_Period3AndRevoke` | Full lifecycle with revoke |

---

## Checkpoint Quiz

Answer from memory (no looking at code):

1. **What struct fields are included in the EIP-712 Charge signature?**
   - A) permissionId, receiver, amount
   - B) permissionId, receiver, amount, periodStart
   - C) permissionId, account, receiver, amount, periodStart
   - D) receiver, amount, periodStart, feeBps

2. **How does the contract know when a new period has started?**
   - A) It stores the period number and increments it
   - B) It compares `lastChargeTimestamp < periodStart` where `periodStart = start + ((now - start) / period) * period`
   - C) It uses a separate `periodNumber` mapping
   - D) It checks `block.timestamp % period == 0`

3. **What happens if a payer tries to charge twice in the same period, exceeding the allowance?**
   - A) Second charge succeeds (allowance is per-charge)
   - B) Second charge reverts `ExceedsPeriodAllowance`
   - C) Second charge succeeds but only charges remaining allowance
   - D) Second charge is queued for next period

4. **Who can call `createSpendPermission`?**
   - A) Anyone
   - B) Only the contract owner
   - C) The payer (`account`) or the contract owner
   - D) Only the `receiver` (merchant)

5. **Why does `chargeOnSpendPermission` use `safeTransferFrom` instead of `safeTransfer`?**
   - A) `safeTransfer` doesn't exist for USDC
   - B) Funds come from the **payer's wallet** (not the contract's balance)
   - C) It's cheaper gas
   - D) `safeTransfer` requires approval which we don't have

6. **What prevents a signature from being replayed in a different period?**
   - A) The `periodStart` is included in the signed struct hash
   - B) The contract stores used nonces
   - C) The signature expires after 1 hour
   - D) The `permissionId` changes each period

7. **What is the purpose of `salt` in `createSpendPermission`?**
   - A) To encrypt the permission
   - B) To allow multiple permissions with the same params (different salt = different permissionId)
   - C) To add randomness to the allowance
   - D) It's the private key for signing

---

## Answers

1. **B** — `Charge(permissionId, receiver, amount, periodStart)`
2. **B** — Period start calculated from `start + ((now - start) / period) * period`; reset when `lastChargeTimestamp < periodStart`
3. **B** — `chargedThisPeriod + amount > allowance` reverts `ExceedsPeriodAllowance`
4. **C** — `msg.sender == account || msg.sender == owner()`
5. **B** — Pulls USDC from payer (`perm.account`) to escrow, then distributes
6. **A** — `periodStart` in the hash binds signature to that specific period
7. **B** — Different salt → different permissionId → multiple permissions with same params