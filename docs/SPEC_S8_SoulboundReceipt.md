# SPEC S8: Soulbound Purchase Receipt (P1-12)

## Overview
A non-transferable (soulbound) ERC-721 token minted on successful payment capture. Serves as an on-chain receipt that:
- Proves payment occurred (cryptographic evidence)
- Stores payment metadata (amount, merchant, timestamp, items)
- Cannot be transferred — stays with the original buyer
- Enables "My Receipts" UI page for buyers

---

## Contract: `PurchaseReceipt` (new file: `src/PurchaseReceipt.sol`)

### Inheritance
```solidity
ERC721 (OpenZeppelin) + Ownable
```

### State
```solidity
// Payment receipt data (immutable once minted)
struct ReceiptData {
    bytes32 paymentId;      // links to PaymentEscrow paymentId
    address payer;          // who paid
    address merchant;       // who received
    uint256 amount;         // total USDC paid
    uint256 timestamp;      // block.timestamp at mint
    bytes32 orderRef;       // merchant's order reference (e.g., "order-123")
    bytes metadata;         // JSON blob: items, shipping, etc.
}

// Token ID → ReceiptData
mapping(uint256 => ReceiptData) public receipts;

// Payer → array of tokenIds they own
mapping(address => uint256[]) public payerReceipts;

// Next token ID (sequential)
uint256 public nextTokenId;
```

### Functions

#### `mintReceipt()` — **external, only PaymentEscrow**
```solidity
function mintReceipt(
    address payer,
    address merchant,
    uint256 amount,
    bytes32 paymentId,
    bytes32 orderRef,
    bytes calldata metadata
) external onlyEscrow returns (uint256 tokenId)
```
- Called by `PaymentEscrow` after successful `capture()` or `charge()`
- Mints new soulbound token to `payer`
- Stores `ReceiptData` with all fields
- Emits `ReceiptMinted(tokenId, payer, merchant, amount, paymentId)`
- Returns `tokenId`

#### `tokenURI()` — **public view**
```solidity
function tokenURI(uint256 tokenId) public view override returns (string)
```
- Returns JSON metadata URI (Base64 encoded or IPFS)
- Includes: name, description, image, attributes (amount, merchant, timestamp, paymentId, orderRef)
- For MVP: return Base64-encoded JSON on-chain (no IPFS dependency)

#### **Soulbound enforcement** — **override ERC721 transfer functions**
```solidity
function _update(address to, address from, uint256 tokenId) internal override
```
- Revert if `to != address(0)` (any transfer attempt)
- Allow minting (`from == address(0)`) and burning (`to == address(0)`) only
- Custom error: `SoulboundNonTransferable()`

#### View functions
```solidity
function getReceipt(uint256 tokenId) external view returns (ReceiptData memory)
function getPayerReceipts(address payer) external view returns (uint256[] memory)
function totalReceipts() external view returns (uint256)
```

### Events
```solidity
event ReceiptMinted(uint256 indexed tokenId, address indexed payer, address indexed merchant, uint256 amount, bytes32 paymentId);
```

### Custom Errors
```solidity
error SoulboundNonTransferable();
error NotEscrowContract();
error ReceiptNotFound();
```

---

## Integration with PaymentEscrow

### Changes to `PaymentEscrow.sol`:
1. Add `PurchaseReceipt public immutable receiptContract;` to constructor
2. In `capture()` (when status becomes CAPTURED): call `receiptContract.mintReceipt(...)`
3. In `charge()` (success): call `receiptContract.mintReceipt(...)`
4. Pass: `payer`, `receiver`, `amount`, `paymentId`, `orderRef` (new PaymentInfo field), `metadata` (new PaymentInfo field)

### New `PaymentInfo` fields:
```solidity
struct PaymentInfo {
    // ... existing fields ...
    bytes32 orderRef;     // merchant's order ID (e.g., keccak256("order-123"))
    bytes metadata;       // JSON: items, shipping, customer info
}
```

---

## Test Coverage (unit + fuzz)

| Test | Purpose |
|---|---|
| `testMintReceipt_Success` | Happy path: mint, verify data, event |
| `testMintReceipt_OnlyEscrow` | Revert if caller != PaymentEscrow |
| `testTokenURI_ReturnsValidJSON` | tokenURI decodes to correct fields |
| `testTransfer_Reverts_Soulbound` | transferFrom, safeTransferFrom, transfer revert |
| `testPayerReceipts_Tracked` | payerReceipts[payer] includes tokenId |
| `testFuzz_MintMultiple` | Fuzz: mint N receipts, all tracked correctly |
| `testFuzz_ReceiptDataIntegrity` | Fuzz: random inputs, stored data matches input |

---

## Security Considerations
- **Soulbound** = no secondary market, no phishing via fake transfers
- **OnlyEscrow** minting = prevents spam/fake receipts
- **On-chain metadata** = no IPFS dependency for MVP; Base64 JSON in tokenURI
- **Gas** = tokenURI Base64 encoding costs ~50k gas; acceptable for receipt viewing

---

## UI Screen: "My Receipts"
- Query `PurchaseReceipt.getPayerReceipts(userAddress)`
- For each tokenId: call `tokenURI()` → decode JSON → display card
- Card shows: merchant name, amount, date, orderRef, items (from metadata)
- Click → expand full JSON

---

## Acceptance Criteria
- [ ] `PurchaseReceipt.sol` compiles and deploys
- [ ] `PaymentEscrow` updated with `receiptContract` + `mintReceipt` calls
- [ ] All 7 tests pass (unit + fuzz)
- [ ] Soulbound: `transferFrom` reverts with `SoulboundNonTransferable`
- [ ] `tokenURI` returns valid JSON with all receipt fields
- [ ] Fuzz runs 1000+ iterations without failure