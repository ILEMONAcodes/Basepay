# Spec S7: Recurring Charges / Spend Permissions (P1-07)

## Goal
Add spend permission support for recurring/scheduled charges (subscriptions). Merchant creates a spend permission for a payer; then charges on schedule up to max amount per period.

## References
- Base docs: https://docs.base.org/build-on-base/accept-payments/charge-on-a-schedule
- Commerce Payments Protocol: SpendPermissionPaymentCollector + SpendPermissionManager
- EIP-7702 style wallet-based permissions

## State Machine Additions
```
NONE -> SPEND_PERMISSION_CREATED -> (repeated) CHARGE_ON_PERMISSION -> EXPIRED/REVOKED
```
Spend permission is a new parallel track to the authorize/capture state machine.

## New Storage
```solidity
struct SpendPermission {
    address account;      // payer (wallet that approves)
    address spender;      // this contract (collector)
    address token;        // USDC
    uint160 allowance;    // max amount per period (e.g., 100 USDC/month)
    uint48 period;        // period length in seconds (e.g., 30 days = 2592000)
    uint48 start;         // start timestamp
    uint48 end;           // expiry timestamp
    uint256 salt;         // unique per permission (prevents replay)
    bytes extraData;      // future extensibility
}

mapping(bytes32 permissionId => SpendPermission) public spendPermissions;
mapping(bytes32 permissionId => uint256) public lastChargeTimestamp; // per-period tracking
mapping(bytes32 permissionId => uint256) public chargedThisPeriod;   // amount charged in current period
mapping(bytes32 permissionId => bool) public revoked;
```

`permissionId = keccak256(abi.encode(account, spender, token, allowance, period, start, end, salt))`

## New Events
```solidity
event SpendPermissionCreated(
    bytes32 indexed permissionId,
    address indexed account,
    address indexed spender,
    address token,
    uint160 allowance,
    uint48 period,
    uint48 start,
    uint48 end
);

event SpendPermissionCharged(
    bytes32 indexed permissionId,
    address indexed payer,
    address indexed receiver,
    uint256 amount,
    uint256 periodStart
);

event SpendPermissionRevoked(
    bytes32 indexed permissionId,
    address indexed revoker
);
```

## New Errors
```solidity
error InvalidAllowance();
error InvalidPeriod();
error InvalidExpiry();
error PermissionNotFound();
error PermissionRevoked();
error PermissionExpired();
error NotInPeriod();
error ExceedsPeriodAllowance();
error InvalidReceiver();
error OnlySpender();
```

## New Functions

### `createSpendPermission()`
```solidity
function createSpendPermission(
    address account,      // payer wallet
    uint160 allowance,    // max per period (e.g., 100_000_000 = 100 USDC)
    uint48 period,        // seconds per period (e.g., 30 days = 2_592_000)
    uint48 start,         // start timestamp (>= block.timestamp)
    uint48 end,           // end timestamp (> start)
    uint256 salt          // unique nonce
) external returns (bytes32 permissionId);
```
- Validates: allowance > 0, period > 0, start >= now, end > start, end - start >= period
- Caller must be `account` (payer approves their own permission) OR owner (for custodial)
- Emits `SpendPermissionCreated`
- Returns `permissionId`

### `chargeOnSpendPermission()`
```solidity
function chargeOnSpendPermission(
    bytes32 permissionId,
    address receiver,     // merchant
    uint256 amount,       // amount this charge (≤ allowance)
    bytes calldata signature  // EIP-712 signature from payer approving this charge
) external nonReentrant;
```
- Validates: permission exists, not revoked, not expired (block.timestamp < end)
- Checks current period: `periodStart = start + ((block.timestamp - start) / period) * period`
- Checks `chargedThisPeriod[permissionId] + amount <= allowance`
- Verifies signature (EIP-712) over: permissionId, receiver, amount, periodStart
- Updates: `chargedThisPeriod[permissionId] += amount`, `lastChargeTimestamp = block.timestamp`
- Transfers `amount` from payer (via token.safeTransferFrom) to receiver
- Pays platform fee from amount (feeBps)
- Emits `SpendPermissionCharged`

### `revokeSpendPermission()`
```solidity
function revokeSpendPermission(bytes32 permissionId) external;
```
- Only `account` (payer) or `owner` can call
- Sets `revoked[permissionId] = true`
- Emits `SpendPermissionRevoked`

### Admin: `setSpendPermissionFeeBps()` (optional, reuse existing feeBps)

## EIP-712 Signature for Charges
```solidity
// Domain separator (chain ID + contract address)
bytes32 DOMAIN_SEPARATOR = keccak256(abi.encode(
    keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
    keccak256("BasePay SpendPermission"),
    keccak256("1"),
    84532,  // Base Sepolia chain ID
    address(this)
));

// Charge struct hash
bytes32 CHARGE_TYPEHASH = keccak256("Charge(bytes32 permissionId,address receiver,uint256 amount,uint256 periodStart)");

bytes32 structHash = keccak256(abi.encode(
    CHARGE_TYPEHASH,
    permissionId,
    receiver,
    amount,
    periodStart
));

bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
// Recover signer from signature, must match permission.account
```

## Gas Considerations
- Single charge: ~120k gas (transfer + signature verify + storage updates)
- Period tracking uses division (not iteration) — O(1)

## Tests Required
1. createSpendPermission: success, zero allowance, zero period, past start, end <= start, short duration, duplicate salt
2. chargeOnSpendPermission: success, permission not found, revoked, expired, not in period (before start), exceeds allowance, invalid signature, wrong signer, zero amount
3. revokeSpendPermission: by payer, by owner, not found, already revoked, by stranger
4. Fuzz: period math (charge at boundary, multiple charges sum to allowance)
5. Integration: create → multiple charges across periods → revoke

## Security Notes
- CEI: update chargedThisPeriod BEFORE transfer
- nonReentrant on chargeOnSpendPermission
- Signature verification prevents unauthorized charges
- Period tracking prevents double-charging in same period
- Only payer (or owner) can create/revoke — self-custody
- Platform fee taken from each charge (same as charge())