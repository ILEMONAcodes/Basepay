# Skill 05: Event Watcher & Reconciliation (P1-08, P1-09)

Stack: TypeScript + viem (`getLogs`, `watchContractEvent`) + SQLite (ask before adding deps).

## Teach
- Logs, topics, ABI decoding; why events are the off-chain source of truth.
- Confirmations and reorgs: finalize after N confirmations (check docs for Base finality); store block hash to detect reorgs.
- Backfill: persist `lastProcessedBlock`; on start scan forward in chunks within RPC limits.
- Idempotency: unique key (txHash, logIndex); `INSERT ... ON CONFLICT DO NOTHING`; process inside a DB transaction.
- Replay test: feed identical logs twice; state must be unchanged.
- Reconciliation: per merchant/period: charges, captures, fees, voids, refunds, net payout; totals must match on-chain balances. Output CSV + JSON; test with fixtures.

Slices: S9 watcher core -> S10 backfill + reorgs -> S11 reconciliation report.
