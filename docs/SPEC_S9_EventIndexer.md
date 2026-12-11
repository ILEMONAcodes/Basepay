# SPEC S9: Event Indexer (P1-08, P1-09)

## Overview
Off-chain indexer that watches `PaymentEscrow` events on Base Sepolia, processes them with confirmation safety, handles reorgs, supports historical backfill, and produces reconciliation reports.

**Stack:** TypeScript + viem (`getLogs`, `watchContractEvent`) + SQLite

---

## Architecture

```
┌────────────────────────────────────────────────────────────────────┐
│                      EVENT INDEXER (Node.js)                       │
├────────────────────────────────────────────────────────────────────┤
│                                                                    │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐        │
│  │  FETCH LOGS  │───▶│   PROCESS    │───▶│   STORE      │        │
│  │  (viem)      │    │  (decode,    │    │  (SQLite)    │        │
│  │  getLogs     │    │   validate)  │    │  upsert +    │        │
│  │  watch       │    │              │    │  cursor      │        │
│  └──────────────┘    └──────────────┘    └──────────────┘        │
│        │                   │                   │                   │
│        ▼                   ▼                   ▼                   │
│  ┌──────────────────────────────────────────────────────────┐     │
│  │  CONFIRMATION & REORG HANDLING                            │     │
│  │  • Wait N confirmations (12 for Base Sepolia)            │     │
│  │  • Store block hash per height                            │     │
│  │  • On reorg: detect via hash mismatch, reprocess overlap │     │
│  └──────────────────────────────────────────────────────────┘     │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────┐     │
│  │  BACKFILL                                                 │     │
│  │  • Persist cursor (lastProcessedBlock) in DB              │     │
│  │  • Scan in chunks (e.g., 10k blocks) within RPC limits   │     │
│  │  • Resumable: survives restarts                           │     │
│  └──────────────────────────────────────────────────────────┘     │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────┐     │
│  │  RECONCILIATION REPORT                                    │     │
│  │  • Aggregate: charges, captures, fees, voids, refunds    │     │
│  │  • Verify: authorized = captures + voids + capturable    │     │
│  │  • Output: JSON + CSV for admin review                    │     │
│  └──────────────────────────────────────────────────────────┘     │
│                                                                    │
└────────────────────────────────────────────────────────────────────┘
```

---

## Database Schema (SQLite)

```sql
-- Cursor for resumable indexing
CREATE TABLE cursors (
  name TEXT PRIMARY KEY,           -- 'main' for live, 'backfill' for historical
  last_processed_block INTEGER NOT NULL,
  last_processed_block_hash TEXT,  -- for reorg detection
  updated_at INTEGER NOT NULL
);

-- Raw events (idempotent key = txHash + logIndex)
CREATE TABLE indexed_events (
  tx_hash TEXT NOT NULL,
  log_index INTEGER NOT NULL,
  block_number INTEGER NOT NULL,
  block_hash TEXT NOT NULL,
  event_name TEXT NOT NULL,
  event_args TEXT NOT NULL,        -- JSON string of decoded args
  processed_at INTEGER NOT NULL,
  PRIMARY KEY (tx_hash, log_index)
);

-- Derived payment state (one row per paymentId)
CREATE TABLE payments (
  payment_id TEXT PRIMARY KEY,     -- bytes32 hex
  payer TEXT NOT NULL,
  merchant TEXT NOT NULL,
  amount INTEGER NOT NULL,         -- USDC raw (6 decimals)
  fee_amount INTEGER NOT NULL,
  status TEXT NOT NULL,            -- AUTHORIZED, CAPTURED, VOIDED, EXPIRED, REFUNDED
  authorized_at INTEGER,
  captured_at INTEGER,
  voided_at INTEGER,
  expired_at INTEGER,
  refunded_at INTEGER,
  refunded_amount INTEGER DEFAULT 0,
  split_at INTEGER,
  order_ref TEXT,
  metadata TEXT,
  collector TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

-- Spend permissions
CREATE TABLE spend_permissions (
  permission_id TEXT PRIMARY KEY,  -- bytes32 hex
  account TEXT NOT NULL,
  spender TEXT NOT NULL,
  token TEXT NOT NULL,
  allowance INTEGER NOT NULL,
  period INTEGER NOT NULL,
  start_time INTEGER NOT NULL,
  end_time INTEGER NOT NULL,
  revoked INTEGER DEFAULT 0,
  created_at INTEGER NOT NULL
);

-- Split shares
CREATE TABLE split_shares (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  payment_id TEXT NOT NULL,
  recipient TEXT NOT NULL,
  bps INTEGER NOT NULL,
  amount INTEGER NOT NULL,
  FOREIGN KEY (payment_id) REFERENCES payments(payment_id)
);

-- Receipts
CREATE TABLE receipts (
  token_id INTEGER PRIMARY KEY,
  payment_id TEXT NOT NULL,
  payer TEXT NOT NULL,
  merchant TEXT NOT NULL,
  amount INTEGER NOT NULL,
  timestamp INTEGER NOT NULL,
  order_ref TEXT,
  metadata TEXT,
  FOREIGN KEY (payment_id) REFERENCES payments(payment_id)
);

-- Indexes
CREATE INDEX idx_events_block ON indexed_events(block_number);
CREATE INDEX idx_payments_merchant ON payments(merchant);
CREATE INDEX idx_payments_status ON payments(status);
CREATE INDEX idx_receipts_payer ON receipts(payer);
```

---

## Events to Index (from PaymentEscrow + PurchaseReceipt)

| Event | Key Fields | Processing |
|-------|------------|------------|
| `PaymentCharged` | paymentId, payer, receiver, amount, feeAmount, collector | Create payment row (status=AUTHORIZED/CAPTURED) |
| `PaymentAuthorized` | paymentId, payer, receiver, amount, expiry, collector | Create payment row (status=AUTHORIZED) |
| `PaymentCaptured` | paymentId, receiver, amount, feeAmount | Update status=CAPTURED, set capturedAt |
| `PaymentRefunded` | paymentId, payer, amount | Increment refundedAmount, maybe status=REFUNDED |
| `PaymentVoided` | paymentId | Update status=VOIDED |
| `PaymentExpired` | paymentId | Update status=EXPIRED |
| `PaymentSplit` | paymentId, recipients[], amounts[] | Create split_shares rows |
| `BatchPayout` | admin, recipients[], amounts[], totalAmount | Record payout |
| `SpendPermissionCreated` | permissionId, account, spender, token, allowance, period, start, end, salt | Create spend_permissions row |
| `SpendPermissionCharged` | permissionId, receiver, amount, periodStart | Update chargedThisPeriod (tracking) |
| `SpendPermissionRevoked` | permissionId | Set revoked=1 |
| `ReceiptMinted` | tokenId, payer, merchant, amount, paymentId | Create receipts row |

---

## Confirmation & Reorg Handling

### Constants
```typescript
const CONFIRMATIONS = 12;           // Base Sepolia: ~2 min finality
const CHUNK_SIZE = 10_000;          // Blocks per getLogs call (RPC limit)
const OVERLAP_BLOCKS = 50;          // Re-scan depth on reorg
```

### Flow
```
1. Get current head block (latest)
2. Target block = head - CONFIRMATIONS
3. If target <= cursor.last_processed_block: wait and retry
4. Fetch logs from cursor+1 to target (in CHUNK_SIZE chunks)
5. For each chunk:
   a. Decode logs with viem parseEventLogs
   b. Verify block hash matches stored hash (reorg check)
   c. Upsert to indexed_events (ON CONFLICT DO NOTHING)
   c. Update derived tables (payments, splits, etc.)
   d. Update cursor.last_processed_block = chunk_end
   e. Update cursor.last_processed_block_hash = block_hash(chunk_end)
6. If reorg detected (hash mismatch at height):
   a. Rollback cursor to height - OVERLAP_BLOCKS
   b. Delete indexed_events for blocks > rollback point
   c. Delete derived rows affected
   d. Reprocess from rollback point
```

---

## Idempotency

**Key:** `(tx_hash, log_index)` — unique per event emission

```sql
INSERT INTO indexed_events (...) VALUES (...)
ON CONFLICT (tx_hash, log_index) DO NOTHING;
```

All derived table updates use `INSERT ... ON CONFLICT DO UPDATE` or `REPLACE` with the same deterministic logic so reprocessing produces identical state.

---

## Backfill

- Separate cursor: `cursors.name = 'backfill'`
- Runs from block 0 (or contract deployment block) to `cursor.main.last_processed_block - CONFIRMATIONS`
- Same chunking, same idempotency, same reorg logic
- Can run in parallel with live indexer (different cursor)
- Progress logged every 100k blocks

---

## Reconciliation Report

### Per-Merchant / Per-Period (e.g., daily)

```typescript
interface ReconciliationRow {
  merchant: string;
  periodStart: number;        // Unix timestamp (day boundary)
  periodEnd: number;
  grossCharged: bigint;       // Sum of PaymentCharged.amount
  grossCaptured: bigint;      // Sum of PaymentCaptured.amount
  totalFees: bigint;          // Sum of feeAmount
  grossVoided: bigint;        // Sum of voided amounts
  grossRefunded: bigint;      // Sum of refunded amounts
  grossExpired: bigint;       // Sum of expired amounts
  netPayout: bigint;          // grossCaptured - totalFees - grossRefunded
  onChainBalance: bigint;     // USDC balance of escrow for this merchant (heldForMerchant)
  discrepancy: bigint;        // netPayout - onChainBalance (should be 0)
  paymentCount: number;
}
```

### Formula (from Base docs)
```
authorized = captures + voids + capturable
charged = refunds + refundable
```

### Output
- `reconciliation-<date>.json` — full detail
- `reconciliation-<date>.csv` — summary for spreadsheet
- Flag any `discrepancy != 0` for admin review

---

## File Structure

```
indexer/
├── package.json
├── tsconfig.json
├── schema.sql
├── src/
│   ├── client.ts          # viem public client + contract ABIs
│   ├── db.ts              # SQLite connection + migrations
│   ├── fetch.ts           # getLogs with chunking + confirmations
│   ├── process.ts         # decode + upsert + derived tables
│   ├── reorg.ts           # reorg detection + rollback
│   ├── backfill.ts        # historical scan
│   ├── reconcile.ts       # generate report
│   ├── index.ts           # main loop (live indexing)
│   └── types.ts           # TypeScript interfaces
└── scripts/
    ├── run-index.ts       # npm run index
    ├── run-backfill.ts    # npm run backfill
    └── run-report.ts      # npm run report
```

---

## Acceptance Criteria

- [ ] `indexer/` project compiles (`npm run build`)
- [ ] Live indexer: `npm run index` starts, waits for confirmations, processes new blocks
- [ ] Backfill: `npm run backfill` scans from genesis to current - CONFIRMATIONS
- [ ] Reorg test: simulate reorg (Anvil fork + rewind), indexer detects and corrects
- [ ] Idempotency test: run indexer twice on same blocks → state unchanged
- [ ] Reconciliation: `npm run report` outputs JSON + CSV with zero discrepancies on test data
- [ ] All PaymentEscrow + PurchaseReceipt events handled
- [ ] Cursor persists across restarts