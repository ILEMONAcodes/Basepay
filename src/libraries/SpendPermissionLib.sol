// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title Spend Permission Library
/// @notice Handles recurring charge logic with EIP-712 signatures
/// @dev Extracted from PaymentEscrow to reduce contract size (EIP-170 limit)
library SpendPermissionLib {
    using SafeERC20 for IERC20;

    /// @notice Spend permission struct for recurring charges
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

    /// @notice Typehash for EIP-712 SpendPermission struct
    bytes32 constant SPEND_PERMISSION_TYPEHASH = keccak256(
        "SpendPermission(address account,address spender,address token,uint160 allowance,uint48 period,uint48 start,uint48 end,uint256 salt,bytes extraData)"
    );

    /// @notice Typehash for EIP-712 Charge struct
    bytes32 constant CHARGE_TYPEHASH =
        keccak256("Charge(bytes32 permissionId,address receiver,uint256 amount,uint256 periodStart)");

    // Custom errors (matching PaymentEscrow)
    error InvalidAllowance();
    error ZeroAmount();
    error InvalidPeriod();
    error InvalidExpiry();
    error PermissionNotFound();
    error PermissionRevoked();
    error PermissionExpired();
    error NotInPeriod();
    error ExceedsPeriodAllowance();
    error InvalidReceiver();
    error OnlySpender();
    error InvalidSignature();
    error DurationTooShort();

    /// @notice Compute permission ID from parameters
    /// @param account Payer wallet address
    /// @param spender Contract address (this)
    /// @param token USDC token address
    /// @param allowance Max amount per period
    /// @param period Period length in seconds
    /// @param start Start timestamp
    /// @param end Expiry timestamp
    /// @param salt Unique nonce
    /// @return permissionId Computed permission ID
    function computePermissionId(
        address account,
        address spender,
        address token,
        uint160 allowance,
        uint48 period,
        uint48 start,
        uint48 end,
        uint256 salt
    ) internal pure returns (bytes32 permissionId) {
        permissionId = keccak256(abi.encode(account, spender, token, allowance, period, start, end, salt));
    }

    /// @notice Validate create spend permission parameters
    /// @param allowance Max amount per period
    /// @param period Period length in seconds
    /// @param start Start timestamp
    /// @param end Expiry timestamp
    /// @param timestamp Current block timestamp
    function validateCreateParams(uint160 allowance, uint48 period, uint48 start, uint48 end, uint256 timestamp)
        internal
        pure
    {
        if (allowance == 0) revert InvalidAllowance();
        if (period == 0) revert InvalidPeriod();
        if (start < timestamp) revert InvalidExpiry();
        if (end <= start) revert InvalidExpiry();
        if (end - start < period) revert DurationTooShort();
    }

    /// @notice Check if permission exists and is active
    /// @param permission The spend permission struct
    /// @param revoked Whether permission is revoked
    /// @param timestamp Current block timestamp
    function checkPermissionActive(SpendPermission storage permission, bool revoked, uint256 timestamp) internal view {
        if (permission.account == address(0)) revert PermissionNotFound();
        if (revoked) revert PermissionRevoked();
        if (timestamp > permission.end) revert PermissionExpired();
        if (timestamp < permission.start) revert NotInPeriod();
    }

    /// @notice Calculate fee and update charged amount for spend permission charge
    /// @param permission The spend permission struct
    /// @param receiver Receiver of funds
    /// @param amount Amount to charge
    /// @param periodStart Start of current period
    /// @param chargedThisPeriod Mapping tracking amount charged this period (keyed by permissionId)
    /// @param feeBps Protocol fee in basis points
    /// @param permissionId The permission ID for tracking
    /// @return feeAmount Fee amount
    /// @return receiverAmount Net amount to receiver
    /// @dev WHY no signature verification: caller already verified signature before calling
    /// @dev WHY no transfer: caller handles token transfers (CEI pattern)
    function calculateCharge(
        SpendPermission storage permission,
        address receiver,
        uint256 amount,
        uint256 periodStart,
        mapping(bytes32 => uint256) storage chargedThisPeriod,
        uint256 feeBps,
        bytes32 permissionId
    ) internal returns (uint256 feeAmount, uint256 receiverAmount) {
        // Check permission active (state checks)
        if (block.timestamp < permission.start) revert NotInPeriod();
        if (block.timestamp > permission.end) revert PermissionExpired();
        if (amount == 0) revert ZeroAmount();
        if (receiver == address(0)) revert InvalidReceiver();

        // Check allowance
        uint256 charged = chargedThisPeriod[permissionId];
        if (charged + amount > permission.allowance) revert ExceedsPeriodAllowance();

        // Update state
        chargedThisPeriod[permissionId] = charged + amount;

        // Calculate fee
        feeAmount = (amount * feeBps) / 10_000;
        receiverAmount = amount - feeAmount;

        return (feeAmount, receiverAmount);
    }

    /// @notice Compute period start for a given timestamp
    /// @param start Permission start timestamp
    /// @param period Period length in seconds
    /// @param timestamp Current block timestamp
    /// @return Period start timestamp
    function computePeriodStart(uint48 start, uint48 period, uint256 timestamp) internal pure returns (uint256) {
        if (timestamp < start) return start;
        uint256 elapsed = timestamp - start;
        uint256 periods = elapsed / period;
        return start + (periods * period);
    }

    /// @notice Check if revoker is authorized (owner or account)
    /// @param revoker Address attempting to revoke
    /// @param account Permission account
    /// @param owner Contract owner
    /// @return True if authorized
    function isAuthorizedRevoker(address revoker, address account, address owner) internal pure returns (bool) {
        return revoker == account || revoker == owner;
    }

    /// @notice Create a spend permission for recurring charges
    /// @param account Payer wallet address
    /// @param token Payment token configured by the escrow
    /// @param allowance Max amount per period
    /// @param period Period length in seconds
    /// @param start Start timestamp
    /// @param end Expiry timestamp
    /// @param salt Unique nonce
    /// @param sender Caller address (msg.sender)
    /// @param owner Contract owner
    /// @param spendPermissions Storage mapping of spend permissions
    /// @param chargedThisPeriod Storage mapping for period tracking
    /// @param lastChargeTimestamp Storage mapping for period tracking
    /// @return permissionId The stored permission's ID
    /// @dev WHY internal: the library writes to the calling escrow's storage.
    function createSpendPermission(
        address account,
        address token,
        uint160 allowance,
        uint48 period,
        uint48 start,
        uint48 end,
        uint256 salt,
        address sender,
        address owner,
        mapping(bytes32 => SpendPermission) storage spendPermissions,
        mapping(bytes32 => uint256) storage chargedThisPeriod,
        mapping(bytes32 => uint256) storage lastChargeTimestamp
    ) internal returns (bytes32 permissionId) {
        // Only payer (account) or owner can create
        if (sender != account && sender != owner) revert OnlySpender();

        // Validations
        validateCreateParams(allowance, period, start, end, block.timestamp);

        // SECURITY: Bind the ID to the same token stored in the permission.
        permissionId = computePermissionId(account, address(this), token, allowance, period, start, end, salt);

        // Check for duplicate
        if (spendPermissions[permissionId].account != address(0)) revert InvalidAllowance(); // already exists

        spendPermissions[permissionId] = SpendPermission({
            account: account,
            spender: address(this),
            token: token,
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
    }

    /// @notice Charge on a spend permission (recurring payment)
    /// @param permissionId The spend permission ID
    /// @param receiver Merchant receiving the funds
    /// @param amount Amount to charge this period
    /// @param signature EIP-712 signature from payer approving this specific charge
    /// @param domainSeparator EIP-712 domain separator
    /// @param spendPermissions Storage mapping of spend permissions
    /// @param revoked Storage mapping for revocation tracking
    /// @param chargedThisPeriod Storage mapping for period tracking
    /// @param lastChargeTimestamp Storage mapping for period tracking
    /// @param feeBps Protocol fee in basis points
    /// @param usdc USDC token
    /// @param feeReceiver Fee receiver address
    /// @return feeAmount Fee charged
    /// @return receiverAmount Net amount to receiver
    function chargeOnSpendPermission(
        bytes32 permissionId,
        address receiver,
        uint256 amount,
        bytes calldata signature,
        bytes32 domainSeparator,
        mapping(bytes32 => SpendPermission) storage spendPermissions,
        mapping(bytes32 => bool) storage revoked,
        mapping(bytes32 => uint256) storage chargedThisPeriod,
        mapping(bytes32 => uint256) storage lastChargeTimestamp,
        uint256 feeBps,
        IERC20 usdc,
        address feeReceiver
    ) internal returns (uint256 feeAmount, uint256 receiverAmount) {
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
        uint256 periodStart = computePeriodStart(perm.start, perm.period, block.timestamp);

        // Check if we're in a new period (reset charged amount)
        if (lastChargeTimestamp[permissionId] < periodStart) {
            chargedThisPeriod[permissionId] = 0;
            lastChargeTimestamp[permissionId] = periodStart;
        }

        // Verify EIP-712 signature
        bytes32 structHash = keccak256(abi.encode(CHARGE_TYPEHASH, permissionId, receiver, amount, periodStart));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
        address signer = ecrecover(digest, uint8(signature[64]), bytes32(signature[0:32]), bytes32(signature[32:64]));
        if (signer != perm.account) revert InvalidSignature();

        // Calculate fee and update state
        (feeAmount, receiverAmount) =
            calculateCharge(perm, receiver, amount, periodStart, chargedThisPeriod, feeBps, permissionId);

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
    }

    /// @notice Revoke a spend permission (payer or owner only)
    /// @param permissionId The spend permission ID to revoke
    /// @param sender Caller address (msg.sender)
    /// @param owner Contract owner
    /// @param spendPermissions Storage mapping of spend permissions
    /// @param revoked Storage mapping for revocation tracking
    function revokeSpendPermission(
        bytes32 permissionId,
        address sender,
        address owner,
        mapping(bytes32 => SpendPermission) storage spendPermissions,
        mapping(bytes32 => bool) storage revoked
    ) internal {
        SpendPermission storage perm = spendPermissions[permissionId];
        if (perm.account == address(0)) revert PermissionNotFound();
        if (!isAuthorizedRevoker(sender, perm.account, owner)) revert OnlySpender();
        if (revoked[permissionId]) revert PermissionRevoked();

        revoked[permissionId] = true;
    }
}
