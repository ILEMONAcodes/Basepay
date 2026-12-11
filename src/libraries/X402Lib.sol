// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./CoreLib.sol";

/// @title X402 Library
/// @notice Handles x402 "exact" and "upto" settlement logic (validators and core helpers)
/// @dev Extracted from PaymentEscrow to reduce contract size (EIP-170 limit)
/// @dev Library functions operate on storage passed from caller
library X402Lib {
    using SafeERC20 for IERC20;
    using SafeERC20 for IERC3009Token;

    // Custom errors (matching PaymentEscrow)
    error RefundWindowExpired();
    error ZeroAmount();
    error X402InvalidAmount();
    error X402Expired(uint256 deadline);
    error X402AlreadyUsed(bytes32 paymentId);
    error X402InvalidSignature();
    error X402TransferFailed();
    error X402UptoExceedsMax(uint256 actual, uint256 max);
    error NotCaptured();

    /// @notice EIP-3009 TransferWithAuthorization struct
    /// @dev WHY exact match to ERC-3009 spec: interoperability with USDC and any ERC-3009 compatible token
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

    /// @notice Payment status constants (match PaymentEscrow.PaymentStatus)
    uint8 constant STATUS_NONE = 0;
    uint8 constant STATUS_AUTHORIZED = 1;
    uint8 constant STATUS_CAPTURED = 2;
    uint8 constant STATUS_VOIDED = 3;
    uint8 constant STATUS_EXPIRED = 4;
    uint8 constant STATUS_REFUNDED = 5;

    /// @notice Validate common X402 parameters
    /// @param amount Amount (must be > 0)
    /// @param payTo Merchant address (must be non-zero)
    /// @param payer Payer address (must be non-zero)
    /// @param deadline Unix timestamp deadline
    /// @param paymentId Payment ID for replay check
    /// @param usedPaymentIds Mapping of used payment IDs
    function validateCommonParams(
        uint256 amount,
        address payTo,
        address payer,
        uint256 deadline,
        bytes32 paymentId,
        mapping(bytes32 => bool) storage usedPaymentIds
    ) internal {
        if (amount == 0) revert X402InvalidAmount();
        if (payTo == address(0)) revert CoreLib.ZeroAddress();
        if (payer == address(0)) revert CoreLib.ZeroAddress();
        if (deadline <= block.timestamp) revert X402Expired(deadline);
        if (usedPaymentIds[paymentId]) revert X402AlreadyUsed(paymentId);
    }

    /// @notice Validate decoded authorization against expected params (exact scheme)
    /// @param auth Decoded authorization
    /// @param payer Expected payer
    /// @param self Contract address (expected to)
    /// @param amount Expected amount
    /// @param deadline Expected deadline
    function validateAuthorizationExact(
        TransferWithAuthorization memory auth,
        address payer,
        address self,
        uint256 amount,
        uint256 deadline
    ) internal {
        if (auth.from != payer) revert X402InvalidSignature();
        if (auth.to != self) revert X402InvalidSignature();
        if (auth.value != amount) revert X402InvalidSignature();
        if (auth.validBefore != deadline) revert X402InvalidSignature();
        if (auth.validAfter > block.timestamp) revert X402InvalidSignature();
    }

    /// @notice Validate decoded authorization against expected params (upto scheme)
    /// @param auth Decoded authorization
    /// @param payer Expected payer
    /// @param self Contract address (expected to)
    /// @param maxAmount Expected max amount
    /// @param deadline Expected deadline
    function validateAuthorizationUpto(
        TransferWithAuthorization memory auth,
        address payer,
        address self,
        uint256 maxAmount,
        uint256 deadline
    ) internal {
        if (auth.from != payer) revert X402InvalidSignature();
        if (auth.to != self) revert X402InvalidSignature();
        if (auth.value != maxAmount) revert X402InvalidSignature();
        if (auth.validBefore != deadline) revert X402InvalidSignature();
        if (auth.validAfter > block.timestamp) revert X402InvalidSignature();
    }

    /// @notice Verify EIP-3009 signature
    /// @param digest Computed digest
    /// @param auth Authorization with signature
    /// @param payer Expected signer
    function verifySignature(bytes32 digest, TransferWithAuthorization memory auth, address payer) internal {
        address recovered = ecrecover(digest, auth.v, auth.r, auth.s);
        if (recovered != payer) revert X402InvalidSignature();
    }

    /// @notice Mark payment ID as used
    /// @param paymentId Payment ID
    /// @param usedPaymentIds Mapping of used payment IDs
    function markUsed(bytes32 paymentId, mapping(bytes32 => bool) storage usedPaymentIds) internal {
        usedPaymentIds[paymentId] = true;
    }

    /// @notice Verify EIP-3009 signature and transfer tokens
    /// @param self The calling contract address (for to-check)
    /// @param auth Decoded authorization struct (signature already verified by caller)
    /// @param usdc USDC token with EIP-3009 support
    /// @param feeReceiver Address receiving platform fees
    /// @param feeAmount Fee to send to feeReceiver
    /// @param netAmount Amount to hold for merchant
    /// @param refundAmount Amount to refund to payer (0 for exact scheme)
    /// @param heldForMerchant Storage mapping for merchant held amounts
    /// @param capturedAmounts Storage mapping for captured amounts
    /// @param capturedTimestamp Storage mapping for capture timestamps
    /// @param authorizedReceiver Storage mapping for authorized receiver
    /// @param paymentId Payment identifier
    /// @param payer Payer address
    /// @param payTo Merchant address
    function _settleX402Core(
        address self,
        TransferWithAuthorization memory auth,
        IERC3009Token usdc,
        address feeReceiver,
        uint256 feeAmount,
        uint256 netAmount,
        uint256 refundAmount,
        mapping(bytes32 => uint256) storage heldForMerchant,
        mapping(bytes32 => uint256) storage capturedAmounts,
        mapping(bytes32 => uint256) storage capturedTimestamp,
        mapping(bytes32 => address) storage authorizedReceiver,
        bytes32 paymentId,
        address payer,
        address payTo
    ) internal {
        // Transfer from payer to escrow (pulls maxAmount)
        bool success = usdc.transferWithAuthorization(
            auth.from, auth.to, auth.value, auth.validAfter, auth.validBefore, auth.nonce, auth.v, auth.r, auth.s
        );
        if (!success) revert X402TransferFailed();

        // Distribute
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }
        if (refundAmount > 0) {
            usdc.safeTransfer(payer, refundAmount);
        }

        // Update state (paymentStatus updated by caller)
        heldForMerchant[paymentId] = netAmount;
        capturedAmounts[paymentId] = netAmount;
        capturedTimestamp[paymentId] = block.timestamp;
        authorizedReceiver[paymentId] = payTo;
    }

    /// @notice Compute EIP-3009 digest for signature verification
    /// @param domainSeparator EIP-712 domain separator (from PaymentEscrow)
    /// @param typehash EIP-3009 typehash (constant)
    /// @param from Payer address
    /// @param to Recipient address (escrow)
    /// @param value Amount in USDC base units
    /// @param validAfter Start timestamp
    /// @param validBefore Deadline timestamp
    /// @param nonce Unique nonce per authorization
    /// @return digest The keccak256 hash to verify against
    function computeEIP3009Digest(
        bytes32 domainSeparator,
        bytes32 typehash,
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        uint256 nonce
    ) internal pure returns (bytes32) {
        bytes32 structHash = keccak256(abi.encode(typehash, from, to, value, validAfter, validBefore, nonce));
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    /// @notice Release x402 held funds after refund window (permissionless)
    /// @param paymentId The x402 payment ID
    /// @param currentStatus Current payment status (must be CAPTURED = 2)
    /// @param heldForMerchant Storage mapping for merchant held amounts
    /// @param capturedTimestamp Storage mapping for capture timestamps
    /// @param authorizedReceiver Storage mapping for authorized receiver
    /// @param usdc USDC token
    /// @param refundWindow Refund window in seconds
    /// @return amount Released amount
    /// @return payTo Recipient address
    function releaseX402(
        bytes32 paymentId,
        uint8 currentStatus,
        mapping(bytes32 => uint256) storage heldForMerchant,
        mapping(bytes32 => uint256) storage capturedTimestamp,
        mapping(bytes32 => address) storage authorizedReceiver,
        IERC3009Token usdc,
        uint256 refundWindow
    ) internal returns (uint256 amount, address payTo) {
        // Check payment was captured (has held funds)
        if (currentStatus != STATUS_CAPTURED) revert NotCaptured();
        if (heldForMerchant[paymentId] == 0) revert ZeroAmount();

        if (block.timestamp <= capturedTimestamp[paymentId] + refundWindow) revert RefundWindowExpired();
        if (heldForMerchant[paymentId] == 0) revert ZeroAmount();

        amount = heldForMerchant[paymentId];
        payTo = authorizedReceiver[paymentId];

        heldForMerchant[paymentId] = 0;

        usdc.safeTransfer(payTo, amount);
    }
}
