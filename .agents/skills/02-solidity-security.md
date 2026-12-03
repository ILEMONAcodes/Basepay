# Skill 02: Solidity Security (AI-written code is plausible, not safe)

## Defaults
- Exact pragma 0.8.x, custom errors, an event for every state change.
- OpenZeppelin for SafeERC20 / ReentrancyGuard / AccessControl / Pausable (ask before adding; explain why).
- **Checks-Effects-Interactions** always; `nonReentrant` on functions that move tokens.
- SafeERC20 for transfers; document token assumptions (USDC: 6 decimals, no fee-on-transfer, can blacklist addresses).
- Explicit roles. No `tx.origin`. Document what each role can do and who can stop them.
- Pull over push where one failing recipient could block others.
- Money math: integers only, multiply before divide, state rounding direction, no dust. Basis points: 10_000 = 100%.
- `block.timestamp` only for coarse windows (expiry, refund window).
- Signatures (if any): EIP-712, nonce + deadline, chain ID in domain.
- Idempotency: every payment has a unique ID; reuse reverts.
- No unbounded loops over user-controlled arrays without a cap.
- Not upgradeable by default.

## Per-contract checklist (copy into the lesson file and tick)
[ ] reentrancy [ ] access control [ ] rounding/dust [ ] state-machine legality (no capture after void)
[ ] expiry edges [ ] zero address/amount [ ] front-running/griefing [ ] events complete [ ] gas DoS

## Tools
forge build/test/coverage/fmt, `slither .` if installed. Report findings honestly. Testnet only until a human audit.
