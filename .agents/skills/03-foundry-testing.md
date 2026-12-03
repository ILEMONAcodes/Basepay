# Skill 03: Foundry Testing & Deployment

Layout: src/ | test/unit | test/fuzz | test/invariant | test/fork | script/ | docs/

## Required per contract
1. **Unit:** happy path, every revert (`vm.expectRevert(Err.selector)`), every event (`vm.expectEmit`).
2. **Role tests:** each privileged function: works for the right role AND is rejected for the wrong one.
3. **Fuzz:** `bound()` inputs; set runs in foundry.toml (1000+; 10k for split math).
4. **Invariant (handler-based):** escrow balance == sum of open authorizations; splits sum exactly to input; funds never created or destroyed.
5. **Fork tests** on Base Sepolia (`--fork-url`, RPC from .env) for real USDC behavior.
6. **Replay test:** same paymentId/event twice => rejected or no-op.
7. Cheatcodes to teach: `deal`, `prank`, `warp`, `makeAddr`. MockUSDC must use 6 decimals.

## Commands
`forge build && forge test -vv && forge fmt`; `forge test --match-contract X -vvvv`; `forge coverage`; `forge snapshot`.
Explain every failure before fixing it.

## Deploy (Sepolia only)
- `cast wallet import deployer --interactive` (I type the key; you never see it).
- Simulate first (no --broadcast), show me the output, then `--broadcast --account deployer`.
- Verify on the explorer using the docs-confirmed flow. Record addresses + tx hashes in docs/DEPLOYMENTS.md.
- Comment every line of the deploy script as a teaching artifact.
