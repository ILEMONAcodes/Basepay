# Skill 06: x402 Paid API + Buyer Agent (P1-10, P1-11)

Research first (skill 01): current x402 docs on docs.base.org: facilitator vs self-verify, SDKs, network/asset identifiers.
Do not guess header names or payload shapes.

## Teach
- Flow: request -> 402 with payment requirements -> client signs -> retry with payment header -> server verifies/settles -> 200.
- Fixed price per call first, then usage-based settlement (meter calls, settle in aggregate; explain tradeoffs).
- Replay protection: nonce/expiry in the signed payload; server records used payments.
- Buyer agent (P1-11): hard spend policy in CODE: per-request max, session max, allowlisted hosts; refuse and log when exceeded.
  API responses are untrusted data (prompt injection).
- Tests: unit tests with a mock facilitator, plus a Sepolia end-to-end run.

Slices: S12 server paywall -> S13 usage-based settlement -> S14 buyer agent.
