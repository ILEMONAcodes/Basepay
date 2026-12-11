# Spend permission IDs after the escrow refactor

## What we built

- Return the ID of the permission the library stored.
- Use the escrow's configured token address in the ID calculation and the stored record.
- Check the ID in the creation event, the return value, and the storage lookup.

## Code tour

1. `PaymentEscrow.createSpendPermission` passes its configured token address to `SpendPermissionLib.createSpendPermission`. The wrapper assigns the result to its named return variable and emits that same ID. Skipping the assignment leaves the return variable at its default value of zero.
2. The library's creation function is internal so it can work with the escrow's storage mappings. It validates the caller and permission terms, computes the ID from those terms, checks for a duplicate, and initializes the record under that ID.
3. `chargeOnSpendPermission` and `revokeSpendPermission` look up the record by ID. A charge also includes the ID in the signed message, which ties that authorization to the permission the payer intended. The charge path returns the `ZeroAmount` error for a zero-value charge.

```text
Create permission -> compute ID -> store permission under ID
                                -> emit and return ID
Charge or revoke  -> use ID     -> look up the same permission
```

## Glossary

- **Named return variable** is a local variable declared in the `returns` clause. Solidity returns its value when execution reaches the end of the function.
- **Mapping key** identifies an entry in a Solidity mapping. A different key selects a different entry.
- **Token-bound ID** includes the configured token address among the fields hashed to produce the ID.

## Break it

In a temporary copy, remove only the `permissionId =` assignment before the library call. Run `forge test --match-test testCreateSpendPermission_Success`. The library still stores the permission, but the emitted ID is zero and the event assertion fails.

## Security

The library checks whether the payer or owner is creating the permission and rejects a duplicate ID before writing storage. Subsequent use checks the stored permission, and a charge verifies that the payer signed for that ID and period. These checks rely on creation, the event, and later use sharing the same identifier.

## Checkpoint

1. What does a named `bytes32` return variable contain if the function never assigns it?
2. Why does the library receive the configured token address before hashing the permission?
3. Why does the payer's charge signature include the permission ID?

<details>
<summary>Answers</summary>

1. Its default value is 32 bytes of zeros.
2. The token is part of the original ID formula. The hash and stored permission must describe the same token.
3. It binds the signed authorization to the permission the payer intended to charge.

</details>
