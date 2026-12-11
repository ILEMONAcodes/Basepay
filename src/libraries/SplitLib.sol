// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title Split & Payout Library
/// @notice Handles marketplace splits and batch payouts
/// @dev Extracted from PaymentEscrow to reduce contract size (EIP-170 limit)
library SplitLib {
    using SafeERC20 for IERC20;

    /// @notice Maximum recipients per payout batch (gas limit protection)
    uint256 constant MAX_BATCH_SIZE = 100;

    /// @notice Execute split payment (caller handles reverts/events)
    /// @param recipients Array of recipient addresses
    /// @param bps Array of basis points (sum = 10000)
    /// @param totalAmount Total amount to split
    /// @param heldForMerchant Storage mapping for held amounts
    /// @param splitAmounts Storage mapping for total split amounts
    /// @param paymentId Payment identifier
    /// @param usdc USDC token
    /// @param splitWindow Split window in seconds
    /// @param capturedTimestamp Storage mapping for capture timestamps
    /// @return amounts Array of amounts sent to each recipient
    function executeSplit(
        address[] calldata recipients,
        uint256[] calldata bps,
        uint256 totalAmount,
        mapping(bytes32 => uint256) storage heldForMerchant,
        mapping(bytes32 => uint256) storage splitAmounts,
        bytes32 paymentId,
        IERC20 usdc,
        uint256 splitWindow,
        mapping(bytes32 => uint256) storage capturedTimestamp
    ) internal returns (uint256[] memory amounts) {
        // Validate shares
        if (recipients.length == 0) revert("InvalidSplitShares");
        if (recipients.length != bps.length) revert("InvalidSplitShares");

        uint256 sumBps = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            if (recipients[i] == address(0)) revert("ZeroAddress");
            if (bps[i] == 0) revert("InvalidSplitShares");
            sumBps += bps[i];
        }
        if (sumBps != 10_000) revert("InvalidSplitShares");

        // Check split window
        if (splitWindow > 0 && block.timestamp > capturedTimestamp[paymentId] + splitWindow) {
            revert("SplitWindowExpired");
        }

        // Check sufficient held amount
        if (heldForMerchant[paymentId] < totalAmount) revert("SplitExceedsHeld");

        // Execute splits
        amounts = new uint256[](recipients.length);
        uint256 remaining = totalAmount;
        for (uint256 i = 0; i < recipients.length; i++) {
            uint256 amount;
            if (i == recipients.length - 1) {
                amount = remaining;
            } else {
                amount = (totalAmount * bps[i]) / 10_000;
                remaining -= amount;
            }
            amounts[i] = amount;
            usdc.safeTransfer(recipients[i], amount);
            // Fee already taken at capture time; splits distribute net amount
        }

        // Update state
        splitAmounts[paymentId] += totalAmount;
        heldForMerchant[paymentId] -= totalAmount;

        return amounts;
    }

    /// @notice Execute batch payout (caller handles reverts/events)
    /// @param recipients Array of recipient addresses
    /// @param amounts Array of amounts
    /// @param usdc USDC token
    /// @param self Contract address (for balance check)
    /// @return totalAmount Total amount paid out
    function executePayout(address[] calldata recipients, uint256[] calldata amounts, IERC20 usdc, address self)
        internal
        returns (uint256 totalAmount)
    {
        if (recipients.length != amounts.length) revert("InvalidBatchLength");
        if (recipients.length == 0) revert("InvalidBatchLength");
        if (recipients.length > MAX_BATCH_SIZE) revert("BatchSizeExceeded");

        totalAmount = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            if (recipients[i] == address(0)) revert("ZeroAddress");
            if (amounts[i] == 0) revert("ZeroAmount");
            totalAmount += amounts[i];
        }

        if (usdc.balanceOf(self) < totalAmount) revert("InsufficientBalance");

        for (uint256 i = 0; i < recipients.length; i++) {
            usdc.safeTransfer(recipients[i], amounts[i]);
        }

        return totalAmount;
    }
}
