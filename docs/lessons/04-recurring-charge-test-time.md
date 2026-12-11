# Test timestamps and recurring-charge signatures

## What we built

- Capture the permission start through Foundry before advancing test time.
- Derive each warp target from the permission's start or expiry.
- Assert the second period's start before signing its charge.

## Code tour

1. The lifecycle test saves its initial time through `vm.getBlockTimestamp()`. `vm.warp` then sets the test clock just inside the second period.
2. `_calcPeriodStart` reads the simulated time and rounds down to the start of the active period. The test checks that the result is exactly one period after the original start.
3. The signature helper signs that period start along with the permission ID, receiver, and amount. The escrow computes the period start independently and verifies the signature against its own digest.

## Glossary

- **Warp** is a Forge cheatcode that sets the simulated block timestamp.
- **Period start** is the first timestamp of the current allowance window.
- **Digest** is the hash the payer signs and the contract verifies.

## Break it

In a temporary copy, replace `periodStart2` with `periodStart1` only in the second signature helper call. The permission and payer are the same, but the second charge uses a different period in its digest and the test should fail with `InvalidSignature()`.

## Security

Including the period start in the signed charge prevents a signature from an earlier period from authorizing a charge in a later period. The test now checks its time input before it signs.

## Checkpoint

1. Why is it safe for Solidity to assume the block timestamp stays constant during a transaction?
2. If a permission starts at time 100 and has 30-second periods, what period start is signed at time 131?
3. Why does a first-period signature fail verification during the second period?

<details>
<summary>Answers</summary>

1. Transactions execute within a single block. Forge's test cheatcode can change the simulated time during the test.
2. The second period starts at 130.
3. The contract hashes the current period start, so it verifies a different digest from the one the payer signed.

</details>
