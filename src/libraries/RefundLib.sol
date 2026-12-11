// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title Refund Library
/// @notice Handles refund, release, void, and expire logic (validation + computation only)
/// @dev Extracted from PaymentEscrow to reduce contract size (EIP-170 limit)
/// @dev Library functions are pure/view - they only validate and compute, state changes happen in contract
library RefundLib {
    using SafeERC20 for IERC20;

    // Custom errors (matching PaymentEscrow)
    error NotAuthorized();
    error NotCaptured();
    error NotActive();
    error RefundWindowExpired();
    error RefundExceedsCaptured();
    error InvalidCaptureAmount();
    error AlreadyCaptured();
    error AlreadyVoided();
    error NotExpired();

    /// @notice Check if payment is authorized and not expired (for void)
    /// @param paymentStatus Current payment status
    /// @param authorizedExpiry Authorization expiry timestamp
    /// @return isAuthorizedAndValid True if AUTHORIZED and not expired
    function checkVoidable(uint8 paymentStatus, uint256 authorizedExpiry) internal view returns (bool) {
        return paymentStatus == 1 && block.timestamp <= authorizedExpiry;
    }

    /// @notice Check if payment is authorized and expired (for expire)
    /// @param paymentStatus Current payment status
    /// @param authorizedExpiry Authorization expiry timestamp
    /// @return isAuthorizedAndExpired True if AUTHORIZED and expired
    function checkExpirable(uint8 paymentStatus, uint256 authorizedExpiry) internal view returns (bool) {
        return paymentStatus == 1 && block.timestamp > authorizedExpiry;
    }

    /// @notice Check if payment is captured and within refund window
    /// @param paymentStatus Current payment status
    /// @param capturedTimestamp When payment was captured
    /// @param refundWindow Refund window in seconds
    /// @return isRefundable True if CAPTURED and within window
    function checkRefundable(uint8 paymentStatus, uint256 capturedTimestamp, uint256 refundWindow)
        internal
        view
        returns (bool)
    {
        return paymentStatus == 2 && block.timestamp <= capturedTimestamp + refundWindow;
    }

    /// @notice Check if payment is captured/refunded and past refund window
    /// @param paymentStatus Current payment status
    /// @param capturedTimestamp When payment was captured
    /// @param refundWindow Refund window in seconds
    /// @return isReleasable True if CAPTURED/REFUNDED and past window
    function checkReleasable(uint8 paymentStatus, uint256 capturedTimestamp, uint256 refundWindow)
        internal
        view
        returns (bool)
    {
        return (paymentStatus == 2 || paymentStatus == 5) && block.timestamp > capturedTimestamp + refundWindow;
    }

    /// @notice Validate refund amount
    /// @param amount Requested refund amount
    /// @param heldForMerchant Amount held for merchant
    /// @param refundedAmounts Already refunded amount
    /// @return valid True if amount is valid
    function validateRefundAmount(uint256 amount, uint256 heldForMerchant, uint256 refundedAmounts)
        internal
        pure
        returns (bool)
    {
        return amount > 0 && amount <= heldForMerchant - refundedAmounts;
    }

    /// @notice Calculate release amount
    /// @param heldForMerchant Amount held for merchant
    /// @param refundedAmounts Already refunded amount
    /// @return amount Amount to release
    function calculateReleaseAmount(uint256 heldForMerchant, uint256 refundedAmounts) internal pure returns (uint256) {
        return heldForMerchant - refundedAmounts;
    }
}
