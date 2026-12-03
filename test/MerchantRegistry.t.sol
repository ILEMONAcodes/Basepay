// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MerchantRegistry.sol";

/// @title MerchantRegistry Unit + Role Tests
/// @notice Covers: onboard, updateMetadata, pause/unpause, view functions, access control
/// @dev Tests follow: happy path, every revert, every event, role checks
contract MerchantRegistryTest is Test {
    MerchantRegistry registry;
    address admin = makeAddr("admin");
    address merchant1 = makeAddr("merchant1");
    address merchant2 = makeAddr("merchant2");
    address stranger = makeAddr("stranger");

    function setUp() public {
        registry = new MerchantRegistry(admin);
    }

    // ============ HAPPY PATH TESTS ============

    function testOnboard_Success() public {
        vm.prank(merchant1);
        // expectEmit MUST come before the call that emits
        vm.expectEmit(true, true, false, true);
        emit MerchantRegistry.MerchantOnboarded(merchant1, "ipfs://QmMetadata1");
        registry.onboard("ipfs://QmMetadata1");

        assertEq(registry.getMetadataURI(merchant1), "ipfs://QmMetadata1");
        assertTrue(registry.isActiveMerchant(merchant1));
        assertEq(registry.getOnboardedAt(merchant1), block.timestamp);
        assertEq(registry.totalMerchants(), 1);
        assertEq(registry.getMerchantAt(0), merchant1);
    }

    function testUpdateMetadata_Success() public {
        _onboardMerchant(merchant1, "ipfs://old");

        vm.prank(merchant1);
        vm.expectEmit(true, true, false, true);
        emit MerchantRegistry.MerchantMetadataUpdated(merchant1, "ipfs://new");
        registry.updateMetadata("ipfs://new");

        assertEq(registry.getMetadataURI(merchant1), "ipfs://new");
    }

    function testPauseMerchant_Success() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(admin);
        vm.expectEmit(true, true, true, true);
        emit MerchantRegistry.MerchantPaused(merchant1, admin);
        registry.pauseMerchant(merchant1);

        assertFalse(registry.isActiveMerchant(merchant1));
        // onboarded check via view function
        assertFalse(bytes(registry.getMetadataURI(merchant1)).length == 0);
    }

    function testUnpauseMerchant_Success() public {
        _onboardMerchant(merchant1, "ipfs://meta");
        vm.prank(admin);
        registry.pauseMerchant(merchant1);

        vm.prank(admin);
        vm.expectEmit(true, true, true, true);
        emit MerchantRegistry.MerchantUnpaused(merchant1, admin);
        registry.unpauseMerchant(merchant1);

        assertTrue(registry.isActiveMerchant(merchant1));
    }

    function testMultipleMerchants() public {
        _onboardMerchant(merchant1, "ipfs://m1");
        _onboardMerchant(merchant2, "ipfs://m2");

        assertEq(registry.totalMerchants(), 2);
        assertEq(registry.getMerchantAt(0), merchant1);
        assertEq(registry.getMerchantAt(1), merchant2);
    }

    // ============ REVERT TESTS ============

    function testOnboard_Revert_AlreadyOnboarded() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(merchant1);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.AlreadyOnboarded.selector, merchant1));
        registry.onboard("ipfs://meta2");
    }

    function testOnboard_Revert_EmptyMetadata() public {
        vm.prank(merchant1);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.InvalidMetadata.selector));
        registry.onboard("");
    }

    function testUpdateMetadata_Revert_NotOnboarded() public {
        // stranger is not onboarded
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.NotOnboarded.selector, stranger));
        registry.updateMetadata("ipfs://new");
    }

    function testUpdateMetadata_Revert_MerchantPaused() public {
        _onboardMerchant(merchant1, "ipfs://meta");
        vm.prank(admin);
        registry.pauseMerchant(merchant1);

        vm.prank(merchant1);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.MerchantAlreadyPaused.selector, merchant1));
        registry.updateMetadata("ipfs://new");
    }

    function testUpdateMetadata_Revert_EmptyMetadata() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(merchant1);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.InvalidMetadata.selector));
        registry.updateMetadata("");
    }

    function testPauseMerchant_Revert_NotOnboarded() public {
        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.NotOnboarded.selector, stranger));
        registry.pauseMerchant(stranger);
    }

    function testPauseMerchant_Revert_AlreadyPaused() public {
        _onboardMerchant(merchant1, "ipfs://meta");
        vm.prank(admin);
        registry.pauseMerchant(merchant1);

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.MerchantAlreadyPaused.selector, merchant1));
        registry.pauseMerchant(merchant1);
    }

    function testUnpauseMerchant_Revert_NotOnboarded() public {
        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.NotOnboarded.selector, stranger));
        registry.unpauseMerchant(stranger);
    }

    function testUnpauseMerchant_Revert_AlreadyActive() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(MerchantRegistry.AlreadyOnboarded.selector, merchant1));
        registry.unpauseMerchant(merchant1);
    }

    function testPauseMerchant_Revert_NotOwner() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(stranger);
        vm.expectRevert(); // Ownable: onlyOwner
        registry.pauseMerchant(merchant1);
    }

    function testUnpauseMerchant_Revert_NotOwner() public {
        _onboardMerchant(merchant1, "ipfs://meta");
        vm.prank(admin);
        registry.pauseMerchant(merchant1);

        vm.prank(stranger);
        vm.expectRevert(); // Ownable: onlyOwner
        registry.unpauseMerchant(merchant1);
    }

    // ============ VIEW FUNCTION TESTS ============

    function testIsActiveMerchant() public {
        assertFalse(registry.isActiveMerchant(merchant1));

        _onboardMerchant(merchant1, "ipfs://meta");
        assertTrue(registry.isActiveMerchant(merchant1));

        vm.prank(admin);
        registry.pauseMerchant(merchant1);
        assertFalse(registry.isActiveMerchant(merchant1));
    }

    function testGetMetadataURI() public {
        assertEq(registry.getMetadataURI(merchant1), "");
        _onboardMerchant(merchant1, "ipfs://meta");
        assertEq(registry.getMetadataURI(merchant1), "ipfs://meta");
    }

    function testGetOnboardedAt() public {
        assertEq(registry.getOnboardedAt(merchant1), 0);
        _onboardMerchant(merchant1, "ipfs://meta");
        assertEq(registry.getOnboardedAt(merchant1), block.timestamp);
    }

    function testTotalMerchants() public {
        assertEq(registry.totalMerchants(), 0);
        _onboardMerchant(merchant1, "ipfs://m1");
        assertEq(registry.totalMerchants(), 1);
        _onboardMerchant(merchant2, "ipfs://m2");
        assertEq(registry.totalMerchants(), 2);
    }

    function testGetMerchantAt() public {
        _onboardMerchant(merchant1, "ipfs://m1");
        _onboardMerchant(merchant2, "ipfs://m2");

        assertEq(registry.getMerchantAt(0), merchant1);
        assertEq(registry.getMerchantAt(1), merchant2);
    }

    // ============ ROLE TESTS (admin vs merchant vs stranger) ============

    function testRole_AdminCanPauseUnpause() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        // Admin can pause
        vm.prank(admin);
        registry.pauseMerchant(merchant1);
        assertFalse(registry.isActiveMerchant(merchant1));

        // Admin can unpause
        vm.prank(admin);
        registry.unpauseMerchant(merchant1);
        assertTrue(registry.isActiveMerchant(merchant1));
    }

    function testRole_MerchantCanUpdateOwnMetadata() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(merchant1);
        registry.updateMetadata("ipfs://new");
        assertEq(registry.getMetadataURI(merchant1), "ipfs://new");
    }

    function testRole_MerchantCanOnlyUpdateOwn() public {
        _onboardMerchant(merchant1, "ipfs://m1");
        _onboardMerchant(merchant2, "ipfs://m2");

        // merchant1 updates their own data - should succeed
        vm.prank(merchant1);
        registry.updateMetadata("ipfs://m1-updated");
        assertEq(registry.getMetadataURI(merchant1), "ipfs://m1-updated");

        // merchant2's data unchanged
        assertEq(registry.getMetadataURI(merchant2), "ipfs://m2");
    }

    function testRole_StrangerCannotPause() public {
        _onboardMerchant(merchant1, "ipfs://meta");

        vm.prank(stranger);
        vm.expectRevert(); // Ownable
        registry.pauseMerchant(merchant1);
    }

    function testRole_StrangerCannotOnboardForOthers() public {
        // onboard uses msg.sender, so stranger can only onboard themselves
        vm.prank(stranger);
        registry.onboard("ipfs://stranger");
        assertTrue(registry.isActiveMerchant(stranger));
    }

    // ============ HELPER ============

    function _onboardMerchant(address merchant, string memory uri) internal {
        vm.prank(merchant);
        registry.onboard(uri);
    }
}
