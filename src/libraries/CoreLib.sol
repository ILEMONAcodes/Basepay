// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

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

/// @dev ERC-3009 collector interface — validates off-chain signature and pulls tokens
/// @dev WHY separate interface: swap collectors (ERC3009, Permit2, PreApproval) without changing core
interface IERC3009Collector {
    function collect(address token, address from, address to, uint256 amount, bytes calldata auth)
        external
        returns (uint256);
}

/// @title Core Payment Library
/// @notice Handles core ERC-3009 validation and fee calculation
/// @dev Extracted from PaymentEscrow to reduce contract size (EIP-170 limit)
library CoreLib {
    using SafeERC20 for IERC20;
    using SafeERC20 for IERC3009Token;

    /// @notice Payment info struct
    struct PaymentInfo {
        address receiver;
        uint256 amount;
        uint256 maxFeeBps;
        uint256 expiry;
        uint256 nonce;
        address payer;
        bytes32 orderRef;
        bytes metadata;
    }

    /// @notice Hash PaymentInfo to unique paymentId
    function hashPaymentInfo(PaymentInfo calldata info) internal pure returns (bytes32) {
        return keccak256(abi.encode(info.receiver, info.amount, info.maxFeeBps, info.expiry, info.nonce, info.payer));
    }

    /// @notice Validate payment info and compute fee/receiver amounts
    /// @param info Payment details
    /// @param feeBps Platform fee in basis points
    /// @param blockTimestamp Current block timestamp (for expiry check)
    /// @return feeAmount Fee amount
    /// @return receiverAmount Amount to receiver (after fee)
    function validateAndComputeFee(PaymentInfo calldata info, uint256 feeBps, uint256 blockTimestamp)
        internal
        pure
        returns (uint256 feeAmount, uint256 receiverAmount)
    {
        if (info.amount == 0) revert ZeroAmount();
        if (info.receiver == address(0)) revert ZeroAddress();
        if (info.payer == address(0)) revert ZeroAddress();
        if (blockTimestamp > info.expiry) revert AuthExpired();
        if (info.maxFeeBps < feeBps) revert InvalidFeeBps();

        feeAmount = (info.amount * feeBps) / 10_000;
        receiverAmount = info.amount - feeAmount;
    }

    /// @notice Execute ERC-3009 collect via collector
    /// @param self The calling contract address (escrow) - where tokens are pulled to
    /// @param collector Collector contract address
    /// @param usdc USDC token
    /// @param payer Payer address
    /// @param amount Amount to collect
    /// @param auth Authorization bytes
    /// @param expectedAmount Expected amount (for sanity check)
    /// @return collected Amount actually collected
    function collectViaCollector(
        address self,
        address collector,
        IERC3009Token usdc,
        address payer,
        uint256 amount,
        bytes calldata auth,
        uint256 expectedAmount
    ) internal returns (uint256 collected) {
        if (collector == address(0)) revert InvalidCollector();

        collected = IERC3009Collector(collector).collect(address(usdc), payer, self, amount, auth);
        if (collected != expectedAmount) revert AmountExceedsMax();
    }

    /// @notice Distribute fee and merchant amount
    /// @param usdc USDC token
    /// @param feeReceiver Fee receiver address
    /// @param feeAmount Fee amount
    /// @param receiver Merchant receiver address
    /// @param receiverAmount Amount to merchant
    function distributeAmounts(
        IERC20 usdc,
        address feeReceiver,
        uint256 feeAmount,
        address receiver,
        uint256 receiverAmount
    ) internal {
        if (feeAmount > 0) {
            usdc.safeTransfer(feeReceiver, feeAmount);
        }
        if (receiverAmount > 0) {
            usdc.safeTransfer(receiver, receiverAmount);
        }
    }

    // Custom errors (matching PaymentEscrow)
    error InvalidPaymentInfo();
    error AuthExpired();
    error PaymentAlreadyUsed(bytes32 paymentId);
    error InvalidSignature();
    error InvalidCollector();
    error AmountExceedsMax();
    error ZeroAmount();
    error ZeroAddress();
    error InvalidFeeBps();
}
