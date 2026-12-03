// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";

/// @title MerchantRegistry — Onboard, pause, and query merchants
/// @notice Merchants register once; admin can pause malicious actors.
/// @dev WHY Ownable: single admin address for pause/unpause; simple and audited.
/// @dev WHY custom errors: cheaper than revert strings, easier to test.
/// @dev WHY events indexed: off-chain indexers can filter by merchant/admin.
contract MerchantRegistry is Ownable {
    // ============ ERRORS ============
    /// @dev Merchant already onboarded
    error AlreadyOnboarded(address merchant);
    /// @dev Merchant not found
    error NotOnboarded(address merchant);
    /// @dev Merchant is paused (or already paused)
    error MerchantAlreadyPaused(address merchant);
    /// @dev Caller is not the merchant
    error NotMerchant(address caller);
    /// @dev Invalid metadata (empty)
    error InvalidMetadata();

    // ============ STATE ============
    /// @dev Merchant record: metadata URI + active status
    /// @dev WHY struct: groups related data; easy to extend later.
    struct Merchant {
        string metadataURI; // IPFS/HTTP link to off-chain metadata (name, logo, etc.)
        bool active; // false = paused by admin
        uint256 onboardedAt; // timestamp for sorting/history
    }

    /// @dev mapping address → Merchant record
    /// @dev WHY mapping: O(1) lookup by merchant address.
    mapping(address => Merchant) public merchants;

    /// @dev Track all onboarded addresses for iteration (admin UI)
    /// @dev WHY array: simple enumeration; bounded by total merchants.
    address[] public allMerchants;

    // ============ EVENTS ============
    /// @notice Merchant successfully onboarded
    /// @param merchant Merchant address
    /// @param metadataURI Off-chain metadata link
    event MerchantOnboarded(address indexed merchant, string metadataURI);

    /// @notice Merchant metadata updated
    /// @param merchant Merchant address
    /// @param newMetadataURI Updated metadata link
    event MerchantMetadataUpdated(address indexed merchant, string newMetadataURI);

    /// @notice Merchant paused by admin
    /// @param merchant Merchant address
    /// @param admin Admin who paused
    event MerchantPaused(address indexed merchant, address indexed admin);

    /// @notice Merchant unpaused by admin
    /// @param merchant Merchant address
    /// @param admin Admin who unpaused
    event MerchantUnpaused(address indexed merchant, address indexed admin);

    // ============ CONSTRUCTOR ============
    /// @notice Initialize Ownable with deployer as admin
    /// @param initialAdmin Address to grant admin role (typically deployer)
    constructor(address initialAdmin) Ownable(initialAdmin) {
        // SECURITY: Admin set in Ownable constructor; no separate init needed.
    }

    // ============ MODIFIERS ============
    /// @dev Only callable by the registered merchant themselves
    /// @dev WHY modifier: reusable check; reverts with custom error if not merchant.
    modifier onlyMerchant(address merchant) {
        if (msg.sender != merchant) revert NotMerchant(msg.sender);
        _;
    }

    // ============ EXTERNAL FUNCTIONS ============

    /// @notice Onboard a new merchant
    /// @param metadataURI Link to off-chain metadata (IPFS/HTTP)
    /// @dev WHY external: called by merchant once; no internal use.
    /// @dev WHY custom error: cheaper, testable via `expectRevert`.
    /// @dev SECURITY: Prevents re-onboarding; metadata cannot be empty.
    function onboard(string calldata metadataURI) external {
        if (bytes(metadataURI).length == 0) revert InvalidMetadata();
        if (merchants[msg.sender].onboardedAt != 0) revert AlreadyOnboarded(msg.sender);

        merchants[msg.sender] = Merchant({metadataURI: metadataURI, active: true, onboardedAt: block.timestamp});
        allMerchants.push(msg.sender);

        emit MerchantOnboarded(msg.sender, metadataURI);
    }

    /// @notice Update merchant's off-chain metadata URI
    /// @param newMetadataURI New metadata link
    /// @dev WHY inline checks (not modifier): correct order - check onboarded BEFORE active.
    ///       For uninitialized merchants, active == false (default), would incorrectly hit MerchantAlreadyPaused.
    function updateMetadata(string calldata newMetadataURI) external {
        if (merchants[msg.sender].onboardedAt == 0) revert NotOnboarded(msg.sender);
        if (!merchants[msg.sender].active) revert MerchantAlreadyPaused(msg.sender);
        if (bytes(newMetadataURI).length == 0) revert InvalidMetadata();

        merchants[msg.sender].metadataURI = newMetadataURI;
        emit MerchantMetadataUpdated(msg.sender, newMetadataURI);
    }

    /// @notice Admin pauses a merchant (stops them from creating payments)
    /// @param merchant Address to pause
    /// @dev WHY onlyOwner: only admin can pause; Ownable enforces this.
    /// @dev WHY event indexed: indexer can track paused merchants.
    function pauseMerchant(address merchant) external onlyOwner {
        if (merchants[merchant].onboardedAt == 0) revert NotOnboarded(merchant);
        if (!merchants[merchant].active) revert MerchantAlreadyPaused(merchant);

        merchants[merchant].active = false;
        emit MerchantPaused(merchant, msg.sender);
    }

    /// @notice Admin unpauses a merchant
    /// @param merchant Address to unpause
    /// @dev WHY onlyOwner: only admin can unpause.
    function unpauseMerchant(address merchant) external onlyOwner {
        if (merchants[merchant].onboardedAt == 0) revert NotOnboarded(merchant);
        if (merchants[merchant].active) revert AlreadyOnboarded(merchant);

        merchants[merchant].active = true;
        emit MerchantUnpaused(merchant, msg.sender);
    }

    // ============ VIEW FUNCTIONS ============

    /// @notice Check if address is an active merchant
    /// @param merchant Address to check
    /// @return bool True if onboarded and not paused
    function isActiveMerchant(address merchant) external view returns (bool) {
        return merchants[merchant].onboardedAt != 0 && merchants[merchant].active;
    }

    /// @notice Get merchant's metadata URI
    /// @param merchant Address to query
    /// @return string Metadata URI (empty if not onboarded)
    function getMetadataURI(address merchant) external view returns (string memory) {
        return merchants[merchant].metadataURI;
    }

    /// @notice Get merchant's onboard timestamp
    /// @param merchant Address to query
    /// @return uint256 Timestamp (0 if not onboarded)
    function getOnboardedAt(address merchant) external view returns (uint256) {
        return merchants[merchant].onboardedAt;
    }

    /// @notice Get total number of onboarded merchants
    /// @return uint256 Count
    function totalMerchants() external view returns (uint256) {
        return allMerchants.length;
    }

    /// @notice Get merchant address by index (for admin UI pagination)
    /// @param index Index in allMerchants array
    /// @return address Merchant address
    function getMerchantAt(uint256 index) external view returns (address) {
        return allMerchants[index];
    }
}
