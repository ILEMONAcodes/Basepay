# Lesson 01: MerchantRegistry (S1 — P1-01)

## What We Built (3 lines)
1. **MerchantRegistry.sol** — Onboards merchants with metadata URI, allows admin to pause/unpause, provides view functions.
2. **26 unit tests** covering happy paths, every revert, every event, and role-based access control.
3. **OpenZeppelin Ownable** for admin role; custom errors; indexed events for off-chain indexing.

---

## Code Tour

### State
```solidity
struct Merchant {
    string metadataURI;  // IPFS/HTTP link to off-chain metadata
    bool active;         // false = paused by admin
    uint256 onboardedAt; // timestamp for sorting/history
}
mapping(address => Merchant) public merchants;
address[] public allMerchants;
```
- **`mapping`** = O(1) lookup by address
- **`allMerchants`** = simple enumeration for admin UI (bounded by total merchants)

### Errors (Custom — Cheaper Than Strings)
```solidity
error AlreadyOnboarded(address merchant);
error NotOnboarded(address merchant);
error MerchantAlreadyPaused(address merchant);
error NotMerchant(address caller);
error InvalidMetadata();
```
Tested via `vm.expectRevert(abi.encodeWithSelector(Error.selector, args))`.

### Events (Indexed for Indexers)
```solidity
event MerchantOnboarded(address indexed merchant, string metadataURI);
event MerchantMetadataUpdated(address indexed merchant, string newMetadataURI);
event MerchantPaused(address indexed merchant, address indexed admin);
event MerchantUnpaused(address indexed merchant, address indexed admin);
```
- **`indexed`** on `merchant` + `admin` → filter logs by address off-chain

### External Functions

| Function | Caller | Checks | State Change | Event |
|----------|--------|--------|--------------|-------|
| `onboard(metadataURI)` | Merchant (msg.sender) | not empty, not already onboarded | merchants[msg.sender] = {...}, push to allMerchants | MerchantOnboarded |
| `updateMetadata(newURI)` | Merchant (msg.sender) | onboarded, active, not empty | metadataURI = newURI | MerchantMetadataUpdated |
| `pauseMerchant(merchant)` | Admin (onlyOwner) | onboarded, not already paused | active = false | MerchantPaused |
| `unpauseMerchant(merchant)` | Admin (onlyOwner) | onboarded, not already active | active = true | MerchantUnpaused |

### View Functions
```solidity
isActiveMerchant(merchant) → bool
getMetadataURI(merchant) → string
getOnboardedAt(merchant) → uint256
totalMerchants() → uint256
getMerchantAt(index) → address
```

---

## Glossary

| Term | Meaning |
|------|---------|
| **Ownable** | OZ contract: single `owner` address, `onlyOwner` modifier, `transferOwnership` |
| **Custom error** | `error Name(type arg)` — 4-byte selector, ABI-encoded args, cheaper than revert strings |
| **Indexed event** | `event E(address indexed a)` — topic filterable; up to 3 indexed params |
| **Modifier** | Reusable `modifier name { if (cond) revert; _; }` — runs before function body |
| **`msg.sender`** | Direct caller of the function (EOA or contract) |
| **`vm.prank(addr)`** | Forge cheatcode: next call executes as `addr` |
| **`vm.expectRevert(abi.encodeWithSelector(...))`** | Expect exact custom error with args |
| **`vm.expectEmit`** | Must come **before** the call that emits; matches topic + data |

---

## Break It Exercise

**Change:** In `onboard()`, remove the `AlreadyOnboarded` check.

```solidity
// Comment this out:
if (merchants[msg.sender].onboardedAt != 0) revert AlreadyOnboarded(msg.sender);
```

**Run:** `forge test --match-test testOnboard_Revert_AlreadyOnboarded -vv`

**Watch it fail:** Test expects revert, but second `onboard` succeeds (overwrites metadata, duplicates in `allMerchants`).

**Why it matters:** Duplicate onboarding breaks `totalMerchants()`, `getMerchantAt()`, and lets merchants reset their metadata arbitrarily.

---

## Attack Thinking

| Attack | How Code Stops It |
|--------|-------------------|
| **Re-onboard to reset metadata** | `AlreadyOnboarded` revert on second call |
| **Stranger updates merchant's metadata** | `updateMetadata` checks `onboardedAt != 0` + `active` — only onboarded+active merchants |
| **Pause non-existent merchant** | `NotOnboarded` revert |
| **Admin pause by stranger** | `onlyOwner` modifier (Ownable) |
| **Metadata spam (empty strings)** | `InvalidMetadata` revert on empty |
| **Front-run onboarding** | Not applicable — onboarding is permissionless (any address can onboard once) |

---

## Quiz Questions (answers at bottom)

### Q1: Conceptual
Why does `updateMetadata` check `onboardedAt != 0` **before** `active`? What happens if the order is reversed?

### Q2: Code Reading
In the test `testOnboard_Success`, why must `vm.expectEmit` be placed **before** `registry.onboard(...)`?

### Q3: Security
The `onlyMerchant(address merchant)` modifier checks `msg.sender != merchant`. Why was this modifier **removed** from `updateMetadata`?

---

## Answers (hidden — scroll down)

<details>
<summary>Click to reveal answers</summary>

**A1:** For uninitialized addresses, `active` defaults to `false`. If we check `!active` first, an uninitialized merchant would incorrectly hit `MerchantAlreadyPaused` instead of `NotOnboarded`. Order matters: **existence check before state check**.

**A2:** `vm.expectEmit` registers an expectation for the **next** emit. If placed after the call, the event already fired and the expectation misses it. The trace shows: `expectEmit` → call → emit → match.

**A3:** The modifier was buggy: `onlyMerchant(msg.sender)` expands to `if (msg.sender != msg.sender) revert NotMerchant(msg.sender)` — always false! It never reverted. Replaced with explicit `onboardedAt != 0` check which correctly verifies the caller is onboarded.

</details>