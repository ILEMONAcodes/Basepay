# Skill 07: Frontend (Next.js + wagmi + viem) (P1-14)

- Next.js App Router, TypeScript strict, wagmi + viem (verify current versions; ask before installing).
- Base Sepolia chain config from docs. ABIs generated from Foundry `out/` by a script, never hand-copied.
- Screens: Merchant (onboard, payment requests, captures, refunds, payouts, reconciliation),
  Buyer (checkout, pay, my receipts), Admin (merchants, fees, all payments, watcher status).
- Always `simulateContract` before write; show tx status; handle rejection/failure; format USDC with `formatUnits(x, 6)`.
- No secrets in client code; NEXT_PUBLIC_ only for public values; never touch private keys.
- Teach: wallet -> RPC -> chain flow; signature vs transaction; what `useWriteContract` does.
- Each screen fills the "UI path" column of the ledger.
