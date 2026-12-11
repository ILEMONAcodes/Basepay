// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Strings.sol";
import "@openzeppelin/contracts/utils/Base64.sol";

/// @title PurchaseReceipt — Soulbound ERC-721 Receipt
/// @notice Non-transferable token minted on successful payment capture
/// @dev WHY ERC721: standard metadata (tokenURI), wallet support, indexing via Transfer events (mint only)
/// @dev WHY Soulbound: receipt stays with buyer; no secondary market, no phishing via fake transfers
/// @dev WHY Ownable: admin can set PaymentEscrow address; receipt contract doesn't need complex roles
contract PurchaseReceipt is ERC721, Ownable {
    // ============ ERRORS ============
    error SoulboundNonTransferable();
    error NotEscrowContract();
    error ReceiptNotFound();

    // ============ STATE ============
    /// @dev PaymentEscrow contract authorized to mint receipts
    /// @dev WHY immutable: set once in constructor, never changes (no upgrade path in MVP)
    address public immutable escrowContract;

    /// @dev Receipt data stored per tokenId (immutable after mint)
    struct ReceiptData {
        bytes32 paymentId; // Links to PaymentEscrow paymentId
        address payer; // Who paid (token owner)
        address merchant; // Who received payment
        uint256 amount; // Total USDC paid (6 decimals)
        uint256 timestamp; // Block timestamp at mint
        bytes32 orderRef; // Merchant's order reference
        bytes metadata; // JSON blob: items, shipping, etc.
    }

    mapping(uint256 => ReceiptData) public receipts;
    mapping(address => uint256[]) public payerReceipts;
    uint256 public nextTokenId;

    // ============ CONSTRUCTOR ============
    /// @param _escrowContract PaymentEscrow address (only minter)
    /// @param _name Token name (e.g., "BasePay Receipt")
    /// @param _symbol Token symbol (e.g., "BPR")
    constructor(address _escrowContract, string memory _name, string memory _symbol)
        ERC721(_name, _symbol)
        Ownable(msg.sender)
    {
        if (_escrowContract == address(0)) revert NotEscrowContract();
        escrowContract = _escrowContract;
    }

    // ============ MINT (only PaymentEscrow) ============
    /// @notice Mint a soulbound receipt for a successful payment
    /// @param payer Buyer who paid (receives the token)
    /// @param merchant Seller who received payment
    /// @param amount Total USDC amount paid (6 decimals)
    /// @param paymentId PaymentEscrow paymentId for cross-reference
    /// @param orderRef Merchant's order reference (keccak256 of order ID)
    /// @param metadata JSON blob with items, shipping, etc.
    /// @dev WHY external + onlyEscrow: only PaymentEscrow can mint after verified capture/charge
    /// @dev WHY returns tokenId: caller may need it for indexing
    /// @dev SECURITY: ReceiptData immutable after mint — no update function
    function mintReceipt(
        address payer,
        address merchant,
        uint256 amount,
        bytes32 paymentId,
        bytes32 orderRef,
        bytes calldata metadata
    ) external returns (uint256 tokenId) {
        if (msg.sender != escrowContract) revert NotEscrowContract();

        tokenId = nextTokenId;
        nextTokenId++;

        // Store receipt data
        receipts[tokenId] = ReceiptData({
            paymentId: paymentId,
            payer: payer,
            merchant: merchant,
            amount: amount,
            timestamp: block.timestamp,
            orderRef: orderRef,
            metadata: metadata
        });

        // Track for payer's "My Receipts" page
        payerReceipts[payer].push(tokenId);

        // Mint soulbound token to payer
        _safeMint(payer, tokenId);

        emit ReceiptMinted(tokenId, payer, merchant, amount, paymentId);
    }

    // ============ SOULBOUND ENFORCEMENT ============
    /// @dev Override _update to block ALL transfers (mint from 0, burn to 0 allowed)
    /// @dev WHY override _update: single point of control for mint/transfer/burn in ERC721 v5
    /// @dev SECURITY: Any transfer attempt (to != 0 && from != 0) reverts — token stays with original mintee
    /// @dev In ERC721 v5: _update(address to, uint256 tokenId, address auth) - auth is caller for auth checks
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        // Get current owner to check if this is a mint/burn vs transfer
        address from = _ownerOf(tokenId);
        // Allow mint (from == 0) and burn (to == 0), block transfers
        if (to != address(0) && from != address(0)) {
            revert SoulboundNonTransferable();
        }
        return super._update(to, tokenId, auth);
    }

    // ============ METADATA (tokenURI) ============
    /// @notice Returns Base64-encoded JSON metadata (no IPFS dependency)
    /// @dev WHY Base64 on-chain: works without IPFS, gateway, or off-chain hosting
    /// @dev WHY override: ERC721 requires tokenURI for marketplace/wallet display
    /// @dev MATH: Base64 encoding adds ~33% size; receipt JSON ~500 bytes → ~670 bytes URI
    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        ReceiptData storage r = receipts[tokenId];
        if (r.payer == address(0)) revert ReceiptNotFound();

        // Build JSON: {"name": "...", "description": "...", "image": "...", "attributes": [...]}
        string memory name = string(abi.encodePacked("BasePay Receipt #", Strings.toString(tokenId)));
        string memory description = "Proof of payment on Base Sepolia";
        string memory image =
            "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSI0MDAiIGhlaWdodD0iNDAwIj48cmVjdCB3aWR0aD0iMTAwJSIgaGVpZ2h0PSIxMDAlIiBmaWxsPSIjMDA1MmZmIi8+PHRleHQgeD0iNTAlIiB5PSI1MCUiIGZvbnQtZmFtaWx5PSJBcmlhbCIgZm9udC1zaXplPSI0MCIgZmlsbD0id2hpdGUiIHRleHQtYW5jaG9yPSJtaWRkbGUiIGRvbWluYW50LWJhc2VsaW5lPSJtaWRkbGUiPkJhc2VQYXk8L3RleHQ+PC9zdmc+";

        // Format amount as USDC with 2 decimal places (6 decimals / 10000)
        uint256 whole = r.amount / 1_000_000;
        uint256 frac = (r.amount % 1_000_000) / 10000;

        // Attributes array
        string memory attrs = string(
            abi.encodePacked(
                "[",
                '{"trait_type":"Amount (USDC)","value":"',
                Strings.toString(whole),
                ".",
                Strings.toString(frac),
                '"}',
                ',{"trait_type":"Merchant","value":"',
                r.merchant,
                '"}',
                ',{"trait_type":"Timestamp","value":"',
                Strings.toString(r.timestamp),
                '"}',
                ',{"trait_type":"Payment ID","value":"',
                bytes32ToString(r.paymentId),
                '"}',
                ',{"trait_type":"Order Ref","value":"',
                bytes32ToString(r.orderRef),
                '"}',
                "]"
            )
        );

        string memory json = string(
            abi.encodePacked(
                '{"name":"', name, '","description":"', description, '","image":"', image, '","attributes":', attrs, "}"
            )
        );

        return string(abi.encodePacked("data:application/json;base64,", Base64.encode(bytes(json))));
    }

    // ============ BURN (owner only) ============
    /// @notice Burn a receipt (owner only)
    /// @dev WHY external: allows owner to remove their receipt if needed
    /// @dev SECURITY: Only token owner can burn; escrow cannot burn
    function burnReceipt(uint256 tokenId) external {
        address owner = ownerOf(tokenId);
        if (msg.sender != owner) revert ERC721InvalidSender(owner);
        // Clear receipt data so getReceipt reverts
        delete receipts[tokenId];
        _burn(tokenId);
    }

    // ============ VIEW FUNCTIONS ============
    /// @notice Get full receipt data for a tokenId
    function getReceipt(uint256 tokenId) external view returns (ReceiptData memory) {
        ReceiptData storage r = receipts[tokenId];
        if (r.payer == address(0)) revert ReceiptNotFound();
        return r;
    }

    /// @notice Get all receipt tokenIds for a payer
    function getPayerReceipts(address payer) external view returns (uint256[] memory) {
        return payerReceipts[payer];
    }

    /// @notice Total receipts minted
    function totalReceipts() external view returns (uint256) {
        return nextTokenId;
    }

    // ============ INTERNAL HELPERS ============
    /// @dev Convert bytes32 to hex string for JSON attributes
    /// @dev Uses same pattern as OpenZeppelin Strings.toHexString
    function bytes32ToString(bytes32 value) internal pure returns (string memory) {
        bytes memory buffer = new bytes(66);
        buffer[0] = "0";
        buffer[1] = "x";
        for (uint256 i = 65; i > 1; --i) {
            buffer[i] = _HEX_DIGITS[uint8(uint256(value) & 0xf)];
            value = bytes32(uint256(value) >> 4);
        }
        return string(buffer);
    }

    bytes16 private constant _HEX_DIGITS = "0123456789abcdef";

    // ============ EVENTS ============
    event ReceiptMinted(
        uint256 indexed tokenId, address indexed payer, address indexed merchant, uint256 amount, bytes32 paymentId
    );
}
