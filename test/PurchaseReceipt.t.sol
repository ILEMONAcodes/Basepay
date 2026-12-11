// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/PurchaseReceipt.sol";
import "../src/PaymentEscrow.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./PaymentEscrow.t.sol";

/// @title PurchaseReceipt Unit + Fuzz Tests
/// @notice Covers: mint, soulbound enforcement, tokenURI, getter functions
/// @dev Uses PaymentEscrow as the authorized minter
contract PurchaseReceiptTest is Test {
    // ============ CONSTANTS ============
    uint256 constant FEE_BPS = 100; // 1%
    uint256 constant REFUND_WINDOW = 7 * 24 * 60 * 60; // 7 days

    // ============ ACTORS ============
    address admin = makeAddr("admin");
    address feeReceiver = makeAddr("feeReceiver");
    address operator = makeAddr("operator");
    address payer = makeAddr("payer");
    address receiver = makeAddr("receiver");
    address stranger = makeAddr("stranger");

    // ============ CONTRACTS ============
    PurchaseReceipt receiptContract;
    PaymentEscrow escrow;
    MockUSDC usdc;
    MockERC3009Collector mockCollector;

    // ============ SETUP ============
    function setUp() public {
        // Deploy mock USDC
        usdc = new MockUSDC();

        // Deploy mock collector
        mockCollector = new MockERC3009Collector();

        // Deploy PaymentEscrow (with receipt placeholder)
        escrow = new PaymentEscrow(address(usdc), FEE_BPS, feeReceiver, REFUND_WINDOW, admin, address(0));

        // Deploy PurchaseReceipt with escrow as authorized minter
        receiptContract = new PurchaseReceipt(address(escrow), "BasePay Receipt", "BPR");

        // Set receipt contract in escrow
        vm.prank(admin);
        escrow.setReceiptContract(address(receiptContract));

        // Fund payer
        usdc.mint(payer, 10_000_000);
    }

    // ============ HAPPY PATH TESTS ============

    function testMintReceipt_Success() public {
        // Mint receipt via escrow (simulated by calling through escrow)
        // We can't easily call escrow.charge() here without full setup,
        // so we test the receipt contract directly with vm.prank(escrow)

        bytes32 paymentId = keccak256("test-payment");
        bytes32 orderRef = keccak256("order-123");
        bytes memory metadata = '{"items":[{"name":"Widget","qty":1}]}';

        // Verify event - vm.expectEmit must be BEFORE the call that emits
        vm.expectEmit(true, true, true, true);
        emit PurchaseReceipt.ReceiptMinted(0, payer, receiver, 1_000_000, paymentId);

        vm.prank(address(escrow));
        uint256 tokenId = receiptContract.mintReceipt(
            payer,
            receiver,
            1_000_000, // 1 USDC
            paymentId,
            orderRef,
            metadata
        );

        // Verify tokenId
        assertEq(tokenId, 0);
        assertEq(receiptContract.totalReceipts(), 1);

        // Verify receipt data
        PurchaseReceipt.ReceiptData memory r = receiptContract.getReceipt(tokenId);
        assertEq(r.paymentId, paymentId);
        assertEq(r.payer, payer);
        assertEq(r.merchant, receiver);
        assertEq(r.amount, 1_000_000);
        assertEq(r.timestamp, block.timestamp);
        assertEq(r.orderRef, orderRef);
        assertEq(r.metadata, metadata);

        // Verify payerReceipts tracking
        uint256[] memory payerTokens = receiptContract.getPayerReceipts(payer);
        assertEq(payerTokens.length, 1);
        assertEq(payerTokens[0], tokenId);
    }

    function testMintReceipt_MultiplePayers() public {
        address payer2 = makeAddr("payer2");
        address receiver2 = makeAddr("receiver2");

        // Mint first receipt
        vm.prank(address(escrow));
        uint256 tokenId1 =
            receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay1"), keccak256("order1"), "");

        // Mint second receipt for different payer
        vm.prank(address(escrow));
        uint256 tokenId2 =
            receiptContract.mintReceipt(payer2, receiver2, 2_000_000, keccak256("pay2"), keccak256("order2"), "");

        assertEq(tokenId1, 0);
        assertEq(tokenId2, 1);
        assertEq(receiptContract.totalReceipts(), 2);

        // Verify each payer's receipts
        uint256[] memory payer1Tokens = receiptContract.getPayerReceipts(payer);
        uint256[] memory payer2Tokens = receiptContract.getPayerReceipts(payer2);
        assertEq(payer1Tokens.length, 1);
        assertEq(payer1Tokens[0], tokenId1);
        assertEq(payer2Tokens.length, 1);
        assertEq(payer2Tokens[0], tokenId2);
    }

    function testTokenURI_ReturnsValidJSON() public {
        vm.prank(address(escrow));
        uint256 tokenId = receiptContract.mintReceipt(
            payer,
            receiver,
            1_500_000, // 1.5 USDC
            keccak256("pay-uri"),
            keccak256("order-uri"),
            '{"shipping":"express"}'
        );

        string memory uri = receiptContract.tokenURI(tokenId);

        // Verify it's a base64 data URI (starts with data:application/json;base64,)
        assertTrue(bytes(uri).length > 100);
        // Check prefix matches expected data URI scheme
        bytes memory expectedPrefix = "data:application/json;base64,";
        bytes memory actualPrefix = bytes(uri);
        // Check first 29 bytes match
        for (uint256 i = 0; i < expectedPrefix.length; i++) {
            assertEq(actualPrefix[i], expectedPrefix[i]);
        }
    }

    function testTokenURI_Revert_NotFound() public {
        vm.expectRevert(PurchaseReceipt.ReceiptNotFound.selector);
        receiptContract.tokenURI(999);
    }

    function testGetReceipt_Revert_NotFound() public {
        vm.expectRevert(PurchaseReceipt.ReceiptNotFound.selector);
        receiptContract.getReceipt(999);
    }

    function testGetPayerReceipts_Empty() public {
        uint256[] memory tokens = receiptContract.getPayerReceipts(stranger);
        assertEq(tokens.length, 0);
    }

    // ============ SOULBOUND TESTS ============

    function testTransfer_Reverts_Soulbound() public {
        // Mint a receipt
        vm.prank(address(escrow));
        uint256 tokenId =
            receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay"), keccak256("order"), "");

        // Try transferFrom (should revert)
        vm.prank(payer);
        vm.expectRevert(PurchaseReceipt.SoulboundNonTransferable.selector);
        receiptContract.transferFrom(payer, stranger, tokenId);

        // Try safeTransferFrom (should revert)
        vm.prank(payer);
        vm.expectRevert(PurchaseReceipt.SoulboundNonTransferable.selector);
        receiptContract.safeTransferFrom(payer, stranger, tokenId, "");

        // Try transfer (should revert) - ERC721 doesn't have external transfer, only transferFrom
        // But we can test via internal _update behavior
    }

    function testApprove_Works_ButTransferFails() public {
        // Mint a receipt
        vm.prank(address(escrow));
        uint256 tokenId =
            receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay"), keccak256("order"), "");

        // Approve should work (ERC721 allows approve)
        vm.prank(payer);
        receiptContract.approve(stranger, tokenId);

        // But transferFrom should still fail
        vm.prank(stranger);
        vm.expectRevert(PurchaseReceipt.SoulboundNonTransferable.selector);
        receiptContract.transferFrom(payer, stranger, tokenId);
    }

    function testBurn_Allowed() public {
        // Mint a receipt
        vm.prank(address(escrow));
        uint256 tokenId =
            receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay"), keccak256("order"), "");

        // Burn using burnReceipt function should work
        vm.prank(payer);
        receiptContract.burnReceipt(tokenId);

        // Verify burned
        vm.expectRevert(PurchaseReceipt.ReceiptNotFound.selector);
        receiptContract.getReceipt(tokenId);
    }

    // ============ ACCESS CONTROL TESTS ============

    function testMintReceipt_OnlyEscrow() public {
        // Try to mint from non-escrow address
        vm.expectRevert(PurchaseReceipt.NotEscrowContract.selector);
        receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay"), keccak256("order"), "");

        // Try from payer directly
        vm.prank(payer);
        vm.expectRevert(PurchaseReceipt.NotEscrowContract.selector);
        receiptContract.mintReceipt(payer, receiver, 1_000_000, keccak256("pay"), keccak256("order"), "");
    }

    // ============ FUZZ TESTS ============

    function testFuzz_MintMultiple() public {
        // Fuzz: mint many receipts, verify all tracked
        for (uint256 i = 0; i < 100; i++) {
            address _payer = makeAddr(string(abi.encodePacked("payer", i)));
            address _receiver = makeAddr(string(abi.encodePacked("receiver", i)));
            uint256 amount = 1_000_000 + (i * 1000);
            bytes32 paymentId = keccak256(abi.encode("pay", i));
            bytes32 orderRef = keccak256(abi.encode("order", i));

            vm.prank(address(escrow));
            uint256 tokenId = receiptContract.mintReceipt(_payer, _receiver, amount, paymentId, orderRef, "");

            assertEq(tokenId, i);
            assertEq(receiptContract.totalReceipts(), i + 1);

            // Verify data integrity
            PurchaseReceipt.ReceiptData memory r = receiptContract.getReceipt(tokenId);
            assertEq(r.payer, _payer);
            assertEq(r.merchant, _receiver);
            assertEq(r.amount, amount);
            assertEq(r.paymentId, paymentId);
            assertEq(r.orderRef, orderRef);
        }
    }

    function testFuzz_ReceiptDataIntegrity() public {
        // Fuzz with random-ish data
        for (uint256 i = 0; i < 50; i++) {
            address _payer = makeAddr(string(abi.encodePacked("payer", i, block.timestamp)));
            address _receiver = makeAddr(string(abi.encodePacked("receiver", i, block.timestamp)));
            uint256 amount = 100000 + (uint256(keccak256(abi.encode("amt", i))) % 10_000_000);
            bytes32 paymentId = keccak256(abi.encode("pay", i, block.timestamp));
            bytes32 orderRef = keccak256(abi.encode("order", i, block.timestamp));
            bytes memory metadata = abi.encodePacked('{"id":', vm.toString(i), "}");

            vm.prank(address(escrow));
            uint256 tokenId = receiptContract.mintReceipt(_payer, _receiver, amount, paymentId, orderRef, metadata);

            // Verify all fields match
            PurchaseReceipt.ReceiptData memory r = receiptContract.getReceipt(tokenId);
            assertEq(r.payer, _payer);
            assertEq(r.merchant, _receiver);
            assertEq(r.amount, amount);
            assertEq(r.paymentId, paymentId);
            assertEq(r.orderRef, orderRef);
            assertEq(r.metadata, metadata);
        }
    }
}
