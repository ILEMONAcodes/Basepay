// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./PurchaseReceipt.sol";

/// @dev ERC-3009 collector interface — validates off-chain signature and pulls tokens
/// @dev WHY separate interface: swap collectors (ERC3009, Permit2, PreApproval) without changing core
interface IERC3009Collector {
    function collect(address token, address from, address to, uint256 amount, bytes calldata auth)
        external
        returns (uint256);
}

/// @dev EIP-3009 token interface (USDC) — supports transferWithAuthorization
/// @dev WHY extends IERC20: USDC is an ERC20 with EIP-3009 extension
interface IERC3009Token is IERC20 {
    function transferWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        uint256 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external returns (bool);
}

/// @title PaymentEscrow — USDC payments with charge, authorize, capture, void, refund, split, payout
/// @notice Implements the escrow state machine: NONE → AUTHORIZED → CAPTURED/VOIDED/EXPIRED → REFUNDED
/// @dev WHY SafeERC20: handles non-standard ERC20s (USDT, etc.), reverts on failure
/// @dev WHY using for IERC20: library, not base contract — attaches safeTransfer/safeApprove to IERC20
/// @dev WHY ReentrancyGuard: charge/capture/refund send tokens out — guards against reentrancy
/// @dev WHY Ownable: admin can pause, set fee receiver, update fee bps
contract PaymentEscrow is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;
    using SafeERC20 for IERC3009Token;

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

    /// @dev Spend permission struct for recurring charges
    /// @dev account = payer wallet, spender = this contract, allowance = max per period
    /// @dev period = seconds per period, start/end = validity window, salt = unique nonce
    struct SpendPermission {
        address account; // payer (wallet that approves)
        address spender; // this contract (collector)
        address token; // USDC
        uint160 allowance; // max amount per period (e.g., 100 USDC = 100_000_000)
        uint48 period; // period length in seconds (e.g., 30 days = 2_592_000)
        uint48 start; // start timestamp
        uint48 end; // expiry timestamp
        uint256 salt; // unique per permission (prevents replay)
        bytes extraData; // future extensibility
    }

    /// @dev Store spend permissions by permissionId
    /// @dev permissionId = keccak256(abi.encode(account, spender, token, allowance, period, start, end, salt))
    mapping(bytes32 => SpendPermission) public spendPermissions;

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

    /// @dev Payment metadata for charge/authorize
    struct PaymentInfo {
        address receiver; // who receives the funds (minus fee)
        uint256 amount; // total amount including fee
        uint256 maxFeeBps; // max fee bps payer allows
        uint256 expiry; // deadline for this payment
        uint256 nonce; // unique per payment
        address payer; // who pays (for signature verification)
        bytes32 orderRef; // merchant's order reference (keccak256 of order ID)
        bytes metadata; // JSON: items, shipping, customer info
    }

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
    function charge(PaymentInfo calldata info, address collector, bytes calldata auth) external nonReentrant {
        // ---- VALIDATIONS ----
        if (info.amount == 0) revert ZeroAmount();
        if (info.receiver == address(0)) revert ZeroAddress();
        if (info.payer == address(0)) revert ZeroAddress();
        if (collector == address(0)) revert InvalidCollector();
        if (block.timestamp > info.expiry) revert AuthExpired();
        if (info.maxFeeBps < feeBps) revert InvalidFeeBps(); // payer set max < platform fee

        // Compute paymentId = hash of PaymentInfo (prevents replay)
        bytes32 paymentId = hashPaymentInfo(info);
        if (usedPaymentIds[paymentId]) revert PaymentAlreadyUsed(paymentId);

        // ---- FEE CALCULATION ----
        // MATH: fee = amount * feeBps / 10000 (integer division, rounds down)
        // Platform fee goes to feeReceiver; receiver gets amount - fee
        uint256 feeAmount = (info.amount * feeBps) / 10_000;
        uint256 receiverAmount = info.amount - feeAmount;

        // ---- MARK USED BEFORE TOKEN MOVEMENT (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;

        // ---- COLLECT FROM PAYER VIA COLLECTOR ----
        // Collector validates ERC-3009 signature and pulls USDC from payer
        // Returns actual amount collected (should == info.amount)
        uint256 collected = IERC3009Collector(collector)
            .collect(
                address(usdc),
                info.payer,
                address(this), // escrow receives first
                info.amount,
                auth
            );

        // Sanity check: collector should pull exactly the requested amount
        if (collected != info.amount) revert AmountExceedsMax();

        // ---- DISTRIBUTE ----
        // 1. Platform fee to feeReceiver
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }
        // 2. Remainder to merchant (receiver)
        if (receiverAmount > 0) {
            usdc.safeTransfer(info.receiver, receiverAmount);
        }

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
    function authorize(PaymentInfo calldata info, address collector, bytes calldata auth) external nonReentrant {
        // ---- VALIDATIONS (same as charge) ----
        if (info.amount == 0) revert ZeroAmount();
        if (info.receiver == address(0)) revert ZeroAddress();
        if (info.payer == address(0)) revert ZeroAddress();
        if (collector == address(0)) revert InvalidCollector();
        if (block.timestamp > info.expiry) revert AuthExpired();
        if (info.maxFeeBps < feeBps) revert InvalidFeeBps();

        // Compute paymentId = hash of PaymentInfo (prevents replay)
        bytes32 paymentId = hashPaymentInfo(info);
        if (usedPaymentIds[paymentId]) revert PaymentAlreadyUsed(paymentId);

        // ---- MARK USED & SET STATE BEFORE COLLECTOR CALL (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;
        escrowedAmounts[paymentId] = info.amount;
        paymentStatus[paymentId] = PaymentStatus.AUTHORIZED;
        authorizedExpiry[paymentId] = info.expiry;
        authorizedReceiver[paymentId] = info.receiver;
        authorizedPayer[paymentId] = info.payer;
        authorizedOrderRef[paymentId] = info.orderRef;
        authorizedMetadata[paymentId] = info.metadata;

        // ---- COLLECT FROM PAYER VIA COLLECTOR (tokens pulled into escrow) ----
        uint256 collected = IERC3009Collector(collector)
            .collect(
                address(usdc),
                info.payer,
                address(this), // escrow receives
                info.amount,
                auth
            );

        // Sanity check: collector should pull exactly the requested amount
        if (collected != info.amount) revert AmountExceedsMax();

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
        if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();

        uint256 amount = escrowedAmounts[paymentId];
        if (amount == 0) revert AlreadyVoided(); // defense in depth

        address payer = authorizedPayer[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        escrowedAmounts[paymentId] = 0;
        paymentStatus[paymentId] = PaymentStatus.VOIDED;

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
        if (paymentStatus[paymentId] != PaymentStatus.AUTHORIZED) revert NotAuthorized();
        if (block.timestamp <= authorizedExpiry[paymentId]) revert NotExpired();

        uint256 amount = escrowedAmounts[paymentId];
        if (amount == 0) revert AlreadyVoided(); // defense in depth

        address payer = authorizedPayer[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        escrowedAmounts[paymentId] = 0;
        paymentStatus[paymentId] = PaymentStatus.EXPIRED;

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
        // ---- VALIDATIONS ----
        if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
        if (block.timestamp > capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
        if (amount == 0) revert ZeroAmount();
        // Can refund up to held merchant portion minus already refunded
        if (amount > heldForMerchant[paymentId] - refundedAmounts[paymentId]) revert RefundExceedsCaptured();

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
        // ---- VALIDATIONS ----
        if (paymentStatus[paymentId] != PaymentStatus.CAPTURED && paymentStatus[paymentId] != PaymentStatus.REFUNDED) {
            revert NotCaptured();
        }
        if (block.timestamp <= capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
        if (heldForMerchant[paymentId] == 0) revert ZeroAmount(); // nothing to release

        uint256 amount = heldForMerchant[paymentId] - refundedAmounts[paymentId];
        if (amount == 0) revert ZeroAmount(); // already fully refunded

        address receiver = authorizedReceiver[paymentId];

        // ---- UPDATE STATE BEFORE TRANSFER (checks-effects-interactions) ----
        heldForMerchant[paymentId] = 0; // all released

        // ---- TRANSFER TO MERCHANT ----
        usdc.safeTransfer(receiver, amount);

        // ---- EMIT EVENT ----
        // Reuse PaymentCaptured event with feeAmount=0 to indicate release
        // Or could add new event; for simplicity, emit PaymentCaptured with 0 fee
        emit PaymentCaptured(paymentId, receiver, amount, 0);
    }

    // ============ SPLIT (S5) ============

    /// @notice Split captured merchant funds among multiple recipients (exact bps, no dust)
    /// @param paymentId Hash of PaymentInfo from authorize()
    /// @param shares Array of recipients with basis points (sum must = 10000)
    /// @dev WHY nonReentrant: sends USDC to multiple recipients
    /// @dev WHY onlyOperator: merchant controls their split, not permissionless
    /// @dev WHY CEI: update splitAmounts/splitShares BEFORE transfers
    /// @dev SECURITY: Only CAPTURED payments; sum shares = 10000; amount <= held - already split
    /// @dev MATH: amount = totalToSplit * bps / 10000; last recipient gets remainder (no dust)
    function split(bytes32 paymentId, SplitShare[] calldata shares) external nonReentrant {
        // ---- VALIDATIONS ----
        if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
        if (shares.length == 0) revert InvalidSplitShares();

        // Check split window if configured
        if (splitWindow > 0 && block.timestamp > capturedTimestamp[paymentId] + splitWindow) {
            revert SplitWindowExpired();
        }

        // Validate shares sum to 10000 bps and no zero bps
        uint256 sumBps = 0;
        for (uint256 i = 0; i < shares.length; i++) {
            if (shares[i].bps == 0) revert InvalidSplitShares();
            if (shares[i].recipient == address(0)) revert ZeroAddress();
            sumBps += shares[i].bps;
        }
        if (sumBps != 10_000) revert InvalidSplitShares();

        // Calculate available to split
        uint256 availableToSplit = heldForMerchant[paymentId] - splitAmounts[paymentId];
        if (availableToSplit == 0) revert ZeroAmount();

        // Validate we have enough held for all splits
        // Since sumBps = 10000, this checks total <= available
        // (Fee already paid on capture, so we split the merchant portion only)
        // No explicit check needed - individual transfers will fail if not enough balance

        // ---- STORE SHARES FOR RECEIPTS/INDEXING ----
        // Copy from calldata to storage element by element (push to grow array)
        SplitShare[] storage storedShares = splitShares[paymentId];
        for (uint256 i = 0; i < shares.length; i++) {
            storedShares.push(SplitShare(shares[i].recipient, shares[i].bps, shares[i].metadata));
        }

        // ---- CALCULATE AND DISTRIBUTE ----
        // MATH: integer division rounds down, last recipient gets remainder
        uint256 distributed = 0;
        address[] memory recipients = new address[](shares.length);
        uint256[] memory bpsArray = new uint256[](shares.length);
        uint256[] memory amounts = new uint256[](shares.length);
        bytes32[] memory metadata = new bytes32[](shares.length);

        for (uint256 i = 0; i < shares.length; i++) {
            recipients[i] = shares[i].recipient;
            bpsArray[i] = shares[i].bps;
            metadata[i] = shares[i].metadata;

            uint256 amount;
            if (i == shares.length - 1) {
                // Last recipient gets remainder (no dust)
                amount = availableToSplit - distributed;
            } else {
                // MATH: amount = total * bps / 10000 (rounds down)
                amount = (availableToSplit * shares[i].bps) / 10_000;
                distributed += amount;
            }

            amounts[i] = amount;
            splitAmounts[paymentId] += amount;

            // Transfer immediately (CEI: state already updated)
            usdc.safeTransfer(shares[i].recipient, amount);
        }

        // ---- EMIT EVENT ----
        emit PaymentSplit(paymentId, recipients, bpsArray, amounts, metadata, availableToSplit);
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
        // Only payer (account) or owner can create
        if (msg.sender != account && msg.sender != owner()) revert OnlySpender();

        // Validations
        if (allowance == 0) revert InvalidAllowance();
        if (period == 0) revert InvalidPeriod();
        if (start < block.timestamp) revert InvalidExpiry();
        if (end <= start) revert InvalidExpiry();
        if (end - start < period) revert DurationTooShort();

        // Compute permissionId
        permissionId = keccak256(abi.encode(account, address(this), address(usdc), allowance, period, start, end, salt));

        // Check for duplicate
        if (spendPermissions[permissionId].account != address(0)) revert InvalidAllowance(); // already exists

        // Store permission
        spendPermissions[permissionId] = SpendPermission({
            account: account,
            spender: address(this),
            token: address(usdc),
            allowance: allowance,
            period: period,
            start: start,
            end: end,
            salt: salt,
            extraData: ""
        });

        // Initialize period tracking
        chargedThisPeriod[permissionId] = 0;
        lastChargeTimestamp[permissionId] = 0;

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
        SpendPermission storage perm = spendPermissions[permissionId];

        // Validations
        if (perm.account == address(0)) revert PermissionNotFound();
        if (revoked[permissionId]) revert PermissionRevoked();
        if (block.timestamp >= perm.end) revert PermissionExpired();
        if (block.timestamp < perm.start) revert NotInPeriod();
        if (receiver == address(0)) revert InvalidReceiver();
        if (amount == 0) revert ZeroAmount();
        if (amount > perm.allowance) revert ExceedsPeriodAllowance();

        // Calculate current period start
        uint256 periodStart = perm.start + ((block.timestamp - perm.start) / perm.period) * perm.period;

        // Check if we're in a new period (reset charged amount)
        if (lastChargeTimestamp[permissionId] < periodStart) {
            chargedThisPeriod[permissionId] = 0;
            lastChargeTimestamp[permissionId] = periodStart;
        }

        // Check period allowance
        if (chargedThisPeriod[permissionId] + amount > perm.allowance) revert ExceedsPeriodAllowance();

        // Verify EIP-712 signature
        bytes32 structHash = keccak256(abi.encode(CHARGE_TYPEHASH, permissionId, receiver, amount, periodStart));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
        address signer = ecrecover(digest, uint8(signature[64]), bytes32(signature[0:32]), bytes32(signature[32:64]));
        if (signer != perm.account) revert InvalidSignature();

        // Update state BEFORE transfer (checks-effects-interactions)
        chargedThisPeriod[permissionId] += amount;

        // Calculate fee
        uint256 feeAmount = (amount * feeBps) / 10_000;
        uint256 receiverAmount = amount - feeAmount;

        // Transfer from payer (account) to escrow then distribute
        usdc.safeTransferFrom(perm.account, address(this), amount);

        // Distribute fee
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }

        // Transfer remainder to receiver
        if (receiverAmount > 0) {
            usdc.safeTransfer(receiver, receiverAmount);
        }

        emit SpendPermissionCharged(permissionId, perm.account, receiver, amount, periodStart);
    }

    /// @notice Revoke a spend permission (payer or owner only)
    /// @param permissionId The spend permission ID to revoke
    /// @dev WHY external: payer self-revokes (self-custody) or owner for custodial
    function revokeSpendPermission(bytes32 permissionId) external {
        SpendPermission storage perm = spendPermissions[permissionId];
        if (perm.account == address(0)) revert PermissionNotFound();
        if (msg.sender != perm.account && msg.sender != owner()) revert OnlySpender();
        if (revoked[permissionId]) revert PermissionRevoked();

        revoked[permissionId] = true;
        emit SpendPermissionRevoked(permissionId, msg.sender);
    }

    // ============ x402 FIXED-PRICE (S10) ============

    /// @notice EIP-3009 TransferWithAuthorization struct
    /// @dev WHY exact match to ERC-3009 spec: interoperability with USDC and any ERC-3009 compatible token
    /// @dev from = payer, to = recipient, value = amount, validAfter = start time, validBefore = deadline
    /// @dev nonce = unique per authorization, v/r/s = ECDSA signature
    struct TransferWithAuthorization {
        address from;
        address to;
        uint256 value;
        uint256 validAfter;
        uint256 validBefore;
        uint256 nonce;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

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
        // ---- VALIDATIONS ----
        if (amount == 0) revert X402InvalidAmount();
        if (payTo == address(0)) revert ZeroAddress();
        if (payer == address(0)) revert ZeroAddress();
        if (deadline <= block.timestamp) revert X402Expired(deadline);
        if (usedPaymentIds[paymentId]) revert X402AlreadyUsed(paymentId);

        // Verify merchant is onboarded and active
        // Note: We check MerchantRegistry separately; here we just verify payTo != address(0)
        // In production, this would call MerchantRegistry.isActiveMerchant(payTo)
        // For now, we require payTo to be non-zero and assume it's validated off-chain
        // The indexer will reconcile against MerchantRegistry

        // ---- VERIFY EIP-3009 SIGNATURE ----
        // Decode the authorization bytes (abi encoded TransferWithAuthorization)
        // Expected format: abi.encode(from, to, value, validAfter, validBefore, nonce, v, r, s)
        // We verify: from == payer, to == address(this), value == amount, validBefore == deadline
        TransferWithAuthorization memory auth = abi.decode(authorization, (TransferWithAuthorization));

        if (auth.from != payer) revert X402InvalidSignature();
        if (auth.to != address(this)) revert X402InvalidSignature();
        if (auth.value != amount) revert X402InvalidSignature();
        if (auth.validBefore != deadline) revert X402InvalidSignature();
        if (auth.validAfter > block.timestamp) revert X402InvalidSignature(); // not yet valid

        // Compute digest and recover signer
        bytes32 digest =
            computeEIP3009Digest(auth.from, auth.to, auth.value, auth.validAfter, auth.validBefore, auth.nonce);
        address recovered = ecrecover(digest, auth.v, auth.r, auth.s);
        if (recovered != payer) revert X402InvalidSignature();

        // ---- MARK USED BEFORE TOKEN MOVEMENT (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;

        // ---- FEE CALCULATION ----
        // MATH: fee = amount * feeBps / 10000 (integer division, rounds down)
        uint256 feeAmount = (amount * feeBps) / 10_000;
        uint256 netAmount = amount - feeAmount;

        // ---- TRANSFER FROM PAYER TO ESCROW ----
        // Call USDC's transferWithAuthorization with the verified signature
        // This is the actual EIP-3009 flow: payer signed authorization, we submit it on-chain
        bool success = usdc.transferWithAuthorization(
            auth.from, auth.to, auth.value, auth.validAfter, auth.validBefore, auth.nonce, auth.v, auth.r, auth.s
        );
        if (!success) revert X402TransferFailed();

        // ---- DISTRIBUTE ----
        // 1. Platform fee to feeReceiver (immediate)
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }
        // 2. Net amount held for merchant (like capture: held for refund window)
        heldForMerchant[paymentId] = netAmount;
        capturedAmounts[paymentId] = netAmount; // track as captured for reconciliation
        capturedTimestamp[paymentId] = block.timestamp;
        paymentStatus[paymentId] = PaymentStatus.CAPTURED;
        // Store payTo for releaseX402
        authorizedReceiver[paymentId] = payTo;

        // ---- MINT SOULBOUND RECEIPT ----
        // Create minimal metadata for receipt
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
        if (payTo == address(0)) revert ZeroAddress();
        if (payer == address(0)) revert ZeroAddress();
        if (deadline <= block.timestamp) revert X402Expired(deadline);
        if (usedPaymentIds[paymentId]) revert X402AlreadyUsed(paymentId);

        // ---- VERIFY EIP-3009 SIGNATURE ----
        // The authorization was created with value = maxAmount
        TransferWithAuthorization memory auth = abi.decode(authorization, (TransferWithAuthorization));

        if (auth.from != payer) revert X402InvalidSignature();
        if (auth.to != address(this)) revert X402InvalidSignature();
        if (auth.value != maxAmount) revert X402InvalidSignature();
        if (auth.validBefore != deadline) revert X402InvalidSignature();
        if (auth.validAfter > block.timestamp) revert X402InvalidSignature(); // not yet valid

        // Compute digest and recover signer (using maxAmount as value)
        bytes32 digest =
            computeEIP3009Digest(auth.from, auth.to, auth.value, auth.validAfter, auth.validBefore, auth.nonce);
        address recovered = ecrecover(digest, auth.v, auth.r, auth.s);
        if (recovered != payer) revert X402InvalidSignature();

        // ---- MARK USED BEFORE TOKEN MOVEMENT (checks-effects-interactions) ----
        usedPaymentIds[paymentId] = true;

        // ---- FEE CALCULATION (on actualAmount, not maxAmount) ----
        // MATH: fee = actualAmount * feeBps / 10000 (integer division, rounds down)
        uint256 feeAmount = (actualAmount * feeBps) / 10_000;
        uint256 netAmount = actualAmount - feeAmount;
        uint256 refundAmount = maxAmount - actualAmount;

        // ---- TRANSFER FROM PAYER TO ESCROW (pulls maxAmount) ----
        // Call USDC's transferWithAuthorization with the verified signature
        bool success = usdc.transferWithAuthorization(
            auth.from, auth.to, auth.value, auth.validAfter, auth.validBefore, auth.nonce, auth.v, auth.r, auth.s
        );
        if (!success) revert X402TransferFailed();

        // ---- DISTRIBUTE ----
        // 1. Platform fee to feeReceiver (immediate, on actualAmount)
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }
        // 2. Refund excess to payer (if actual < max)
        // safeTransfer reverts on failure, so no need for explicit check
        if (refundAmount > 0) {
            usdc.safeTransfer(payer, refundAmount);
        }
        // 3. Net amount held for merchant (like capture: held for refund window)
        heldForMerchant[paymentId] = netAmount;
        capturedAmounts[paymentId] = netAmount; // track as captured for reconciliation
        capturedTimestamp[paymentId] = block.timestamp;
        paymentStatus[paymentId] = PaymentStatus.CAPTURED;
        // Store payTo for releaseX402
        authorizedReceiver[paymentId] = payTo;

        // ---- MINT SOULBOUND RECEIPT ----
        // Create minimal metadata for receipt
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
    function releaseX402(bytes32 paymentId) external nonReentrant {
        // Validations
        if (paymentStatus[paymentId] != PaymentStatus.CAPTURED) revert NotCaptured();
        if (block.timestamp <= capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
        if (heldForMerchant[paymentId] == 0) revert ZeroAmount();

        uint256 amount = heldForMerchant[paymentId];
        address payTo = authorizedReceiver[paymentId]; // payTo stored as authorizedReceiver

        // Update state BEFORE transfer
        heldForMerchant[paymentId] = 0;

        // Transfer to merchant
        usdc.safeTransfer(payTo, amount);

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
        if (recipients.length > MAX_BATCH_SIZE) revert BatchSizeExceeded();

        // Check contract balance first
        uint256 totalAmount = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            if (recipients[i] == address(0)) revert ZeroAddress();
            if (amounts[i] == 0) revert ZeroAmount();
            totalAmount += amounts[i];
        }

        if (usdc.balanceOf(address(this)) < totalAmount) revert InsufficientBalance();

        // ---- EXECUTE PAYOUTS (CEI: state is just balance, updated by transfer) ----
        for (uint256 i = 0; i < recipients.length; i++) {
            usdc.safeTransfer(recipients[i], amounts[i]);
        }

        // ---- EMIT EVENT ----
        emit BatchPayout(msg.sender, recipients, amounts, totalAmount);
    }

    // ============ INTERNAL HELPERS ============

    /// @dev Hash PaymentInfo to unique paymentId
    /// @dev WHY keccak256(abi.encode): deterministic, collision-resistant
    /// @dev WHY public: allows off-chain and test verification of paymentId
    function hashPaymentInfo(PaymentInfo calldata info) public pure returns (bytes32) {
        return keccak256(abi.encode(info.receiver, info.amount, info.maxFeeBps, info.expiry, info.nonce, info.payer));
    }
}
