// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/PaymentEscrow.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title Mock ERC-3009 Collector for Testing
/// @notice Records calls and returns configurable amount
/// @dev Actually transfers tokens from `from` to `to` to mimic real collector behavior
contract MockERC3009Collector is IERC3009Collector {
    using SafeERC20 for IERC20;
    address public lastToken;
    address public lastFrom;
    address public lastTo;
    uint256 public lastAmount;
    bytes public lastAuth;
    uint256 public returnAmount;

    constructor() {
        returnAmount = 1_000_000; // default 1 USDC
    }

    function setReturnAmount(uint256 amount) external {
        returnAmount = amount;
    }

    function collect(address token, address from, address to, uint256 amount, bytes calldata auth)
        external
        returns (uint256)
    {
        lastToken = token;
        lastFrom = from;
        lastTo = to;
        lastAmount = amount;
        lastAuth = auth;

        // Mint tokens directly to escrow (mimics collector pulling from payer via signature)
        // WHY: ERC-3009 authorizes via signature, not ERC20 allowance
        MockUSDC(token).mint(to, amount);

        return returnAmount;
    }
}

/// @title Mock USDC for Unit Tests
/// @notice 6 decimals, mintable, mimics Circle USDC with EIP-3009 transferWithAuthorization
/// @dev WHY separate mock: unit tests run on local Anvil without fork; real USDC not deployed there
contract MockUSDC is ERC20 {
    constructor() ERC20("USD Coin", "USDC") {
        _mint(msg.sender, 1_000_000_000_000); // mint 1M USDC to deployer for testing
    }

    /// @notice Mint tokens (for testing)
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice EIP-3009 transferWithAuthorization - mimics real USDC
    /// @dev WHY: allows testing settleX402Exact without needing real USDC deployment
    /// @dev Validates signature matches the domain separator and transfers from->to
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
    ) external returns (bool) {
        // In a real implementation, this would verify the EIP-3009 signature
        // For testing, we just check basic params and do the transfer
        require(block.timestamp >= validAfter, "Not yet valid");
        require(block.timestamp <= validBefore, "Expired");
        require(from != address(0), "Invalid from");
        require(to != address(0), "Invalid to");
        require(value > 0, "Zero value");

        // Transfer from 'from' to 'to' (burn from from, mint to to)
        // This mimics USDC's behavior: the authorization allows the spender to pull
        _burn(from, value);
        _mint(to, value);

        return true;
    }
}

/// @title PaymentEscrow Unit + Fork Tests
/// @notice Covers: charge (happy path, reverts, events), admin functions
/// @dev Uses mock ERC-3009 collector + mock USDC for unit tests; fork test for real USDC
contract PaymentEscrowTest is Test {
    // ============ CONSTANTS ============
    address constant USDC_MAINNET = 0x036CbD53842c5426634e7929541eC2318f3dCF7e; // Base Sepolia USDC (for fork tests only)
    uint256 constant FEE_BPS = 100; // 1%
    uint256 constant REFUND_WINDOW = 7 * 24 * 60 * 60; // 7 days in seconds

    // ============ ACTORS ============
    address admin = makeAddr("admin");
    address feeReceiver = makeAddr("feeReceiver");
    address operator = makeAddr("operator"); // backend that calls charge
    address payer = makeAddr("payer");
    address receiver = makeAddr("receiver");
    address stranger = makeAddr("stranger");
    address seller1 = makeAddr("seller1");
    address seller2 = makeAddr("seller2");
    address seller3 = makeAddr("seller3");

    // ============ TEST WALLET FOR SIGNATURES ============
    // Known test private key for signature tests
    // Private key: 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 (Anvil default #0)
    // Address: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
    address testSigner = address(0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266);
    bytes32 constant TEST_PRIVATE_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    // Stranger private key (Anvil default #1) for testing invalid signatures
    // Private key: 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
    // Address: 0x70997970C51812dc3A010C7d01b50e0d17dc79C8
    bytes32 constant STRANGER_PRIVATE_KEY = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;

    // ============ CONTRACTS ============
    PaymentEscrow escrow;
    MockUSDC usdc;
    MockERC3009Collector mockCollector;
    PurchaseReceipt receiptContract;

    // ============ SETUP ============
    function setUp() public {
        // Deploy mock USDC (6 decimals like real USDC)
        usdc = new MockUSDC();

        // Deploy mock collector
        mockCollector = new MockERC3009Collector();

        // Deploy escrow FIRST (without receipt - use address(0) placeholder)
        // We'll deploy receipt after and update escrow's receiptContract
        escrow = new PaymentEscrow(address(usdc), FEE_BPS, feeReceiver, REFUND_WINDOW, admin, address(0));

        // Deploy PurchaseReceipt with escrow as authorized minter
        receiptContract = new PurchaseReceipt(address(escrow), "BasePay Receipt", "BPR");

        // Set receipt contract in escrow (admin = test contract)
        vm.prank(admin);
        escrow.setReceiptContract(address(receiptContract));

        // Fund payer with USDC (mint directly on mock)
        usdc.mint(payer, 10_000_000); // 10 USDC (6 decimals)

        // Fund test signer for signature tests
        usdc.mint(testSigner, 10_000_000);

        // Fund sellers with minimal USDC (for gas if needed, but they only receive)
        // Not strictly needed since they only receive, but good practice
    }

    function _oneHour() internal pure returns (uint256) {
        return 1 hours;
    }

    // ============ HAPPY PATH TESTS ============

    function testCharge_Success() public {
        // Prepare payment info
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC
            FEE_BPS,
            block.timestamp + _oneHour(),
            1,
            payer
        );

        // Prepare auth (empty for mock — mock ignores it)
        bytes memory auth = "";

        // Operator calls charge
        vm.prank(operator);

        // Expect event
        bytes32 paymentId = escrow.hashPaymentInfo(info);
        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000;
        uint256 receiverAmount = info.amount - feeAmount;

        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentCharged(paymentId, payer, receiver, info.amount, feeAmount, address(mockCollector));

        escrow.charge(info, address(mockCollector), auth);

        // Verify collector was called with correct params
        assertEq(mockCollector.lastToken(), address(usdc));
        assertEq(mockCollector.lastFrom(), payer);
        assertEq(mockCollector.lastTo(), address(escrow));
        assertEq(mockCollector.lastAmount(), info.amount);

        // Verify fee receiver got fee
        assertEq(usdc.balanceOf(feeReceiver), feeAmount);

        // Verify merchant got remainder
        assertEq(usdc.balanceOf(receiver), receiverAmount);

        // Verify paymentId marked used
        assertTrue(escrow.usedPaymentIds(paymentId));
    }

    function testCharge_ExactFeeBps() public {
        // Payer sets maxFeeBps exactly = platform feeBps
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            5_000_000, // 5 USDC
            FEE_BPS, // exactly 100 bps
            block.timestamp + _oneHour(),
            2,
            payer
        );

        // Configure mock to return the exact amount we're charging
        mockCollector.setReturnAmount(info.amount);

        vm.prank(operator);
        escrow.charge(info, address(mockCollector), "");

        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000;
        assertEq(usdc.balanceOf(feeReceiver), feeAmount);
    }

    function testCharge_MaxFeeBpsHigherThanPlatform() public {
        // Payer allows higher fee than platform charges — should work
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            500, // 5% max, platform charges 1%
            block.timestamp + _oneHour(),
            3,
            payer
        );

        vm.prank(operator);
        escrow.charge(info, address(mockCollector), "");

        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000;
        assertEq(usdc.balanceOf(feeReceiver), feeAmount);
    }

    function testCharge_ZeroFee() public {
        // Set fee to 0
        vm.prank(admin);
        escrow.setFeeBps(0);

        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, 0, block.timestamp + _oneHour(), 4, payer);

        vm.prank(operator);
        escrow.charge(info, address(mockCollector), "");

        assertEq(usdc.balanceOf(feeReceiver), 0);
        assertEq(usdc.balanceOf(receiver), info.amount);
    }

    // ============ REVERT TESTS ============

    function testCharge_Revert_ZeroAmount() public {
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            0, // zero amount
            FEE_BPS,
            block.timestamp + _oneHour(),
            5,
            payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAmount.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_ZeroReceiver() public {
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            address(0), // zero receiver
            1_000_000,
            FEE_BPS,
            block.timestamp + _oneHour(),
            6,
            payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAddress.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_ZeroPayer() public {
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            block.timestamp + _oneHour(),
            7,
            address(0) // zero payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAddress.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_ZeroCollector() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 8, payer);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidCollector.selector);
        escrow.charge(info, address(0), "");
    }

    function testCharge_Revert_Expired() public {
        // Use a fixed past timestamp to avoid underflow (Anvil starts at timestamp 1)
        // 3600 = 1 hour ago from genesis, but Anvil starts at 0 or 1
        // So use a timestamp that's definitely in the past: 0
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            0, // expired (timestamp 0 < current block.timestamp)
            9,
            payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.AuthExpired.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_MaxFeeBpsTooLow() public {
        // Payer sets maxFeeBps < platform feeBps
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            50, // 0.5% max, platform charges 1%
            block.timestamp + _oneHour(),
            10,
            payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidFeeBps.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_Replay() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 11, payer);

        // First charge succeeds
        vm.prank(operator);
        escrow.charge(info, address(mockCollector), "");

        // Second charge with same paymentId should revert
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.PaymentAlreadyUsed.selector, escrow.hashPaymentInfo(info)));
        escrow.charge(info, address(mockCollector), "");
    }

    function testCharge_Revert_CollectorReturnsWrongAmount() public {
        // Configure mock to return different amount
        mockCollector.setReturnAmount(500_000); // return less than requested

        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 12, payer);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.AmountExceedsMax.selector);
        escrow.charge(info, address(mockCollector), "");
    }

    // ============ ADMIN FUNCTION TESTS ============

    function testSetFeeBps_Success() public {
        vm.prank(admin);
        vm.expectEmit(true, true, false, false);
        emit PaymentEscrow.FeeBpsUpdated(FEE_BPS, 200);
        escrow.setFeeBps(200);

        assertEq(escrow.feeBps(), 200);
    }

    function testSetFeeBps_Revert_TooHigh() public {
        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.InvalidFeeBps.selector);
        escrow.setFeeBps(10_001); // > 100%
    }

    function testSetFeeBps_Revert_NotOwner() public {
        vm.prank(stranger);
        vm.expectRevert(); // Ownable: onlyOwner
        escrow.setFeeBps(200);
    }

    function testSetFeeReceiver_Success() public {
        address newReceiver = makeAddr("newReceiver");

        vm.prank(admin);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.FeeReceiverUpdated(feeReceiver, newReceiver);
        escrow.setFeeReceiver(newReceiver);

        assertEq(escrow.feeReceiver(), newReceiver);
    }

    function testSetFeeReceiver_Revert_ZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.InvalidFeeReceiver.selector);
        escrow.setFeeReceiver(address(0));
    }

    function testSetFeeReceiver_Revert_NotOwner() public {
        vm.prank(stranger);
        vm.expectRevert();
        escrow.setFeeReceiver(makeAddr("new"));
    }

    function testSetRefundWindow_Success() public {
        vm.prank(admin);
        vm.expectEmit(true, true, false, false);
        emit PaymentEscrow.RefundWindowUpdated(REFUND_WINDOW, 14 * 24 * 60 * 60);
        escrow.setRefundWindow(14 * 24 * 60 * 60);

        assertEq(escrow.refundWindow(), 14 * 24 * 60 * 60);
    }

    // ============ ROLE TESTS ============

    function testCharge_AnyoneCanCallWithValidAuth() public {
        // In this design, anyone can call charge (permissionless operator)
        // The security comes from: collector validates payer's signature
        // So stranger CAN call charge if they have valid auth — this is by design
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 13, payer);

        vm.prank(stranger); // stranger acts as operator
        escrow.charge(info, address(mockCollector), "");

        assertEq(usdc.balanceOf(receiver), 990_000); // 1 USDC - 1% fee
    }

    // ============ HELPERS ============

    function _makePaymentInfo(
        address _receiver,
        uint256 _amount,
        uint256 _maxFeeBps,
        uint256 _expiry,
        uint256 _nonce,
        address _payer
    ) internal pure returns (CoreLib.PaymentInfo memory) {
        return CoreLib.PaymentInfo({
            receiver: _receiver,
            amount: _amount,
            maxFeeBps: _maxFeeBps,
            expiry: _expiry,
            nonce: _nonce,
            payer: _payer,
            orderRef: bytes32(0),
            metadata: ""
        });
    }

    // ============ AUTHORIZE / CAPTURE / VOID / EXPIRE TESTS (S3) ============

    function testAuthorize_Success() public {
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC
            FEE_BPS,
            block.timestamp + _oneHour(),
            100,
            payer
        );

        mockCollector.setReturnAmount(info.amount);

        vm.prank(operator);
        bytes32 paymentId = escrow.hashPaymentInfo(info);

        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentAuthorized(
            paymentId, payer, receiver, info.amount, info.expiry, address(mockCollector)
        );

        escrow.authorize(info, address(mockCollector), "");

        // Verify collector called
        assertEq(mockCollector.lastToken(), address(usdc));
        assertEq(mockCollector.lastFrom(), payer);
        assertEq(mockCollector.lastTo(), address(escrow));
        assertEq(mockCollector.lastAmount(), info.amount);

        // Verify state
        assertEq(escrow.escrowedAmounts(paymentId), info.amount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.AUTHORIZED));
        assertEq(escrow.authorizedExpiry(paymentId), info.expiry);
        assertEq(escrow.authorizedReceiver(paymentId), receiver);
        assertEq(escrow.authorizedPayer(paymentId), payer);
        assertTrue(escrow.usedPaymentIds(paymentId));
    }

    function testAuthorize_Revert_Expired() public {
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            0, // expired
            101,
            payer
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.AuthExpired.selector);
        escrow.authorize(info, address(mockCollector), "");
    }

    function testAuthorize_Revert_Replay() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 102, payer);

        mockCollector.setReturnAmount(info.amount);

        // First authorize succeeds
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        // Second authorize with same paymentId should revert
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.PaymentAlreadyUsed.selector, escrow.hashPaymentInfo(info)));
        escrow.authorize(info, address(mockCollector), "");
    }

    function testCapture_Success_Full() public {
        // First authorize
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC
            FEE_BPS,
            block.timestamp + _oneHour(),
            103,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        uint256 captureAmount = info.amount; // full capture

        // Capture full amount
        vm.prank(operator);
        uint256 feeAmount = (captureAmount * FEE_BPS) / 10_000;
        uint256 receiverAmount = captureAmount - feeAmount;

        vm.expectEmit(true, true, false, false);
        emit PaymentEscrow.PaymentCaptured(paymentId, receiver, captureAmount, feeAmount);

        escrow.capture(paymentId, captureAmount);

        // Verify state
        assertEq(escrow.escrowedAmounts(paymentId), 0);
        assertEq(escrow.capturedAmounts(paymentId), captureAmount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));
        // Merchant portion held in escrow for refund window
        assertEq(escrow.heldForMerchant(paymentId), receiverAmount);

        // Verify fee receiver got fee
        assertEq(usdc.balanceOf(feeReceiver), feeAmount);

        // Verify merchant did NOT get remainder yet (held for refund window)
        assertEq(usdc.balanceOf(receiver), 0);

        // Verify payer balance unchanged (mock collector mints to escrow, doesn't debit payer)
        assertEq(usdc.balanceOf(payer), 10_000_000);
    }

    function testCapture_Success_Partial() public {
        // First authorize
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC authorized
            FEE_BPS,
            block.timestamp + _oneHour(),
            104,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        uint256 captureAmount = 400_000; // partial capture (0.4 USDC)

        // Capture partial amount
        vm.prank(operator);
        uint256 feeAmount = (captureAmount * FEE_BPS) / 10_000;
        uint256 receiverAmount = captureAmount - feeAmount;

        vm.expectEmit(true, true, false, false);
        emit PaymentEscrow.PaymentCaptured(paymentId, receiver, captureAmount, feeAmount);

        escrow.capture(paymentId, captureAmount);

        // Verify state - partial capture leaves remainder escrowed
        assertEq(escrow.escrowedAmounts(paymentId), 600_000); // 1M - 0.4M
        assertEq(escrow.capturedAmounts(paymentId), captureAmount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.AUTHORIZED)); // still authorized
        // Merchant portion held in escrow
        assertEq(escrow.heldForMerchant(paymentId), receiverAmount);

        // Verify fee receiver got fee
        assertEq(usdc.balanceOf(feeReceiver), feeAmount);

        // Verify merchant did NOT get remainder yet (held for refund window)
        assertEq(usdc.balanceOf(receiver), 0);
    }

    function testCapture_Revert_NotAuthorized() public {
        // Try to capture without authorizing
        bytes32 paymentId = keccak256("nonexistent");
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotAuthorized.selector);
        escrow.capture(paymentId, 1_000_000);
    }

    function testCapture_Revert_OverCapture() public {
        // First authorize
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 105, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Try to capture more than authorized
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidCaptureAmount.selector);
        escrow.capture(paymentId, 1_500_000); // > authorized amount
    }

    function testCapture_Revert_Expired() public {
        // Authorize with short expiry
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            block.timestamp, // expires now
            106,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Warp time past expiry
        vm.warp(block.timestamp + 100);

        // Try to capture after expiry
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.AuthExpired.selector);
        escrow.capture(paymentId, info.amount);
    }

    function testVoid_Success() public {
        // First authorize
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 107, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Void the authorization
        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentVoided(paymentId, payer, info.amount);

        escrow.voidPayment(paymentId);

        // Verify state
        assertEq(escrow.escrowedAmounts(paymentId), 0);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.VOIDED));

        // Verify funds returned to payer (payer had 10M, got 1M back from escrow)
        // Mock mints to escrow, then void/expire transfers from escrow to payer
        assertEq(usdc.balanceOf(payer), 11_000_000);
    }

    function testVoid_Revert_NotAuthorized() public {
        // Try to void without authorizing
        bytes32 paymentId = keccak256("nonexistent");
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotAuthorized.selector);
        escrow.voidPayment(paymentId);
    }

    function testVoid_Revert_AlreadyVoided() public {
        // First authorize
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 108, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Void once
        vm.prank(operator);
        escrow.voidPayment(paymentId);

        // Void again should revert
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.AlreadyVoided.selector);
        escrow.voidPayment(paymentId);
    }

    function testExpire_Success() public {
        // First authorize
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            block.timestamp, // expires now
            109,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Warp time past expiry
        vm.warp(block.timestamp + 100);

        // Expire (permissionless - anyone can call)
        vm.prank(stranger); // stranger calls expire
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentExpired(paymentId, payer, info.amount);

        escrow.expire(paymentId);

        // Verify state
        assertEq(escrow.escrowedAmounts(paymentId), 0);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.EXPIRED));

        // Verify funds returned to payer (payer had 10M, got 1M back from escrow)
        // Mock mints to escrow, then void/expire transfers from escrow to payer
        assertEq(usdc.balanceOf(payer), 11_000_000);
    }

    function testExpire_Revert_NotExpired() public {
        // First authorize with future expiry
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 110, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Try to expire before expiry
        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.NotExpired.selector);
        escrow.expire(paymentId);
    }

    function testExpire_Revert_NotAuthorized() public {
        // Try to expire without authorizing
        bytes32 paymentId = keccak256("nonexistent");
        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.NotAuthorized.selector);
        escrow.expire(paymentId);
    }

    function testExpire_Revert_AlreadyExpired() public {
        // First authorize with short expiry
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000,
            FEE_BPS,
            block.timestamp, // expires now
            111,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Warp time past expiry
        vm.warp(block.timestamp + 100);

        // Expire once
        vm.prank(stranger);
        escrow.expire(paymentId);

        // Expire again should revert
        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.AlreadyVoided.selector); // uses AlreadyVoided for both voided/expired
        escrow.expire(paymentId);
    }

    // ============ REFUND TESTS (S4) ============

    function testRefund_Success_Full() public {
        // Authorize -> Capture full -> Refund full (merchant portion only)
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC
            FEE_BPS,
            block.timestamp + _oneHour(),
            200,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Verify captured
        assertEq(escrow.capturedAmounts(paymentId), info.amount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));
        assertGt(escrow.capturedTimestamp(paymentId), 0);

        // Refund merchant portion only (full amount minus fee)
        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000; // 10,000
        uint256 merchantPortion = info.amount - feeAmount; // 990,000

        vm.prank(operator); // permissionless
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentRefunded(paymentId, payer, merchantPortion);

        escrow.refund(paymentId, merchantPortion);

        // Verify state
        assertEq(escrow.refundedAmounts(paymentId), merchantPortion);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.REFUNDED));

        // Verify payer got refund (payer had 10M, got merchant portion back from escrow)
        assertEq(usdc.balanceOf(payer), 10_000_000 + merchantPortion);
    }

    function testRefund_Success_Partial() public {
        // Authorize -> Capture full -> Refund partial
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 201, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Refund partial (0.3 USDC of merchant portion)
        uint256 refundAmount = 300_000;
        vm.prank(stranger); // permissionless
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentRefunded(paymentId, payer, refundAmount);

        escrow.refund(paymentId, refundAmount);

        // Verify state - still CAPTURED (not fully refunded)
        assertEq(escrow.refundedAmounts(paymentId), refundAmount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));

        // Verify payer got partial refund
        assertEq(usdc.balanceOf(payer), 10_000_000 + refundAmount);
    }

    function testRefund_MultiplePartial() public {
        // Authorize -> Capture full -> Multiple partial refunds until fully refunded
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 202, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000; // 10,000
        uint256 merchantPortion = info.amount - feeAmount; // 990,000

        // First partial refund (0.3 USDC)
        vm.prank(operator);
        escrow.refund(paymentId, 300_000);
        assertEq(escrow.refundedAmounts(paymentId), 300_000);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));

        // Second partial refund (0.4 USDC)
        vm.prank(stranger);
        escrow.refund(paymentId, 400_000);
        assertEq(escrow.refundedAmounts(paymentId), 700_000);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));

        // Third partial refund (0.29 USDC) - completes merchant portion refund
        vm.prank(payer);
        escrow.refund(paymentId, 290_000);
        assertEq(escrow.refundedAmounts(paymentId), merchantPortion);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.REFUNDED));

        // Verify payer got full merchant portion refund
        assertEq(usdc.balanceOf(payer), 10_000_000 + merchantPortion);
    }

    function testRefund_Revert_NotCaptured() public {
        // Try to refund without capturing (AUTHORIZED state)
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 203, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Try to refund from AUTHORIZED state
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotCaptured.selector);
        escrow.refund(paymentId, info.amount);
    }

    function testRefund_Revert_WindowExpired() public {
        // Authorize -> Capture -> Warp past refund window -> Try refund
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 204, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Warp past refund window (7 days + 1 second)
        vm.warp(block.timestamp + REFUND_WINDOW + 1);

        // Try to refund after window
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.RefundWindowExpired.selector);
        escrow.refund(paymentId, info.amount);
    }

    function testRefund_Revert_OverRefund() public {
        // Authorize -> Capture -> Try to refund more than captured
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 205, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Try to refund more than captured
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.RefundExceedsCaptured.selector);
        escrow.refund(paymentId, info.amount + 1);
    }

    function testRefund_Revert_ZeroAmount() public {
        // Authorize -> Capture -> Try to refund zero
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 206, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Try to refund zero
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAmount.selector);
        escrow.refund(paymentId, 0);
    }

    function testRefund_Revert_AlreadyFullyRefunded() public {
        // Authorize -> Capture -> Full refund (merchant portion) -> Try to refund again
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 207, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000; // 10,000
        uint256 merchantPortion = info.amount - feeAmount; // 990,000

        // Full refund (merchant portion only)
        vm.prank(operator);
        escrow.refund(paymentId, merchantPortion);

        // Verify status is REFUNDED
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.REFUNDED));

        // Try to refund again (status is now REFUNDED, not CAPTURED)
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotCaptured.selector); // REFUNDED != CAPTURED
        escrow.refund(paymentId, 100_000);
    }

    function testRefund_PartialCaptureThenRefund() public {
        // Authorize -> Full capture -> Partial refund of merchant portion
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 208, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Full capture
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        assertEq(escrow.capturedAmounts(paymentId), info.amount);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));

        // Calculate merchant portion
        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000; // 10,000
        uint256 merchantPortion = info.amount - feeAmount; // 990,000

        // Partial refund of merchant portion (0.3 USDC)
        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentRefunded(paymentId, payer, 300_000);

        escrow.refund(paymentId, 300_000);

        assertEq(escrow.refundedAmounts(paymentId), 300_000);
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED)); // partial refund, still captured
        assertEq(escrow.heldForMerchant(paymentId), merchantPortion); // held amount unchanged
    }

    // ============ SPLIT TESTS (S5) ============

    function testSplit_Success_Full() public {
        _testSplit_Basic();
    }

    function _testSplit_Basic() internal {
        // Authorize -> Capture -> Split full merchant portion among 3 recipients
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_000, // 1 USDC
            FEE_BPS,
            block.timestamp + _oneHour(),
            300,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        // Capture full
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Calculate merchant portion
        uint256 feeAmount = (info.amount * FEE_BPS) / 10_000;
        uint256 merchantPortion = info.amount - feeAmount; // 990,000

        // Split among 3 recipients: 30% (297,000), 30% (297,000), 40% (396,000)
        address[] memory recipients = new address[](3);
        recipients[0] = seller1;
        recipients[1] = seller2;
        recipients[2] = seller3;
        uint256[] memory bps = new uint256[](3);
        bps[0] = 3000;
        bps[1] = 3000;
        bps[2] = 4000;
        bytes32[] memory metadata = new bytes32[](3);
        metadata[0] = keccak256("item1");
        metadata[1] = keccak256("item2");
        metadata[2] = keccak256("item3");

        // Track balances before
        uint256 seller1Before = usdc.balanceOf(seller1);
        uint256 seller2Before = usdc.balanceOf(seller2);
        uint256 seller3Before = usdc.balanceOf(seller3);

        // Operator (merchant) calls split
        vm.prank(operator);
        uint256[] memory expectedAmounts = new uint256[](3);
        expectedAmounts[0] = 297_000;
        expectedAmounts[1] = 297_000;
        expectedAmounts[2] = 396_000;

        vm.expectEmit(true, true, false, true);
        emit PaymentEscrow.PaymentSplit(paymentId, recipients, bps, expectedAmounts, metadata, merchantPortion);

        escrow.split(paymentId, recipients, bps, metadata);

        // Verify balances
        assertEq(usdc.balanceOf(seller1), seller1Before + 297_000);
        assertEq(usdc.balanceOf(seller2), seller2Before + 297_000);
        assertEq(usdc.balanceOf(seller3), seller3Before + 396_000);

        // Verify stored shares
        _verifySplitShares(paymentId);
        assertEq(escrow.splitAmounts(paymentId), merchantPortion);
    }

    function _verifySplitShares(bytes32 paymentId) internal view {
        (address rec0, uint256 bps0, bytes32 meta0) = escrow.splitShares(paymentId, 0);
        assertEq(rec0, seller1);
        assertEq(bps0, 3000);
        assertEq(meta0, keccak256("item1"));

        (address rec1, uint256 bps1, bytes32 meta1) = escrow.splitShares(paymentId, 1);
        assertEq(rec1, seller2);
        assertEq(bps1, 3000);
        assertEq(meta1, keccak256("item2"));

        (address rec2, uint256 bps2, bytes32 meta2) = escrow.splitShares(paymentId, 2);
        assertEq(rec2, seller3);
        assertEq(bps2, 4000);
        assertEq(meta2, keccak256("item3"));
    }

    function testSplit_Success_RemainderToLast() public {
        // Test that last recipient gets exact remainder (no dust)
        CoreLib.PaymentInfo memory info = _makePaymentInfo(
            receiver,
            1_000_001, // 1 USDC + 1 wei (odd amount)
            FEE_BPS,
            block.timestamp + _oneHour(),
            301,
            payer
        );

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Fee = 1000001 * 100 / 10000 = 10000 (integer division)
        // Merchant portion = 1000001 - 10000 = 990001
        uint256 merchantPortion = 990001;

        // Split 3333, 3333, 3334 = 10000
        address[] memory recipients = new address[](3);
        recipients[0] = seller1;
        recipients[1] = seller2;
        recipients[2] = seller3;
        uint256[] memory bps = new uint256[](3);
        bps[0] = 3333;
        bps[1] = 3333;
        bps[2] = 3334;
        bytes32[] memory metadata = new bytes32[](3);

        vm.prank(operator);
        escrow.split(paymentId, recipients, bps, metadata);

        // MATH: 990001 * 3333 / 10000 = 329967 (integer division rounds down)
        // Last gets remainder: 990001 - 329967 - 329967 = 330067
        assertEq(usdc.balanceOf(seller1), 329_967);
        assertEq(usdc.balanceOf(seller2), 329_967);
        assertEq(usdc.balanceOf(seller3), 330_067);

        // Total = 990001 (exact, no dust)
        assertEq(usdc.balanceOf(seller1) + usdc.balanceOf(seller2) + usdc.balanceOf(seller3), merchantPortion);
    }

    function testSplit_Revert_NotCaptured() public {
        // Try to split from AUTHORIZED state
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 302, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);

        address[] memory recipients = new address[](1);
        recipients[0] = seller1;
        uint256[] memory bps = new uint256[](1);
        bps[0] = 10_000;
        bytes32[] memory metadata = new bytes32[](1);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotCaptured.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Revert_EmptyShares() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 303, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        address[] memory recipients = new address[](0);
        uint256[] memory bps = new uint256[](0);
        bytes32[] memory metadata = new bytes32[](0);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidSplitShares.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Revert_ZeroBps() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 304, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        address[] memory recipients = new address[](2);
        recipients[0] = seller1;
        recipients[1] = seller2;
        uint256[] memory bps = new uint256[](2);
        bps[0] = 0; // zero bps
        bps[1] = 10_000;
        bytes32[] memory metadata = new bytes32[](2);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidSplitShares.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Revert_ZeroAddress() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 305, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        address[] memory recipients = new address[](1);
        recipients[0] = address(0); // zero address
        uint256[] memory bps = new uint256[](1);
        bps[0] = 10_000;
        bytes32[] memory metadata = new bytes32[](1);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAddress.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Revert_SumNot10000() public {
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 306, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Sum = 9000 (not 10000)
        address[] memory recipients = new address[](2);
        recipients[0] = seller1;
        recipients[1] = seller2;
        uint256[] memory bps = new uint256[](2);
        bps[0] = 4000;
        bps[1] = 5000;
        bytes32[] memory metadata = new bytes32[](2);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidSplitShares.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Revert_SplitWindowExpired() public {
        // Set split window to 1 hour
        vm.prank(admin);
        escrow.setSplitWindow(1 hours);

        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 307, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        // Warp past split window
        vm.warp(block.timestamp + 1 hours + 1);

        address[] memory recipients = new address[](1);
        recipients[0] = seller1;
        uint256[] memory bps = new uint256[](1);
        bps[0] = 10_000;
        bytes32[] memory metadata = new bytes32[](1);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.SplitWindowExpired.selector);
        escrow.split(paymentId, recipients, bps, metadata);
    }

    function testSplit_Fuzz_ExactBpsMath() public {
        // Fuzz test: random bps arrays summing to 10000, verify exact math
        // This is a placeholder - actual fuzz test would use vm.assume or Foundry fuzz
        // For now, test a few edge cases manually

        // Case 1: 2 recipients, 5000 each
        CoreLib.PaymentInfo memory info =
            _makePaymentInfo(receiver, 1_000_000, FEE_BPS, block.timestamp + _oneHour(), 308, payer);

        mockCollector.setReturnAmount(info.amount);
        vm.prank(operator);
        escrow.authorize(info, address(mockCollector), "");

        bytes32 paymentId = escrow.hashPaymentInfo(info);
        vm.prank(operator);
        escrow.capture(paymentId, info.amount);

        uint256 merchantPortion = 990_000;

        address[] memory recipients = new address[](2);
        recipients[0] = seller1;
        recipients[1] = seller2;
        uint256[] memory bps = new uint256[](2);
        bps[0] = 5000;
        bps[1] = 5000;
        bytes32[] memory metadata = new bytes32[](2);

        vm.prank(operator);
        escrow.split(paymentId, recipients, bps, metadata);

        // Each gets 495,000
        assertEq(usdc.balanceOf(seller1), 495_000);
        assertEq(usdc.balanceOf(seller2), 495_000);
        assertEq(usdc.balanceOf(seller1) + usdc.balanceOf(seller2), merchantPortion);
    }

    // ============ PAYOUT TESTS (S6) ============

    function testPayout_Success_Basic() public {
        // Fund contract with USDC
        usdc.mint(address(escrow), 1_000_000); // 1 USDC

        address[] memory recipients = new address[](3);
        recipients[0] = seller1;
        recipients[1] = seller2;
        recipients[2] = seller3;

        uint256[] memory amounts = new uint256[](3);
        amounts[0] = 300_000;
        amounts[1] = 400_000;
        amounts[2] = 200_000;

        // Track balances before
        uint256 seller1Before = usdc.balanceOf(seller1);
        uint256 seller2Before = usdc.balanceOf(seller2);
        uint256 seller3Before = usdc.balanceOf(seller3);

        // Admin calls payout
        vm.prank(admin);
        vm.expectEmit(true, true, false, true);
        emit PaymentEscrow.BatchPayout(admin, recipients, amounts, 900_000);

        escrow.payout(recipients, amounts);

        // Verify balances
        assertEq(usdc.balanceOf(seller1), seller1Before + 300_000);
        assertEq(usdc.balanceOf(seller2), seller2Before + 400_000);
        assertEq(usdc.balanceOf(seller3), seller3Before + 200_000);
        assertEq(usdc.balanceOf(address(escrow)), 100_000); // remaining
    }

    function testPayout_Success_MaxBatchSize() public {
        // Fund contract
        usdc.mint(address(escrow), 10_000_000); // 10 USDC

        // Create 100 recipients (MAX_BATCH_SIZE)
        address[] memory recipients = new address[](100);
        uint256[] memory amounts = new uint256[](100);

        for (uint256 i = 0; i < 100; i++) {
            // Use unique addresses derived from index
            recipients[i] = address(uint160(uint256(i) + 0x1234));
            amounts[i] = 50_000; // 0.05 USDC each = 5 USDC total
        }

        vm.prank(admin);
        escrow.payout(recipients, amounts);

        // Verify first recipient got paid
        assertEq(usdc.balanceOf(recipients[0]), 50_000);
        assertEq(usdc.balanceOf(recipients[99]), 50_000);
    }

    function testPayout_Revert_LengthMismatch() public {
        address[] memory recipients = new address[](3);
        recipients[0] = seller1;
        recipients[1] = seller2;
        recipients[2] = seller3;

        uint256[] memory amounts = new uint256[](2); // mismatch
        amounts[0] = 100_000;
        amounts[1] = 200_000;

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.InvalidBatchLength.selector);
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_EmptyArrays() public {
        address[] memory recipients = new address[](0);
        uint256[] memory amounts = new uint256[](0);

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.InvalidBatchLength.selector);
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_ExceedsMaxBatchSize() public {
        // Create 101 recipients (exceeds MAX_BATCH_SIZE = 100)
        address[] memory recipients = new address[](101);
        uint256[] memory amounts = new uint256[](101);

        for (uint256 i = 0; i < 101; i++) {
            recipients[i] = address(uint160(uint256(i) + 0x5678));
            amounts[i] = 10_000;
        }

        usdc.mint(address(escrow), 2_000_000);

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.BatchSizeExceeded.selector);
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_ZeroAddress() public {
        address[] memory recipients = new address[](2);
        recipients[0] = seller1;
        recipients[1] = address(0); // zero address

        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 100_000;
        amounts[1] = 200_000;

        usdc.mint(address(escrow), 1_000_000);

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.ZeroAddress.selector);
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_ZeroAmount() public {
        address[] memory recipients = new address[](2);
        recipients[0] = seller1;
        recipients[1] = seller2;

        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 100_000;
        amounts[1] = 0; // zero amount

        usdc.mint(address(escrow), 1_000_000);

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.ZeroAmount.selector);
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_NotOwner() public {
        address[] memory recipients = new address[](1);
        recipients[0] = seller1;

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 100_000;

        usdc.mint(address(escrow), 1_000_000);

        // Operator (not owner) tries to call
        vm.prank(operator);
        vm.expectRevert(); // Ownable: onlyOwner
        escrow.payout(recipients, amounts);
    }

    function testPayout_Revert_InsufficientBalance() public {
        address[] memory recipients = new address[](1);
        recipients[0] = seller1;

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 1_000_000; // more than contract has

        usdc.mint(address(escrow), 500_000); // only 0.5 USDC

        vm.prank(admin);
        vm.expectRevert(PaymentEscrow.InsufficientBalance.selector);
        escrow.payout(recipients, amounts);
    }

    // ============ SPEND PERMISSION TESTS (S7) ============

    // Helper to create EIP-712 signature for charge
    function _makeChargeSignature(bytes32 permissionId, address chargeReceiver, uint256 amount, uint256 periodStart)
        internal
        returns (bytes memory)
    {
        // Must match contract's DOMAIN_SEPARATOR and CHARGE_TYPEHASH
        bytes32 DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("BasePay SpendPermission")),
                keccak256(bytes("1")),
                84532,
                address(escrow)
            )
        );
        bytes32 CHARGE_TYPEHASH =
            keccak256("Charge(bytes32 permissionId,address receiver,uint256 amount,uint256 periodStart)");
        bytes32 structHash = keccak256(abi.encode(CHARGE_TYPEHASH, permissionId, chargeReceiver, amount, periodStart));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));

        // Sign with known test private key (Anvil default #0)
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(uint256(TEST_PRIVATE_KEY), digest);
        return abi.encodePacked(r, s, v);
    }

    function _makeChargeSignatureWithKey(
        bytes32 permissionId,
        address chargeReceiver,
        uint256 amount,
        uint256 periodStart,
        bytes32 privateKey
    ) internal returns (bytes memory) {
        // Must match contract's DOMAIN_SEPARATOR and CHARGE_TYPEHASH
        bytes32 DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("BasePay SpendPermission")),
                keccak256(bytes("1")),
                84532,
                address(escrow)
            )
        );
        bytes32 CHARGE_TYPEHASH =
            keccak256("Charge(bytes32 permissionId,address receiver,uint256 amount,uint256 periodStart)");
        bytes32 structHash = keccak256(abi.encode(CHARGE_TYPEHASH, permissionId, chargeReceiver, amount, periodStart));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));

        // Sign with provided private key
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(uint256(privateKey), digest);
        return abi.encodePacked(r, s, v);
    }

    function _createSpendPermission(
        address account,
        uint160 allowance,
        uint48 period,
        uint48 start,
        uint48 end,
        uint256 salt
    ) internal returns (bytes32 permissionId) {
        vm.prank(account);
        permissionId = escrow.createSpendPermission(account, allowance, period, start, end, salt);
    }

    // ---- Happy Path Tests ----

    function testCreateSpendPermission_Success() public {
        uint48 start = uint48(block.timestamp + 1 hours);
        uint48 end = uint48(block.timestamp + 365 days);

        // The return value, event, and storage must use the same token-bound permission ID.
        bytes32 expectedId = keccak256(
            abi.encode(
                payer, address(escrow), address(usdc), uint160(100_000_000), uint48(30 days), start, end, uint256(1)
            )
        );
        vm.expectEmit(true, true, true, true, address(escrow));
        emit PaymentEscrow.SpendPermissionCreated(
            expectedId, payer, address(escrow), address(usdc), 100_000_000, 30 days, start, end
        );

        vm.prank(payer);
        bytes32 permissionId = escrow.createSpendPermission(payer, 100_000_000, 30 days, start, end, 1);
        assertEq(permissionId, expectedId);

        // Verify permission stored - unpack struct from mapping
        (address acc, address spender, address token, uint160 allow, uint48 per, uint48 st, uint48 en, uint256 sa,) =
            escrow.spendPermissions(permissionId);
        assertEq(acc, payer);
        assertEq(spender, address(escrow));
        assertEq(token, address(usdc));
        assertEq(allow, 100_000_000);
        assertEq(per, 30 days);
        assertEq(st, start);
        assertEq(en, end);
        assertEq(sa, 1);

        assertEq(escrow.chargedThisPeriod(permissionId), 0);
        assertEq(escrow.lastChargeTimestamp(permissionId), 0);
        assertFalse(escrow.revoked(permissionId));
    }

    function testCreateSpendPermission_OwnerCanCreateForOther() public {
        vm.prank(admin);
        bytes32 permissionId = escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 2
        );

        (address acc,,,,,,,,) = escrow.spendPermissions(permissionId);
        assertEq(acc, payer);
    }

    // ---- Revert Tests ----

    function testCreateSpendPermission_Revert_ZeroAllowance() public {
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.InvalidAllowance.selector);
        escrow.createSpendPermission(
            payer, 0, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 1
        );
    }

    function testCreateSpendPermission_Revert_ZeroPeriod() public {
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.InvalidPeriod.selector);
        escrow.createSpendPermission(
            payer, 100_000_000, 0, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 1
        );
    }

    function testCreateSpendPermission_Revert_PastStart() public {
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.InvalidExpiry.selector);
        // Use 0 (genesis) which is < block.timestamp (Anvil starts at 0 or 1)
        escrow.createSpendPermission(payer, 100_000_000, 30 days, 0, uint48(block.timestamp + 365 days), 1);
    }

    function testCreateSpendPermission_Revert_EndBeforeStart() public {
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.InvalidExpiry.selector);
        escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 2 hours), uint48(block.timestamp + 1 hours), 1
        );
    }

    function testCreateSpendPermission_Revert_DurationTooShort() public {
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.DurationTooShort.selector);
        // Period 30 days but duration only 1 hour
        escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 2 hours), 1
        );
    }

    function testCreateSpendPermission_Revert_StrangerCannotCreate() public {
        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.OnlySpender.selector);
        escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 1
        );
    }

    function testCreateSpendPermission_Revert_DuplicateSalt() public {
        // First create
        vm.prank(payer);
        escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 1
        );

        // Second with same salt should fail (same permissionId)
        vm.prank(payer);
        vm.expectRevert(PaymentEscrow.InvalidAllowance.selector); // already exists check
        escrow.createSpendPermission(
            payer, 100_000_000, 30 days, uint48(block.timestamp + 1 hours), uint48(block.timestamp + 365 days), 1
        );
    }

    // ---- Charge Tests ----

    function testChargeOnSpendPermission_Success() public {
        // Create permission for testSigner (who has known private key)
        uint160 allowance = 100_000_000; // 100 USDC
        uint48 period = 30 days;
        uint48 start = uint48(block.timestamp);
        uint48 end = uint48(block.timestamp + 365 days);
        uint256 salt = 10;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        // Fund testSigner with USDC and approve escrow to spend
        usdc.mint(testSigner, 100_000_000); // 100 USDC
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Charge within allowance
        uint256 amount = 50_000_000; // 50 USDC

        // Calculate period start
        uint256 periodStart = start + ((block.timestamp - start) / period) * period;

        // Create signature from testSigner (known private key)
        bytes memory signature = _makeChargeSignature(permissionId, receiver, amount, periodStart);

        // Operator calls charge (permissionless operator)
        vm.prank(operator);

        // Expect event
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.SpendPermissionCharged(permissionId, testSigner, receiver, amount, periodStart);

        escrow.chargeOnSpendPermission(permissionId, receiver, amount, signature);

        // Verify state
        assertEq(escrow.chargedThisPeriod(permissionId), amount);
        assertEq(escrow.lastChargeTimestamp(permissionId), periodStart);

        // Verify balances: fee + receiver amount
        uint256 feeAmount = (amount * FEE_BPS) / 10_000; // 1% = 500,000
        uint256 receiverAmount = amount - feeAmount; // 49,500,000

        assertEq(usdc.balanceOf(feeReceiver), feeAmount);
        assertEq(usdc.balanceOf(receiver), receiverAmount);
        // setUp mints 10M + test mints 100M = 110M total before charge
        assertEq(usdc.balanceOf(testSigner), 110_000_000 - amount);
    }

    function testChargeOnSpendPermission_MultipleChargesSamePeriod() public {
        // Create permission for testSigner
        uint160 allowance = 100_000_000; // 100 USDC
        uint48 period = 30 days;
        uint48 start = uint48(block.timestamp);
        uint48 end = uint48(block.timestamp + 365 days);
        uint256 salt = 11;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        usdc.mint(testSigner, 100_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        uint256 amount1 = 30_000_000;
        uint256 amount2 = 40_000_000;
        uint256 periodStart = block.timestamp; // current period

        // First charge
        bytes memory sig1 = _makeChargeSignature(permissionId, receiver, amount1, periodStart);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount1, sig1);

        // Second charge same period
        bytes memory sig2 = _makeChargeSignature(permissionId, seller1, amount2, periodStart);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, seller1, amount2, sig2);

        // Verify total charged in period
        assertEq(escrow.chargedThisPeriod(permissionId), amount1 + amount2);
    }

    function testChargeOnSpendPermission_NewPeriodResetsAllowance() public {
        // Create permission with short period for testing
        uint160 allowance = 100_000_000; // 100 USDC
        uint48 period = 1 hours; // 1 hour period
        uint48 start = uint48(vm.getBlockTimestamp());
        uint48 end = uint48(vm.getBlockTimestamp() + 10 days);
        uint256 salt = 12;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        usdc.mint(testSigner, 200_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Charge in first period
        uint256 amount1 = 80_000_000;
        uint256 periodStart1 = vm.getBlockTimestamp();
        bytes memory sig1 = _makeChargeSignature(permissionId, receiver, amount1, periodStart1);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount1, sig1);

        assertEq(escrow.chargedThisPeriod(permissionId), amount1);

        // Warp to next period
        vm.warp(vm.getBlockTimestamp() + 1 hours + 1);

        // Charge in second period - should reset
        uint256 amount2 = 50_000_000;
        uint256 periodStart2 = start + ((vm.getBlockTimestamp() - start) / period) * period;
        bytes memory sig2 = _makeChargeSignature(permissionId, seller1, amount2, periodStart2);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, seller1, amount2, sig2);

        // Should only track amount2 in new period
        assertEq(escrow.chargedThisPeriod(permissionId), amount2);
        assertEq(escrow.lastChargeTimestamp(permissionId), periodStart2);
    }

    // ---- Charge Revert Tests ----

    function testChargeOnSpendPermission_Revert_PermissionNotFound() public {
        bytes32 fakeId = keccak256("fake");
        bytes memory sig = _makeChargeSignature(fakeId, receiver, 1_000_000, block.timestamp);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.PermissionNotFound.selector);
        escrow.chargeOnSpendPermission(fakeId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_Revoked() public {
        // Create then revoke
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 20
        );

        vm.prank(testSigner);
        escrow.revokeSpendPermission(permissionId);

        bytes memory sig = _makeChargeSignature(permissionId, receiver, 1_000_000, block.timestamp);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.PermissionRevoked.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_Expired() public {
        // Create with end in future, then warp past it
        // Use testSigner who has known private key
        // Period = 1 hour, start = now, end = 2 hours from now (duration >= period)
        uint48 start = uint48(vm.getBlockTimestamp());
        uint48 end = start + 2 hours;
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, 100_000_000, 1 hours, start, end, 21);

        usdc.mint(testSigner, 1_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Warp past the permission end
        vm.warp(uint256(end) + 1 hours);

        bytes memory sig = _makeChargeSignature(permissionId, receiver, 1_000_000, _calcPeriodStart(start, 1 hours));

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.PermissionExpired.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_NotStarted() public {
        // Create with future start
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp + 1 days), uint48(block.timestamp + 365 days), 22
        );

        bytes memory sig = _makeChargeSignature(permissionId, receiver, 1_000_000, block.timestamp);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.NotInPeriod.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_ExceedsAllowance() public {
        // Create permission
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 23
        );

        usdc.mint(testSigner, 2_000_000);

        // Charge more than allowance
        uint256 amount = 150_000_000; // > 100 USDC allowance
        uint256 periodStart = block.timestamp;
        bytes memory sig = _makeChargeSignature(permissionId, receiver, amount, periodStart);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ExceedsPeriodAllowance.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount, sig);
    }

    function testChargeOnSpendPermission_Revert_ExceedsPeriodAllowance_Cumulative() public {
        // Create permission
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 24
        );

        usdc.mint(testSigner, 100_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // First charge: 60 USDC
        uint256 amount1 = 60_000_000;
        uint256 periodStart = block.timestamp;
        bytes memory sig1 = _makeChargeSignature(permissionId, receiver, amount1, periodStart);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount1, sig1);

        // Second charge: 50 USDC (total would be 110 > 100 allowance)
        uint256 amount2 = 50_000_000;
        bytes memory sig2 = _makeChargeSignature(permissionId, seller1, amount2, periodStart);
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ExceedsPeriodAllowance.selector);
        escrow.chargeOnSpendPermission(permissionId, seller1, amount2, sig2);
    }

    function testChargeOnSpendPermission_Revert_InvalidSignature() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 25
        );

        usdc.mint(testSigner, 1_000_000);

        // Signature from stranger (not testSigner) - use a different private key
        uint256 periodStart = block.timestamp;
        bytes memory sig =
            _makeChargeSignatureWithKey(permissionId, receiver, 1_000_000, periodStart, STRANGER_PRIVATE_KEY);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidSignature.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_WrongSigner() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 26
        );

        usdc.mint(testSigner, 1_000_000);

        // Create signature with wrong permissionId (malformed)
        uint256 periodStart = block.timestamp;
        bytes32 wrongId = keccak256("wrong");
        bytes memory sig = _makeChargeSignature(wrongId, receiver, 1_000_000, periodStart);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidSignature.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 1_000_000, sig);
    }

    function testChargeOnSpendPermission_Revert_ZeroAmount() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 27
        );

        usdc.mint(testSigner, 1_000_000);

        uint256 periodStart = block.timestamp;
        bytes memory sig = _makeChargeSignature(permissionId, receiver, 0, periodStart);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.ZeroAmount.selector);
        escrow.chargeOnSpendPermission(permissionId, receiver, 0, sig);
    }

    function testChargeOnSpendPermission_Revert_ZeroReceiver() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 28
        );

        usdc.mint(testSigner, 1_000_000);

        uint256 periodStart = block.timestamp;
        bytes memory sig = _makeChargeSignature(permissionId, address(0), 1_000_000, periodStart);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.InvalidReceiver.selector);
        escrow.chargeOnSpendPermission(permissionId, address(0), 1_000_000, sig);
    }

    // ---- Revoke Tests ----

    function testRevokeSpendPermission_Success_ByPayer() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 30
        );

        vm.prank(testSigner);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.SpendPermissionRevoked(permissionId, testSigner);
        escrow.revokeSpendPermission(permissionId);

        assertTrue(escrow.revoked(permissionId));
    }

    function testRevokeSpendPermission_Success_ByOwner() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 31
        );

        vm.prank(admin);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.SpendPermissionRevoked(permissionId, admin);
        escrow.revokeSpendPermission(permissionId);

        assertTrue(escrow.revoked(permissionId));
    }

    function testRevokeSpendPermission_Revert_NotFound() public {
        bytes32 fakeId = keccak256("fake");
        vm.prank(testSigner);
        vm.expectRevert(PaymentEscrow.PermissionNotFound.selector);
        escrow.revokeSpendPermission(fakeId);
    }

    function testRevokeSpendPermission_Revert_AlreadyRevoked() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 32
        );

        vm.prank(testSigner);
        escrow.revokeSpendPermission(permissionId);

        vm.prank(testSigner);
        vm.expectRevert(PaymentEscrow.PermissionRevoked.selector);
        escrow.revokeSpendPermission(permissionId);
    }

    function testRevokeSpendPermission_Revert_StrangerCannotRevoke() public {
        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(
            testSigner, 100_000_000, 30 days, uint48(block.timestamp), uint48(block.timestamp + 365 days), 33
        );

        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.OnlySpender.selector);
        escrow.revokeSpendPermission(permissionId);
    }

    // ---- Fuzz Test ----

    function testChargeOnSpendPermission_Fuzz_PeriodMath() public {
        // Test period boundary calculations
        uint160 allowance = 100_000_000;
        uint48 period = 24 hours;
        uint48 start = uint48(vm.getBlockTimestamp());
        uint48 end = start + 10 days;
        uint256 salt = 100;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        usdc.mint(testSigner, 100_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Charge at exact period boundary
        vm.warp(uint256(start) + period);
        uint256 periodStart = _calcPeriodStart(start, period);
        assertEq(periodStart, uint256(start) + period);

        uint256 amount = 50_000_000;
        bytes memory sig = _makeChargeSignature(permissionId, receiver, amount, periodStart);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount, sig);

        assertEq(escrow.chargedThisPeriod(permissionId), amount);
        assertEq(escrow.lastChargeTimestamp(permissionId), periodStart);
    }

    function _calcPeriodStart(uint48 start, uint48 period) internal view returns (uint256) {
        return start + ((vm.getBlockTimestamp() - start) / period) * period;
    }

    // ---- Integration Tests ----

    function testSpendPermission_FullLifecycle_Period1And2() public {
        uint160 allowance = 100_000_000;
        uint48 period = 30 days;
        // WHY use the cheatcode: via-IR can reuse or recompute block.timestamp across vm.warp.
        uint48 start = uint48(vm.getBlockTimestamp());
        uint48 end = start + 365 days;
        uint256 salt = 200;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        usdc.mint(testSigner, 150_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Period 1: 40 USDC
        uint256 amount1 = 40_000_000;
        uint256 periodStart1 = start;
        bytes memory sig1 = _makeChargeSignature(permissionId, receiver, amount1, periodStart1);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, receiver, amount1, sig1);

        // Period 2: warp to next period
        vm.warp(uint256(start) + period + 1);
        uint256 amount2 = 60_000_000;
        uint256 periodStart2 = _calcPeriodStart(start, period);
        assertEq(periodStart2, uint256(start) + period);
        bytes memory sig2 = _makeChargeSignature(permissionId, seller1, amount2, periodStart2);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, seller1, amount2, sig2);

        assertEq(escrow.lastChargeTimestamp(permissionId), periodStart2);
        assertEq(escrow.chargedThisPeriod(permissionId), amount2);
    }

    function testSpendPermission_FullLifecycle_Period3AndRevoke() public {
        uint160 allowance = 100_000_000;
        uint48 period = 30 days;
        uint48 start = uint48(vm.getBlockTimestamp());
        uint48 end = uint48(vm.getBlockTimestamp() + 365 days);
        uint256 salt = 201;

        vm.prank(testSigner);
        bytes32 permissionId = escrow.createSpendPermission(testSigner, allowance, period, start, end, salt);

        usdc.mint(testSigner, 150_000_000);
        vm.prank(testSigner);
        usdc.approve(address(escrow), type(uint256).max);

        // Period 1
        vm.prank(operator);
        escrow.chargeOnSpendPermission(
            permissionId,
            receiver,
            40_000_000,
            _makeChargeSignature(permissionId, receiver, 40_000_000, vm.getBlockTimestamp())
        );

        // Period 2
        vm.warp(vm.getBlockTimestamp() + 30 days + 1);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(
            permissionId,
            seller1,
            60_000_000,
            _makeChargeSignature(permissionId, seller1, 60_000_000, _calcPeriodStart(start, period))
        );

        // Period 3
        vm.warp(vm.getBlockTimestamp() + 30 days + 1);
        uint256 periodStart3 = _calcPeriodStart(start, period);
        bytes memory sig3 = _makeChargeSignature(permissionId, seller2, 30_000_000, periodStart3);
        vm.prank(operator);
        escrow.chargeOnSpendPermission(permissionId, seller2, 30_000_000, sig3);

        assertEq(escrow.lastChargeTimestamp(permissionId), periodStart3);
        assertEq(escrow.chargedThisPeriod(permissionId), 30_000_000);

        // Revoke
        vm.prank(testSigner);
        escrow.revokeSpendPermission(permissionId);

        // Try to charge after revoke - should fail
        vm.warp(vm.getBlockTimestamp() + 1);
        uint256 periodStart4 = _calcPeriodStart(start, period);
        bytes memory sig4 = _makeChargeSignature(permissionId, seller3, 10_000_000, periodStart4);
        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.PermissionRevoked.selector);
        escrow.chargeOnSpendPermission(permissionId, seller3, 10_000_000, sig4);
    }

    // ============ x402 FIXED-PRICE TESTS (S10) ============

    // Helper to create EIP-3009 signature for x402
    function _makeEIP3009Signature(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        uint256 nonce,
        bytes32 privateKey
    ) internal returns (bytes memory) {
        bytes32 DOMAIN_SEPARATOR = escrow.EIP3009_DOMAIN_SEPARATOR();
        bytes32 TYPEHASH = keccak256(
            "TransferWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,uint256 nonce)"
        );
        bytes32 structHash = keccak256(abi.encode(TYPEHASH, from, to, value, validAfter, validBefore, nonce));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(uint256(privateKey), digest);
        return abi.encode(from, to, value, validAfter, validBefore, nonce, v, r, s);
    }

    // Helper to compute x402 paymentId
    function _computeX402PaymentId(address _payer, address _payTo, uint256 _amount, uint256 _deadline, uint256 _nonce)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(_payer, _payTo, _amount, _deadline, _nonce));
    }

    function testSettleX402Exact_Success() public {
        uint256 amount = 1_000_000; // 1 USDC
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 1;
        address payTo = receiver;
        address x402Payer = testSigner; // Use testSigner which has known private key (10M from setUp)
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        // testSigner already has 10M from setUp, no need to mint more

        // Create valid EIP-3009 authorization signed by payer
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // Call settleX402Exact
        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402Settled(paymentId, x402Payer, payTo, amount, 10_000, 990_000, "");

        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");

        // Verify state
        assertTrue(escrow.usedPaymentIds(paymentId));
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));
        assertEq(escrow.capturedAmounts(paymentId), 990_000);
        assertEq(escrow.heldForMerchant(paymentId), 990_000);

        // Verify fee receiver got fee (1% = 10,000)
        assertEq(usdc.balanceOf(feeReceiver), 10_000);

        // Verify payer balance decreased by amount (fee + net): started with 10M, spent 1M
        assertEq(usdc.balanceOf(x402Payer), 9_000_000);
    }

    function testSettleX402Exact_WithBuilderCode() public {
        uint256 amount = 500_000; // 0.5 USDC
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 2;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);
        bytes memory builderCode = abi.encode("builder123");

        // testSigner already has 10M from setUp, no need to mint more

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402Settled(paymentId, x402Payer, payTo, amount, 5_000, 495_000, builderCode);

        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, builderCode);

        assertTrue(escrow.usedPaymentIds(paymentId));
        assertEq(usdc.balanceOf(feeReceiver), 5_000); // 1% of 500k = 5k (fresh test setup)
    }

    function testSettleX402Exact_ReplayAttack() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 3;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount * 2);
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // First settlement succeeds
        vm.prank(operator);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");

        // Second settlement with same paymentId should revert
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.X402AlreadyUsed.selector, paymentId));
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_Expired() public {
        uint256 amount = 1_000_000;
        uint256 deadline = vm.getBlockTimestamp() + 1 hours; // future deadline for signature
        uint256 nonce = 4;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, vm.getBlockTimestamp(), deadline, nonce, TEST_PRIVATE_KEY
        );

        // WHY use the timestamp cheatcode above: optimized tests must preserve the signed deadline across warp.
        vm.warp(deadline + 1);

        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.X402Expired.selector, deadline));
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_InvalidSignature_WrongSigner() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 5;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        // Sign with stranger's key, but claim it's from payer
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, STRANGER_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_InvalidSignature_WrongTo() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 6;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        // Authorization says "to" is stranger, not escrow
        bytes memory auth =
            _makeEIP3009Signature(x402Payer, stranger, amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY);

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_InvalidSignature_WrongValue() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 7;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        // Authorization has different value
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount + 1, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_InvalidSignature_WrongDeadline() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 8;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        // Authorization has different validBefore
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline + 1 hours, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_InvalidSignature_NotYetValid() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 9;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        // Authorization validAfter is in the future
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp + 1 hours, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_ZeroAmount() public {
        uint256 amount = 0;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 10;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidAmount.selector);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");
    }

    function testSettleX402Exact_FeeCalculation() public {
        // Test with different fee bps
        vm.prank(admin);
        escrow.setFeeBps(500); // 5%

        uint256 amount = 1_000_000; // 1 USDC
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 11;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        // testSigner already has 10M from setUp, no need to mint more

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402Settled(paymentId, x402Payer, payTo, amount, 50_000, 950_000, "");

        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");

        assertEq(usdc.balanceOf(feeReceiver), 50_000); // 5% of 1M = 50k (fresh setup, feeReceiver starts at 0)
        assertEq(escrow.heldForMerchant(paymentId), 950_000);
    }

    function testReleaseX402_Success() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 12;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // Settle first
        vm.prank(operator);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");

        // Warp past refund window
        vm.warp(block.timestamp + REFUND_WINDOW + 1);

        // Release (permissionless - stranger can call)
        vm.prank(stranger);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.PaymentCaptured(paymentId, payTo, 990_000, 0);

        escrow.releaseX402(paymentId);

        // Verify held amount cleared and merchant received funds
        assertEq(escrow.heldForMerchant(paymentId), 0);
        assertEq(usdc.balanceOf(payTo), 990_000);
    }

    function testReleaseX402_Revert_WindowNotExpired() public {
        uint256 amount = 1_000_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 13;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402PaymentId(x402Payer, payTo, amount, deadline, nonce);

        usdc.mint(x402Payer, amount);
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), amount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        escrow.settleX402Exact(paymentId, x402Payer, payTo, amount, deadline, auth, "");

        // Try to release before window expires
        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.RefundWindowExpired.selector);
        escrow.releaseX402(paymentId);
    }

    function testReleaseX402_Revert_NotCaptured() public {
        bytes32 paymentId = keccak256("nonexistent");

        vm.prank(stranger);
        vm.expectRevert(PaymentEscrow.NotCaptured.selector);
        escrow.releaseX402(paymentId);
    }

    function testComputeEIP3009Digest_MatchesContract() public {
        // Verify our helper computes the same digest as the contract's computeEIP3009Digest
        address from = testSigner;
        address to = address(escrow);
        uint256 value = 1_000_000;
        uint256 validAfter = block.timestamp;
        uint256 validBefore = block.timestamp + 1 hours;
        uint256 nonce = 14;

        bytes32 contractDigest = escrow.computeEIP3009Digest(from, to, value, validAfter, validBefore, nonce);

        bytes32 TYPEHASH = keccak256(
            "TransferWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,uint256 nonce)"
        );
        bytes32 DOMAIN_SEPARATOR = escrow.EIP3009_DOMAIN_SEPARATOR();
        bytes32 structHash = keccak256(abi.encode(TYPEHASH, from, to, value, validAfter, validBefore, nonce));
        bytes32 expectedDigest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));

        assertEq(contractDigest, expectedDigest);
    }

    // ============ x402 USAGE-BASED TESTS (S11) ============

    // Helper to compute x402 upto paymentId (uses maxAmount)
    function _computeX402UptoPaymentId(
        address _payer,
        address _payTo,
        uint256 _maxAmount,
        uint256 _deadline,
        uint256 _nonce
    ) internal pure returns (bytes32) {
        return keccak256(abi.encode(_payer, _payTo, _maxAmount, _deadline, _nonce));
    }

    function testSettleX402Upto_Success_ActualLessThanMax() public {
        uint256 maxAmount = 1_000_000; // 1 USDC cap
        uint256 actualAmount = 600_000; // 0.6 USDC actual usage
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 15;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        // testSigner already has 10M from setUp, no need to mint more

        // Create authorization with value = maxAmount (1M)
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // Fee: 1% of actualAmount (600k) = 6,000
        // Net: 600k - 6k = 594,000
        // Refund: maxAmount - actualAmount = 400,000

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402UptoSettled(paymentId, x402Payer, payTo, maxAmount, actualAmount, 6_000, 594_000, "");

        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");

        // Verify state
        assertTrue(escrow.usedPaymentIds(paymentId));
        assertEq(uint8(escrow.paymentStatus(paymentId)), uint8(PaymentEscrow.PaymentStatus.CAPTURED));
        assertEq(escrow.capturedAmounts(paymentId), 594_000);
        assertEq(escrow.heldForMerchant(paymentId), 594_000);

        // Verify fee receiver got fee (1% of actual = 6,000)
        assertEq(usdc.balanceOf(feeReceiver), 6_000);

        // Verify payer got refund (max - actual = 400,000)
        // Started with 10M, paid 1M (max), got back 400k refund = net 9.4M
        assertEq(usdc.balanceOf(x402Payer), 9_400_000);
    }

    function testSettleX402Upto_Success_ActualEqualsMax() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 1_000_000; // actual == max, no refund
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 16;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // Fee: 1% of 1M = 10,000
        // Net: 1M - 10k = 990,000
        // Refund: 0

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402UptoSettled(paymentId, x402Payer, payTo, maxAmount, actualAmount, 10_000, 990_000, "");

        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");

        assertTrue(escrow.usedPaymentIds(paymentId));
        assertEq(escrow.heldForMerchant(paymentId), 990_000);
        assertEq(usdc.balanceOf(feeReceiver), 10_000);
        // No refund, payer balance = 10M - 1M = 9M
        assertEq(usdc.balanceOf(x402Payer), 9_000_000);
    }

    function testSettleX402Upto_Revert_ExceedsMax() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 1_500_000; // exceeds max
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 17;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.X402UptoExceedsMax.selector, actualAmount, maxAmount));
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }

    function testSettleX402Upto_ReplayAttack() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 500_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 18;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // First settlement succeeds
        vm.prank(operator);
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");

        // Second settlement with same paymentId should revert
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.X402AlreadyUsed.selector, paymentId));
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }

    function testSettleX402Upto_Expired() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 500_000;
        uint256 deadline = vm.getBlockTimestamp() + 1 hours;
        uint256 nonce = 19;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, vm.getBlockTimestamp(), deadline, nonce, TEST_PRIVATE_KEY
        );

        // WHY use the timestamp cheatcode above: optimized tests must preserve the signed deadline across warp.
        vm.warp(deadline + 1);

        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(PaymentEscrow.X402Expired.selector, deadline));
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }

    function testSettleX402Upto_InvalidSignature_WrongSigner() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 500_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 20;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        // Sign with stranger's key
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, STRANGER_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }

    function testSettleX402Upto_InvalidSignature_WrongValue() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 500_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 21;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        // Authorization has different value (not maxAmount)
        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount + 1, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidSignature.selector);
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }

    function testSettleX402Upto_FeeOnActualNotMax() public {
        // Verify fee is calculated on actualAmount, not maxAmount
        uint256 maxAmount = 1_000_000; // cap 1 USDC
        uint256 actualAmount = 200_000; // only used 0.2 USDC
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 22;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        // Fee = 1% of 200,000 = 2,000 (NOT 1% of 1,000,000 = 10,000)
        // Net = 200,000 - 2,000 = 198,000
        // Refund = 1,000,000 - 200,000 = 800,000

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402UptoSettled(paymentId, x402Payer, payTo, maxAmount, actualAmount, 2_000, 198_000, "");

        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");

        assertEq(usdc.balanceOf(feeReceiver), 2_000);
        assertEq(escrow.heldForMerchant(paymentId), 198_000);
        // Payer: started 10M, paid 1M max, got 800k refund = 9.8M
        assertEq(usdc.balanceOf(x402Payer), 9_800_000);
    }

    function testSettleX402Upto_RefundToPayer() public {
        uint256 maxAmount = 500_000;
        uint256 actualAmount = 100_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 23;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        uint256 payerBalanceBefore = usdc.balanceOf(x402Payer);

        vm.prank(operator);
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");

        // Refund = maxAmount - actualAmount = 400,000
        // Payer net: paid maxAmount (500k), got refund (400k) = net 100k (actualAmount)
        // Fee (1% of actualAmount = 1,000) comes from escrow's share, not additional from payer
        assertEq(usdc.balanceOf(x402Payer), payerBalanceBefore - actualAmount); // 10M - 100k = 9.9M
    }

    function testSettleX402Upto_EventEmitted() public {
        uint256 maxAmount = 1_000_000;
        uint256 actualAmount = 500_000;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 24;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);
        bytes memory builderCode = abi.encode("builder123");

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit PaymentEscrow.X402UptoSettled(
            paymentId, x402Payer, payTo, maxAmount, actualAmount, 5_000, 495_000, builderCode
        );

        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, builderCode);
    }

    function testSettleX402Upto_ZeroAmount() public {
        uint256 maxAmount = 0;
        uint256 actualAmount = 0;
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = 25;
        address payTo = receiver;
        address x402Payer = testSigner;
        bytes32 paymentId = _computeX402UptoPaymentId(x402Payer, payTo, maxAmount, deadline, nonce);

        bytes memory auth = _makeEIP3009Signature(
            x402Payer, address(escrow), maxAmount, block.timestamp, deadline, nonce, TEST_PRIVATE_KEY
        );

        vm.prank(operator);
        vm.expectRevert(PaymentEscrow.X402InvalidAmount.selector);
        escrow.settleX402Upto(paymentId, x402Payer, payTo, maxAmount, actualAmount, deadline, auth, "");
    }
}
