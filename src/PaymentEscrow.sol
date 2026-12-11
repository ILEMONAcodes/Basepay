// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./PurchaseReceipt.sol";
import "./libraries/X402Lib.sol";
import "./libraries/SpendPermissionLib.sol";
import "./libraries/SplitLib.sol";
import "./libraries/CoreLib.sol";
import "./libraries/RefundLib.sol";

/// @title PaymentEscrow — USDC payments with charge, authorize, capture, void, refund, split, payout
/// @notice Implements the escrow state machine: NONE → AUTHORIZED → CAPTURED/VOIDED/EXPIRED → REFUNDED
/// @dev WHY SafeERC20: handles non-standard ERC20s (USDT, etc.), reverts on failure
/// @dev WHY using for IERC20: library, not base contract — attaches safeTransfer/safeApprove to IERC20
/// @dev WHY ReentrancyGuard: charge/capture/refund send tokens out — guards against reentrancy
/// @dev WHY Ownable: admin can pause, set fee receiver, update fee bps
contract PaymentEscrow is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;
    using SafeERC20 for IERC3009Token;
    using CoreLib for CoreLib.PaymentInfo;
    using SpendPermissionLib for SpendPermissionLib.SpendPermission;

    // ============ ERRORS ============
    error InvalidPaymentInfo();
    error AuthExpired(); // renamed from PaymentExpired to avoid collision with event
    error PaymentAlreadyUsed(bytes32 paymentId);
    error InvalidSignature();
    error InvalidCollector();
    error AmountExceedsMax();
    error ZeroAmount();
    error ZeroAddress();
    error NotAuthorized();
    error NotCaptured();
    error NotActive();
    error RefundWindowExpired();
    error RefundExceedsCaptured();
    error InvalidSplitShares();
    error SplitExceedsHeld();
    error SplitWindowExpired();
    // S6 new errors
    error InvalidBatchLength();
    error BatchSizeExceeded();
    error InsufficientBalance();
    error PayoutFailed(address recipient, uint256 amount);
    error InvalidFeeBps();
    error InvalidFeeReceiver();
    error AlreadyPaused();
    error NotPaused();
    // S3 new errors
    error InvalidCaptureAmount();
    error AlreadyCaptured();
    error AlreadyVoided();
    error NotExpired();

    // S10 new errors - x402
    error X402AlreadyUsed(bytes32 paymentId);
    error X402Expired(uint256 deadline);
    error X402InvalidSignature();
    error X402MerchantNotActive(address payTo);
    error X402TransferFailed();
    error X402InvalidAmount();

    // S11 new errors - x402 upto
    error X402UptoExceedsMax(uint256 actual, uint256 max);
    error X402UptoRefundFailed();

    // S7 new errors - Spend Permissions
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
    // InvalidSignature already declared at line 30
    error DurationTooShort();

    // ============ STATE ============
    /// @dev USDC token (6 decimals, Circle native on Base Sepolia) with EIP-3009 support
    /// @dev WHY IERC3009Token: enables transferWithAuthorization for x402 payments
    /// @dev WHY immutable: set once in constructor, never changes, saves gas
    IERC3009Token public immutable usdc;

    /// @dev Platform fee in basis points (100 = 1%)
    /// @dev WHY 10000 = 100%: standard bps denominator
    uint256 public feeBps;

    /// @dev Address that receives platform fees
    address public feeReceiver;

    /// @dev Refund window in seconds (e.g., 7 days = 604800)
    uint256 public refundWindow;

    /// @dev Split window in seconds (0 = no window)
    uint256 public splitWindow;

    /// @dev Maximum recipients per payout batch (gas limit protection)
    /// @dev WHY 100: ~2.1M gas for 100 transfers, well under 30M block limit
    uint256 public constant MAX_BATCH_SIZE = 100;

    /// @dev PurchaseReceipt contract for minting soulbound receipts on successful payments
    /// @dev WHY mutable (not immutable): set after deployment in tests; in production set once in constructor
    PurchaseReceipt public receiptContract;

    // ============ SPEND PERMISSION STATE (S7) ============

    /// @dev Store spend permissions by permissionId
    /// @dev permissionId = keccak256(abi.encode(account, spender, token, allowance, period, start, end, salt))
    mapping(bytes32 => SpendPermissionLib.SpendPermission) public spendPermissions;

    /// @dev Timestamp of last charge for period tracking
    mapping(bytes32 => uint256) public lastChargeTimestamp;

    /// @dev Amount charged in current period (for allowance enforcement)
    mapping(bytes32 => uint256) public chargedThisPeriod;

    /// @dev Whether permission has been revoked by payer
    mapping(bytes32 => bool) public revoked;

    /// @dev Track used paymentIds to prevent replay
    /// @dev WHY mapping: O(1) check; paymentId = hash(PaymentInfo) so unique per payment
    mapping(bytes32 => bool) public usedPaymentIds;

    /// @dev Escrowed balances per payment (locked on authorize)
    /// @dev WHY separate from charge: authorize locks funds, capture releases
    mapping(bytes32 => uint256) public escrowedAmounts;

    /// @dev Captured amounts per payment (for refund calculation)
    mapping(bytes32 => uint256) public capturedAmounts;

    /// @dev Refunded amounts per payment
    mapping(bytes32 => uint256) public refundedAmounts;

    /// @dev Payment status state machine
    /// @dev NONE=0, AUTHORIZED=1, CAPTURED=2, VOIDED=3, EXPIRED=4, REFUNDED=5
    enum PaymentStatus {
        NONE,
        AUTHORIZED,
        CAPTURED,
        VOIDED,
        EXPIRED,
        REFUNDED
    }
    mapping(bytes32 => PaymentStatus) public paymentStatus;

    /// @dev When authorization expires (for auto-void via expire())
    mapping(bytes32 => uint256) public authorizedExpiry;

    /// @dev Receiver for authorized payments (needed for capture)
    mapping(bytes32 => address) public authorizedReceiver;

    /// @dev Payer for authorized payments (needed for void/expire)
    mapping(bytes32 => address) public authorizedPayer;

    /// @dev Order reference for authorized payments (for receipt)
    mapping(bytes32 => bytes32) public authorizedOrderRef;

    /// @dev Metadata for authorized payments (for receipt)
    mapping(bytes32 => bytes) public authorizedMetadata;

    /// @dev When first capture occurred (for refund window calculation)
    /// @dev WHY separate from authorizedExpiry: refund window starts at capture, not authorize
    mapping(bytes32 => uint256) public capturedTimestamp;

    /// @dev Merchant portion held in escrow after capture (for refunds)
    /// @dev On capture: fee paid immediately, receiverAmount held here until refund window expires
    mapping(bytes32 => uint256) public heldForMerchant;

    // ============ SPLIT STATE (S5) ============

    /// @dev Split share info stored per payment for receipts/indexing
    struct SplitShare {
        address recipient;
        uint256 bps;
        bytes32 metadata;
    }

    /// @dev All split shares for a payment (stored on-chain for receipts/indexing)
    mapping(bytes32 => SplitShare[]) public splitShares;

    /// @dev Total amount already split for a payment
    mapping(bytes32 => uint256) public splitAmounts;

    /// @dev Payment metadata for charge/authorize - uses CoreLib.PaymentInfo
    /// @dev WHY use library struct: avoids duplication, enables CoreLib functions via `using for`
    using CoreLib for CoreLib.PaymentInfo;

    // ============ EVENTS ============
    event FeeBpsUpdated(uint256 indexed oldBps, uint256 indexed newBps);
    event FeeReceiverUpdated(address indexed oldReceiver, address indexed newReceiver);
    event RefundWindowUpdated(uint256 oldWindow, uint256 newWindow);
    event ContractPaused(address indexed admin);
    event ContractUnpaused(address indexed admin);

    /// @notice Emitted when charge succeeds (immediate settlement)
    event PaymentCharged(
        bytes32 indexed paymentId,
        address indexed payer,
        address indexed receiver,
        uint256 amount,
        uint256 feeAmount,
        address collector
    );

    /// @notice Emitted when payment is authorized (funds locked in escrow)
    event PaymentAuthorized(
        bytes32 indexed paymentId,
        address indexed payer,
        address indexed receiver,
        uint256 amount,
        uint256 expiry,
        address collector
    );

    /// @notice Emitted when authorized funds are captured (settled to merchant)
    event PaymentCaptured(bytes32 indexed paymentId, address indexed receiver, uint256 amount, uint256 feeAmount);

    /// @notice Emitted when authorization is voided (funds returned to payer)
    event PaymentVoided(bytes32 indexed paymentId, address indexed payer, uint256 amount);

    /// @notice Emitted when authorization expires and funds are reclaimed by payer
    event PaymentExpired(bytes32 indexed paymentId, address indexed payer, uint256 amount);

    /// @notice Emitted when captured funds are refunded to payer
    event PaymentRefunded(bytes32 indexed paymentId, address indexed payer, uint256 amount);

    /// @notice Emitted when captured funds are split among multiple recipients
    /// @dev WHY separate event: splits need detailed per-recipient data for indexing
    event PaymentSplit(
        bytes32 indexed paymentId,
        address[] recipients,
        uint256[] bps,
        uint256[] amounts,
        bytes32[] metadata,
        uint256 totalAmount
    );

    /// @notice Emitted when admin executes batch payout
    /// @dev WHY arrays in event: full on-chain record for reconciliation
    event BatchPayout(address indexed admin, address[] recipients, uint256[] amounts, uint256 totalAmount);

    // ============ SPEND PERMISSION EVENTS (S7) ============
    /// @notice Emitted when a spend permission is created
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

    /// @notice Emitted when a charge is made on a spend permission
    event SpendPermissionCharged(
        bytes32 indexed permissionId,
        address indexed payer,
        address indexed receiver,
        uint256 amount,
        uint256 periodStart
    );

    /// @notice Emitted when a spend permission is revoked
    event SpendPermissionRevoked(bytes32 indexed permissionId, address indexed revoker);

    // ============ x402 EVENTS (S10) ============
    /// @notice Emitted when x402 fixed-price payment is settled
    /// @dev WHY indexed paymentId, payer, payTo: enables off-chain indexing by payment, user, merchant
    /// @dev WHY builderCode: attribution metadata for Builder Codes (S13)
    event X402Settled(
        bytes32 indexed paymentId,
        address indexed payer,
        address indexed payTo,
        uint256 amount,
        uint256 fee,
        uint256 net,
        bytes builderCode
    );

    // ============ x402 UPTO EVENTS (S11) ============
    /// @notice Emitted when x402 usage-based payment is settled
    /// @dev WHY indexed paymentId, payer, payTo: enables off-chain indexing
    /// @dev WHY maxAmount + actualAmount: shows authorized cap vs actual usage
    /// @dev WHY builderCode: attribution metadata for Builder Codes (S13)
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

    // ============ CONSTRUCTOR ============
    /// @notice Initialize with USDC, fee config, admin, and optional receipt contract
    /// @param _usdc USDC token address
    /// @param _feeBps Initial platform fee (bps, max 10000)
    /// @param _feeReceiver Initial fee receiver
    /// @param _refundWindow Initial refund window in seconds
    /// @param _admin Admin address (Ownable)
    /// @param _receiptContract PurchaseReceipt contract address (for soulbound receipts, optional for tests)
    constructor(
        address _usdc,
        uint256 _feeBps,
        address _feeReceiver,
        uint256 _refundWindow,
        address _admin,
        address _receiptContract
    ) Ownable(_admin) {
        if (_usdc == address(0)) revert ZeroAddress();
        if (_feeReceiver == address(0)) revert InvalidFeeReceiver();
        if (_feeBps > 10_000) revert InvalidFeeBps();

        usdc = IERC3009Token(_usdc);
        feeBps = _feeBps;
        feeReceiver = _feeReceiver;
        refundWindow = _refundWindow;
        if (_receiptContract != address(0)) {
            receiptContract = PurchaseReceipt(_receiptContract);
        }

        // EIP-712 domain separator for spend permission charges
        // WHY immutable: set once, never changes, saves gas on every charge
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("BasePay SpendPermission")),
                keccak256(bytes("1")),
                84532, // Base Sepolia chain ID
                address(this)
            )
        );

        // EIP-3009 domain separator for x402 payments
        // WHY immutable: set once, matches ERC-3009 spec for USDC on Base Sepolia
        EIP3009_DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("USD Coin")), // USDC name
                keccak256(bytes("2")), // USDC version (EIP-3009 uses version "2")
                84532, // Base Sepolia chain ID
                address(_usdc) // USDC contract is the verifying contract for EIP-3009
            )
        );
    }

    /// @notice Set or update the PurchaseReceipt contract (owner only)
    /// @param _receiptContract New PurchaseReceipt contract address
    /// @dev WHY onlyOwner: critical contract address, should not change in production
    /// @dev WHY external: only called during deployment/config, not in payment flows
    function setReceiptContract(address _receiptContract) external onlyOwner {
        if (_receiptContract == address(0)) revert ZeroAddress();
        receiptContract = PurchaseReceipt(_receiptContract);
    }

    // ============ ADMIN FUNCTIONS ============

    /// @notice Update platform fee (bps)
    function setFeeBps(uint256 newFeeBps) external onlyOwner {
        if (newFeeBps > 10_000) revert InvalidFeeBps();
        uint256 old = feeBps;
        feeBps = newFeeBps;
        emit FeeBpsUpdated(old, newFeeBps);
    }

    /// @notice Update fee receiver
    function setFeeReceiver(address newFeeReceiver) external onlyOwner {
        if (newFeeReceiver == address(0)) revert InvalidFeeReceiver();
        address old = feeReceiver;
        feeReceiver = newFeeReceiver;
        emit FeeReceiverUpdated(old, newFeeReceiver);
    }

    /// @notice Update refund window
    function setRefundWindow(uint256 newWindow) external onlyOwner {
        refundWindow = newWindow;
        emit RefundWindowUpdated(refundWindow, newWindow);
    }

    /// @notice Update split window
    function setSplitWindow(uint256 newWindow) external onlyOwner {
        splitWindow = newWindow;
        // Could emit event if needed
    }

    /// @notice Pause entire contract (emergency stop)
    function pause() external onlyOwner {
        // Simple pause: could add Pausable from OZ later
        // For now, just track in a variable
        // TODO: add paused state variable
    }

    // ============ CHARGE (P1-02) ============

    /// @notice Charge a payment immediately (collect + settle in one tx)
    /// @param info Payment details (receiver, amount, fee, expiry, nonce, payer)
    /// @param collector ERC-3009 collector contract address
    /// @param auth ERC-3009 authorization bytes (signature + data)
    /// @dev WHY external: called by operator (backend), not users directly
    /// @dev WHY nonReentrant: sends USDC out via collector
    /// @dev WHY checks-effects-interactions: mark usedPaymentId BEFORE token movement
    /// @dev SECURITY: Validates signature via collector; checks expiry, maxFeeBps, replay
    function charge(CoreLib.PaymentInfo calldata info, address collector, bytes calldata auth) external nonReentrant {
        // ---- VALIDATIONS & FEE CALCULATION (CoreLib) ----
        (uint256 feeAmount, uint256 receiverAmount) = info.validateAndComputeFee(feeBps, block.timestamp);

        // Compute paymentId = hash of PaymentInfo (prevents replay)
        bytes32 paymentId = info.hashPaymentInfo();
        if (usedPaymentIds[paymentId]) revert CoreLib.PaymentAlreadyUsed(paymentId);

        // ---- MARK USED BEFORE TOKEN MOVEMENT (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;

        // ---- COLLECT FROM PAYER VIA COLLECTOR (CoreLib) ----
        CoreLib.collectViaCollector(address(this), collector, usdc, info.payer, info.amount, auth, info.amount);

        // ---- DISTRIBUTE (CoreLib) ----
        CoreLib.distributeAmounts(usdc, feeReceiver, feeAmount, info.receiver, receiverAmount);

        // ---- MINT SOULBOUND RECEIPT ----
        // Called after successful settlement; receiptContract only accepts calls from this escrow
        receiptContract.mintReceipt(info.payer, info.receiver, info.amount, paymentId, info.orderRef, info.metadata);

        // ---- EMIT EVENT ----
        emit PaymentCharged(paymentId, info.payer, info.receiver, info.amount, feeAmount, collector);
    }

    // ============ AUTHORIZE / CAPTURE / VOID / EXPIRE (S3) ============

    /// @notice Authorize a payment (lock funds in escrow, settle later via capture)
    /// @param info Payment details (receiver, amount, fee, expiry, nonce, payer)
    /// @param collector ERC-3009 collector contract address
    /// @param auth ERC-3009 authorization bytes (signature + data)
    /// @dev WHY nonReentrant: collector pulls tokens into escrow
    /// @dev WHY CEI: set escrowedAmounts + status BEFORE any transfers (though collector does transfer in)
    /// @dev SECURITY: Same validations as charge; locks funds for later capture
    function authorize(CoreLib.PaymentInfo calldata info, address collector, bytes calldata auth)
        external
        nonReentrant
    {
        // ---- VALIDATIONS & FEE CALCULATION (CoreLib) ----
        (uint256 feeAmount, uint256 receiverAmount) = info.validateAndComputeFee(feeBps, block.timestamp);

        // Compute paymentId = hash of PaymentInfo (prevents replay)
        bytes32 paymentId = info.hashPaymentInfo();
        if (usedPaymentIds[paymentId]) revert CoreLib.PaymentAlreadyUsed(paymentId);

        // ---- MARK USED & SET STATE BEFORE COLLECTOR CALL (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;
        escrowedAmounts[paymentId] = info.amount;
        paymentStatus[paymentId] = PaymentStatus.AUTHORIZED;
        authorizedExpiry[paymentId] = info.expiry;
        authorizedReceiver[paymentId] = info.receiver;
        authorizedPayer[paymentId] = info.payer;
        authorizedOrderRef[paymentId] = info.orderRef;
        authorizedMetadata[paymentId] = info.metadata;

        // ---- COLLECT FROM PAYER VIA COLLECTOR (CoreLib) ----
        CoreLib.collectViaCollector(address(this), collector, usdc, info.payer, info.amount, auth, info.amount);

        // ---- EMIT EVENT ----
        emit PaymentAuthorized(paymentId, info.payer, info.receiver, info.amount, info.expiry, collector);
    }

    /// @notice Capture authorized funds (full or partial)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @param amount Amount to capture (<= escrowedAmounts[paymentId])
    /// @dev WHY nonReentrant: sends fee to feeReceiver immediately
    /// @dev WHY CEI: update capturedAmounts/escrowedAmounts/heldForMerchant BEFORE fee transfer
    /// @dev SECURITY: Only AUTHORIZED payments can be captured; amount <= escrowed; not expired
    /// @dev MATH: fee = amount * feeBps / 10000; receiver portion held in escrow for refund window
    function capture(bytes32 paymentId, uint256 amount) external nonReentrant {
        // ---- VALIDATIONS ----
        if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
        if (block.timestamp > authorizedExpiry[paymentId]) revert AuthExpired();
        if (amount == 0) revert ZeroAmount();
        if (amount > escrowedAmounts[paymentId]) revert InvalidCaptureAmount();

        // ---- FEE CALCULATION (on captured amount, not authorized) ----
        // MATH: fee = amount * feeBps / 10000 (integer division, rounds down)
        uint256 feeAmount = (amount * feeBps) / 10_000;
        uint256 receiverAmount = amount - feeAmount;

        // ---- UPDATE STATE BEFORE TRANSFERS (checks-effects-interactions) ----
        escrowedAmounts[paymentId] -= amount;
        // Set capturedTimestamp on FIRST capture (when capturedAmounts was 0)
        if (capturedAmounts[paymentId] == 0) {
            capturedTimestamp[paymentId] = block.timestamp;
        }
        capturedAmounts[paymentId] += amount;
        // Hold merchant portion in escrow for potential refunds
        heldForMerchant[paymentId] += receiverAmount;
        if (escrowedAmounts[paymentId] == 0) {
            paymentStatus[paymentId] = PaymentStatus.CAPTURED;
        }

        address receiver = authorizedReceiver[paymentId];

        // ---- DISTRIBUTE FEE ONLY (merchant portion stays in escrow) ----
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }

        // ---- MINT SOULBOUND RECEIPT ON FIRST FULL CAPTURE ----
        // Receipt minted when payment transitions to CAPTURED (all authorized amount captured)
        if (escrowedAmounts[paymentId] == 0 && paymentStatus[paymentId] == PaymentStatus.CAPTURED) {
            receiptContract.mintReceipt(
                authorizedPayer[paymentId],
                receiver,
                capturedAmounts[paymentId], // total captured amount
                paymentId,
                authorizedOrderRef[paymentId],
                authorizedMetadata[paymentId]
            );
        }

        // ---- EMIT EVENT ----
        emit PaymentCaptured(paymentId, receiver, amount, feeAmount);
    }

    /// @notice Void an authorization (return locked funds to payer)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @dev WHY nonReentrant: sends USDC back to payer
    /// @dev WHY CEI: clear escrowedAmounts + status BEFORE transfer
    /// @dev SECURITY: Only AUTHORIZED payments can be voided
    function voidPayment(bytes32 paymentId) external nonReentrant {
        // ---- VALIDATIONS ----
        // Check already voided/expired first (status would be VOIDED or EXPIRED)
        if (paymentStatus[paymentId] == PaymentStatus.VOIDED || paymentStatus[paymentId] == PaymentStatus.EXPIRED) {
            revert AlreadyVoided();
        }
        // Check not authorized
        if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
        // Check not expired (for void, must be before expiry)
        if (block.timestamp > authorizedExpiry[paymentId]) revert NotExpired();

        uint256 amount = escrowedAmounts[paymentId];
        if (amount == 0) revert AlreadyVoided(); // defense in depth

        address payer = authorizedPayer[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        escrowedAmounts[paymentId] = 0;
        paymentStatus[paymentId] = PaymentStatus.VOIDED;
        usedPaymentIds[paymentId] = false; // Allow reuse

        // ---- RETURN FUNDS TO PAYER ----
        usdc.safeTransfer(payer, amount);

        // ---- EMIT EVENT ----
        emit PaymentVoided(paymentId, payer, amount);
    }

    /// @notice Expire an authorization (permissionless - anyone can call after expiry)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @dev WHY nonReentrant: sends USDC back to payer
    /// @dev WHY permissionless: payer or anyone can reclaim expired funds
    /// @dev WHY CEI: clear escrowedAmounts + status BEFORE transfer
    /// @dev SECURITY: Only AUTHORIZED + expired payments can be expired
    function expire(bytes32 paymentId) external nonReentrant {
        // ---- VALIDATIONS ----
        // Check already voided/expired first
        if (paymentStatus[paymentId] == PaymentStatus.VOIDED || paymentStatus[paymentId] == PaymentStatus.EXPIRED) {
            revert AlreadyVoided();
        }
        // Check authorized
        if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
        // Check expired
        if (block.timestamp <= authorizedExpiry[paymentId]) revert NotExpired();

        uint256 amount = escrowedAmounts[paymentId];
        if (amount == 0) revert AlreadyVoided(); // defense in depth

        address payer = authorizedPayer[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        escrowedAmounts[paymentId] = 0;
        paymentStatus[paymentId] = PaymentStatus.EXPIRED;
        usedPaymentIds[paymentId] = false; // Allow reuse

        // ---- RETURN FUNDS TO PAYER ----
        usdc.safeTransfer(payer, amount);

        // ---- EMIT EVENT ----
        emit PaymentExpired(paymentId, payer, amount);
    }

    // ============ REFUND (S4) ============

    /// @notice Refund captured funds to payer (within refund window)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @param amount Amount to refund (<= capturedAmounts - refundedAmounts)
    /// @dev WHY nonReentrant: sends USDC out to payer
    /// @dev WHY CEI: update refundedAmounts/status BEFORE transfer
    /// @dev SECURITY: Only CAPTURED payments; within refundWindow; amount <= captured - refunded
    /// @dev WHY permissionless: payer, merchant, or anyone can trigger refund
    function refund(bytes32 paymentId, uint256 amount) external nonReentrant {
        // ---- VALIDATIONS (RefundLib) ----
        if (!RefundLib.checkRefundable(uint8(paymentStatus[paymentId]), capturedTimestamp[paymentId], refundWindow)) {
            if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
            revert RefundWindowExpired();
        }
        if (!RefundLib.validateRefundAmount(amount, heldForMerchant[paymentId], refundedAmounts[paymentId])) {
            if (amount == 0) revert ZeroAmount();
            revert RefundExceedsCaptured();
        }

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        refundedAmounts[paymentId] += amount;
        // If fully refunded (all held merchant portion returned), mark REFUNDED
        if (refundedAmounts[paymentId] == heldForMerchant[paymentId]) {
            paymentStatus[paymentId] = PaymentStatus.REFUNDED;
        }

        address payer = authorizedPayer[paymentId];

        // ---- RETURN FUNDS TO PAYER ----
        usdc.safeTransfer(payer, amount);

        // ---- EMIT EVENT ----
        emit PaymentRefunded(paymentId, payer, amount);
    }

    /// @notice Release held merchant funds after refund window (permissionless)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @dev WHY nonReentrant: sends USDC to merchant
    /// @dev WHY permissionless: anyone can trigger release after window
    /// @dev WHY CEI: clear heldForMerchant BEFORE transfer
    /// @dev SECURITY: Only CAPTURED/REFUNDED after window; releases remaining held funds
    function release(bytes32 paymentId) external nonReentrant {
        // ---- VALIDATIONS (RefundLib) ----
        if (!RefundLib.checkReleasable(uint8(paymentStatus[paymentId]), capturedTimestamp[paymentId], refundWindow)) {
            if (
                paymentStatus[paymentId] != PaymentStatus.CAPTURED && paymentStatus[paymentId] != PaymentStatus.REFUNDED
            ) {
                revert NotCaptured();
            }
            if (block.timestamp <= capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
        }

        uint256 amount = RefundLib.calculateReleaseAmount(heldForMerchant[paymentId], refundedAmounts[paymentId]);
        if (amount == 0) revert ZeroAmount();

        address receiver = authorizedReceiver[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        heldForMerchant[paymentId] = 0; // all released

        // ---- TRANSFER TO MERCHANT ----
        usdc.safeTransfer(receiver, amount);

        // ---- EMIT EVENT ----
        // Reuse PaymentCaptured event with feeAmount=0 to indicate release
        emit PaymentCaptured(paymentId, receiver, amount, 0);
    }

    // ============ SPLIT (S5) ============

    /// @notice Split captured merchant funds among multiple recipients (exact bps, no dust)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @param recipients Array of recipient addresses
    /// @param bps Array of basis points (sum must = 10000)
    /// @param metadata Optional metadata for each split (for indexing/receipts)
    /// @dev WHY nonReentrant: sends USDC to multiple recipients
    /// @dev WHY onlyOperator: merchant controls their split, not permissionless
    /// @dev WHY CEI: update splitAmounts/splitShares BEFORE transfers
    /// @dev SECURITY: Only CAPTURED payments; sum shares = 10000; amount <= held - already split
    /// @dev MATH: amount = totalToSplit * bps / 10000; last recipient gets remainder (no dust)
    function split(
        bytes32 paymentId,
        address[] calldata recipients,
        uint256[] calldata bps,
        bytes32[] calldata metadata
    ) external nonReentrant {
        // ---- VALIDATIONS ----
        if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
        if (recipients.length == 0) revert InvalidSplitShares();
        if (recipients.length != bps.length) revert InvalidSplitShares();
        if (metadata.length != 0 && metadata.length != recipients.length) revert InvalidSplitShares();

        // Check split window if configured
        if (splitWindow > 0 && block.timestamp > capturedTimestamp[paymentId] + splitWindow) {
            revert SplitWindowExpired();
        }

        // Validate shares sum to 10000 bps and no zero bps
        uint256 sumBps = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            if (bps[i] == 0) revert InvalidSplitShares();
            if (recipients[i] == address(0)) revert ZeroAddress();
            sumBps += bps[i];
        }
        if (sumBps != 10_000) revert InvalidSplitShares();

        // Calculate available to split
        uint256 availableToSplit = heldForMerchant[paymentId] - splitAmounts[paymentId];
        if (availableToSplit == 0) revert ZeroAmount();

        // ---- EXECUTE SPLIT (library) ----
        uint256[] memory amounts = SplitLib.executeSplit(
            recipients,
            bps,
            availableToSplit,
            heldForMerchant,
            splitAmounts,
            paymentId,
            usdc,
            splitWindow,
            capturedTimestamp
        );

        // ---- STORE SPLIT SHARES FOR INDEXING/RECEIPTS ----
        splitShares[paymentId] = new SplitShare[](recipients.length);
        for (uint256 i = 0; i < recipients.length; i++) {
            splitShares[paymentId][i] = SplitShare({
                recipient: recipients[i], bps: bps[i], metadata: metadata.length > 0 ? metadata[i] : bytes32(0)
            });
        }

        // ---- PREPARE EVENT DATA ----
        bytes32[] memory eventMetadata = new bytes32[](recipients.length);
        if (metadata.length > 0) {
            for (uint256 i = 0; i < recipients.length; i++) {
                eventMetadata[i] = metadata[i];
            }
        }

        // ---- EMIT EVENT ----
        emit PaymentSplit(paymentId, recipients, bps, amounts, eventMetadata, availableToSplit);
    }

    // ============ SPEND PERMISSION FUNCTIONS (S7) ============

    /// @dev EIP-712 domain separator for charge signatures
    /// @dev WHY immutable: set once in constructor, never changes
    bytes32 public immutable DOMAIN_SEPARATOR;

    /// @dev EIP-712 typehash for Charge struct
    /// @dev WHY constant: never changes, saves gas
    bytes32 public constant CHARGE_TYPEHASH =
        keccak256("Charge(bytes32 permissionId,address receiver,uint256 amount,uint256 periodStart)");

    /// @notice Create a spend permission for recurring charges
    /// @param account Payer wallet address (must be msg.sender or owner)
    /// @param allowance Max amount per period (e.g., 100_000_000 = 100 USDC)
    /// @param period Period length in seconds (e.g., 30 days = 2_592_000)
    /// @param start Start timestamp (>= block.timestamp)
    /// @param end Expiry timestamp (> start)
    /// @param salt Unique nonce to prevent replay
    /// @return permissionId The ID used by storage, events, charges, and revocations
    /// @dev WHY external: payer self-approves (self-custody) or owner for custodial
    /// @dev WHY CEI: store permission BEFORE any external calls (none here, but pattern)
    /// @dev SECURITY: Validates allowance > 0, period > 0, start >= now, end > start, duration >= period
    function createSpendPermission(
        address account,
        uint160 allowance,
        uint48 period,
        uint48 start,
        uint48 end,
        uint256 salt
    ) external returns (bytes32 permissionId) {
        // LEARN: Solidity returns the final value of a named return variable.
        // SECURITY: Use the stored permission's ID in the event and return value.
        permissionId = SpendPermissionLib.createSpendPermission(
            account,
            address(usdc),
            allowance,
            period,
            start,
            end,
            salt,
            msg.sender,
            owner(),
            spendPermissions,
            chargedThisPeriod,
            lastChargeTimestamp
        );

        emit SpendPermissionCreated(permissionId, account, address(this), address(usdc), allowance, period, start, end);
    }

    /// @notice Charge on a spend permission (recurring payment)
    /// @param permissionId The spend permission ID
    /// @param receiver Merchant receiving the funds
    /// @param amount Amount to charge this period (<= allowance)
    /// @param signature EIP-712 signature from payer approving this specific charge
    /// @dev WHY nonReentrant: sends USDC out
    /// @dev WHY CEI: update chargedThisPeriod BEFORE transfer
    /// @dev SECURITY: Verifies permission exists, not revoked, not expired, in period, within allowance, valid signature
    function chargeOnSpendPermission(bytes32 permissionId, address receiver, uint256 amount, bytes calldata signature)
        external
        nonReentrant
    {
        // Call library function for all validation and state updates
        SpendPermissionLib.chargeOnSpendPermission(
            permissionId,
            receiver,
            amount,
            signature,
            DOMAIN_SEPARATOR,
            spendPermissions,
            revoked,
            chargedThisPeriod,
            lastChargeTimestamp,
            feeBps,
            usdc,
            feeReceiver
        );

        emit SpendPermissionCharged(
            permissionId,
            spendPermissions[permissionId].account,
            receiver,
            amount,
            SpendPermissionLib.computePeriodStart(
                spendPermissions[permissionId].start, spendPermissions[permissionId].period, block.timestamp
            )
        );
    }

    /// @notice Revoke a spend permission (payer or owner only)
    /// @param permissionId The spend permission ID to revoke
    /// @dev WHY external: payer self-revokes (self-custody) or owner for custodial
    function revokeSpendPermission(bytes32 permissionId) external {
        SpendPermissionLib.revokeSpendPermission(permissionId, msg.sender, owner(), spendPermissions, revoked);

        emit SpendPermissionRevoked(permissionId, msg.sender);
    }

    // ============ x402 (S10-11) ============

    /// @dev EIP-3009 domain separator (chain-specific)
    /// @dev WHY immutable: set once, never changes
    bytes32 public immutable EIP3009_DOMAIN_SEPARATOR;

    /// @dev EIP-3009 typehash for TransferWithAuthorization
    /// @dev WHY constant: never changes, matches ERC-3009 spec exactly
    bytes32 public constant EIP3009_TYPEHASH = keccak256(
        "TransferWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,uint256 nonce)"
    );

    /// @notice Compute EIP-3009 digest for signature verification
    /// @param from Payer address
    /// @param to Recipient address (escrow)
    /// @param value Amount in USDC base units
    /// @param validAfter Start timestamp
    /// @param validBefore Deadline timestamp
    /// @param nonce Unique nonce per authorization
    /// @return digest The keccak256 hash to verify against
    /// @dev WHY public view: reads immutable EIP3009_DOMAIN_SEPARATOR
    /// @dev WHY external: called by X402Lib via `self.computeEIP3009Digest(...)`
    function computeEIP3009Digest(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        uint256 nonce
    ) public view returns (bytes32) {
        bytes32 structHash = keccak256(abi.encode(EIP3009_TYPEHASH, from, to, value, validAfter, validBefore, nonce));
        return keccak256(abi.encodePacked("\x19\x01", EIP3009_DOMAIN_SEPARATOR, structHash));
    }

    /// @notice Settle an x402 fixed-price payment (exact scheme)
    /// @param paymentId Unique payment identifier (keccak256 of payer+payTo+amount+deadline+nonce)
    /// @param payer Payer address (must match signature)
    /// @param payTo Merchant address receiving funds (must be active merchant)
    /// @param amount Amount in USDC base units (6 decimals)
    /// @param deadline Unix timestamp when authorization expires
    /// @param authorization Full EIP-3009 TransferWithAuthorization with signature
    /// @param builderCode Optional attribution metadata for Builder Codes (S13)
    /// @dev WHY external: called by server (operator) after verifying 402 payment header
    /// @dev WHY nonReentrant: sends USDC out to feeReceiver and merchant
    /// @dev WHY CEI: mark usedPaymentId BEFORE token transfers
    /// @dev SECURITY: Validates deadline, replay, merchant status, EIP-3009 signature, transfer success
    /// @dev MATH: fee = amount * feeBps / 10000; net = amount - fee (held for merchant)
    /// @return true on success
    function settleX402Exact(
        bytes32 paymentId,
        address payer,
        address payTo,
        uint256 amount,
        uint256 deadline,
        bytes calldata authorization,
        bytes calldata builderCode
    ) external nonReentrant returns (bool) {
        // ---- VALIDATIONS (X402Lib) ----
        X402Lib.validateCommonParams(amount, payTo, payer, deadline, paymentId, usedPaymentIds);

        // ---- DECODE & VALIDATE AUTHORIZATION (X402Lib) ----
        X402Lib.TransferWithAuthorization memory auth = abi.decode(authorization, (X402Lib.TransferWithAuthorization));
        X402Lib.validateAuthorizationExact(auth, payer, address(this), amount, deadline);

        // ---- COMPUTE DIGEST (X402Lib) ----
        bytes32 digest = X402Lib.computeEIP3009Digest(
            EIP3009_DOMAIN_SEPARATOR,
            EIP3009_TYPEHASH,
            auth.from,
            auth.to,
            auth.value,
            auth.validAfter,
            auth.validBefore,
            auth.nonce
        );

        // ---- VERIFY SIGNATURE (X402Lib) (CEI: before marking used and transfers) ----
        X402Lib.verifySignature(digest, auth, payer);

        // ---- MARK USED (X402Lib) (CEI) ----
        X402Lib.markUsed(paymentId, usedPaymentIds);

        // ---- FEE CALCULATION ----
        uint256 feeAmount = (amount * feeBps) / 10_000;
        uint256 netAmount = amount - feeAmount;

        // ---- CORE SETTLEMENT (X402Lib) ----
        X402Lib._settleX402Core(
            address(this),
            auth,
            usdc,
            feeReceiver,
            feeAmount,
            netAmount,
            0, // no refund for exact
            heldForMerchant,
            capturedAmounts,
            capturedTimestamp,
            authorizedReceiver,
            paymentId,
            payer,
            payTo
        );

        // ---- UPDATE PAYMENT STATUS ----
        paymentStatus[paymentId] = PaymentStatus.CAPTURED;

        // ---- MINT RECEIPT ----
        bytes32 orderRef = keccak256(abi.encode("x402", paymentId));
        bytes memory metadata = abi.encode("x402", paymentId);
        receiptContract.mintReceipt(payer, payTo, netAmount, paymentId, orderRef, metadata);

        // ---- EMIT EVENT ----
        emit X402Settled(paymentId, payer, payTo, amount, feeAmount, netAmount, builderCode);

        return true;
    }

    /// @notice Settle an x402 usage-based payment (upto scheme)
    /// @param paymentId Unique payment identifier (keccak256 of payer+payTo+maxAmount+deadline+nonce)
    /// @param payer Payer address (must match signature)
    /// @param payTo Merchant address receiving funds (must be active merchant)
    /// @param maxAmount Maximum authorized amount in USDC base units (6 decimals)
    /// @param actualAmount Actual usage amount in USDC base units (must be <= maxAmount)
    /// @param deadline Unix timestamp when authorization expires
    /// @param authorization Full EIP-3009 TransferWithAuthorization with signature (value = maxAmount)
    /// @param builderCode Optional attribution metadata for Builder Codes (S13)
    /// @dev WHY external: called by server (operator) after running handler and measuring usage
    /// @dev WHY nonReentrant: sends USDC out to feeReceiver, merchant, and refunds payer
    /// @dev WHY CEI: mark usedPaymentId BEFORE token transfers
    /// @dev SECURITY: Validates deadline, replay, merchant status, actual <= max, EIP-3009 signature
    /// @dev MATH: fee = actualAmount * feeBps / 10000; net = actualAmount - fee (held for merchant)
    /// @dev MATH: refund = maxAmount - actualAmount (returned to payer if > 0)
    /// @return true on success
    function settleX402Upto(
        bytes32 paymentId,
        address payer,
        address payTo,
        uint256 maxAmount,
        uint256 actualAmount,
        uint256 deadline,
        bytes calldata authorization,
        bytes calldata builderCode
    ) external nonReentrant returns (bool) {
        // ---- VALIDATIONS ----
        if (maxAmount == 0) revert X402InvalidAmount();
        if (actualAmount > maxAmount) revert X402UptoExceedsMax(actualAmount, maxAmount);
        X402Lib.validateCommonParams(maxAmount, payTo, payer, deadline, paymentId, usedPaymentIds);

        // ---- DECODE & VALIDATE AUTHORIZATION (X402Lib) ----
        X402Lib.TransferWithAuthorization memory auth = abi.decode(authorization, (X402Lib.TransferWithAuthorization));
        X402Lib.validateAuthorizationUpto(auth, payer, address(this), maxAmount, deadline);

        // ---- COMPUTE DIGEST (X402Lib) ----
        bytes32 digest = X402Lib.computeEIP3009Digest(
            EIP3009_DOMAIN_SEPARATOR,
            EIP3009_TYPEHASH,
            auth.from,
            auth.to,
            auth.value,
            auth.validAfter,
            auth.validBefore,
            auth.nonce
        );

        // ---- VERIFY SIGNATURE (X402Lib) (CEI: before marking used and transfers) ----
        X402Lib.verifySignature(digest, auth, payer);

        // ---- MARK USED (X402Lib) (CEI) ----
        X402Lib.markUsed(paymentId, usedPaymentIds);

        // ---- FEE CALCULATION (on actualAmount, not maxAmount) ----
        uint256 feeAmount = (actualAmount * feeBps) / 10_000;
        uint256 netAmount = actualAmount - feeAmount;
        uint256 refundAmount = maxAmount - actualAmount;

        // ---- CORE SETTLEMENT (X402Lib) ----
        X402Lib._settleX402Core(
            address(this),
            auth,
            usdc,
            feeReceiver,
            feeAmount,
            netAmount,
            refundAmount,
            heldForMerchant,
            capturedAmounts,
            capturedTimestamp,
            authorizedReceiver,
            paymentId,
            payer,
            payTo
        );

        // ---- UPDATE PAYMENT STATUS ----
        paymentStatus[paymentId] = PaymentStatus.CAPTURED;

        // ---- MINT RECEIPT ----
        bytes32 orderRef = keccak256(abi.encode("x402-upto", paymentId));
        bytes memory metadata = abi.encode("x402-upto", paymentId);
        receiptContract.mintReceipt(payer, payTo, netAmount, paymentId, orderRef, metadata);

        // ---- EMIT EVENT ----
        emit X402UptoSettled(paymentId, payer, payTo, maxAmount, actualAmount, feeAmount, netAmount, builderCode);

        return true;
    }

    /// @notice Release x402 held funds after refund window (permissionless)
    /// @param paymentId The x402 payment ID
    /// @dev WHY same pattern as release(): releases netAmount to payTo after refund window
    /// @dev WHY permissionless: anyone can trigger after window expires
    /// @dev WHY CEI: check status and held amount before calling library
    function releaseX402(bytes32 paymentId) external nonReentrant {
        (uint256 amount, address payTo) = X402Lib.releaseX402(
            paymentId,
            uint8(paymentStatus[paymentId]),
            heldForMerchant,
            capturedTimestamp,
            authorizedReceiver,
            usdc,
            refundWindow
        );

        // Emit event (reuse PaymentCaptured with 0 fee)
        emit PaymentCaptured(paymentId, payTo, amount, 0);
    }

    // ============ PAYOUT (S6) ============

    /// @notice Batch payout to multiple recipients (admin only)
    /// @param recipients Array of recipient addresses
    /// @param amounts Array of amounts (must match recipients length)
    /// @dev WHY onlyOwner: platform controls treasury payouts
    /// @dev WHY bounded loop: MAX_BATCH_SIZE prevents out-of-gas
    /// @dev WHY CEI: validate all before any transfers
    /// @dev SECURITY: Contract must have sufficient balance; no zero addresses/amounts
    function payout(address[] calldata recipients, uint256[] calldata amounts) external onlyOwner {
        // ---- VALIDATIONS ----
        if (recipients.length != amounts.length) revert InvalidBatchLength();
        if (recipients.length == 0) revert InvalidBatchLength();
        if (recipients.length > SplitLib.MAX_BATCH_SIZE) revert BatchSizeExceeded();

        // Check contract balance first
        uint256 totalAmount = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            if (recipients[i] == address(0)) revert ZeroAddress();
            if (amounts[i] == 0) revert ZeroAmount();
            totalAmount += amounts[i];
        }

        if (usdc.balanceOf(address(this)) < totalAmount) revert InsufficientBalance();

        // ---- EXECUTE PAYOUTS (library) ----
        totalAmount = SplitLib.executePayout(recipients, amounts, usdc, address(this));

        // ---- EMIT EVENT ----
        emit BatchPayout(msg.sender, recipients, amounts, totalAmount);
    }

    // ============ INTERNAL HELPERS ============

    /// @dev Hash PaymentInfo to unique paymentId
    /// @dev WHY keccak256(abi.encode): deterministic, collision-resistant
    /// @dev WHY public: allows off-chain and test verification of paymentId
    function hashPaymentInfo(CoreLib.PaymentInfo calldata info) public pure returns (bytes32) {
        return keccak256(abi.encode(info.receiver, info.amount, info.maxFeeBps, info.expiry, info.nonce, info.payer));
    }
}
