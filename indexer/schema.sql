-- BasePay Event Indexer Database Schema
-- Run with: sqlite3 indexer.db < schema.sql

-- Cursor for resumable indexing
CREATE TABLE IF NOT EXISTS cursors (
  name TEXT PRIMARY KEY,           -- 'main' for live, 'backfill' for historical
  last_processed_block INTEGER NOT NULL,
  last_processed_block_hash TEXT,  -- for reorg detection
  updated_at INTEGER NOT NULL
);

-- Raw events (idempotent key = txHash + logIndex)
CREATE TABLE IF NOT EXISTS indexed_events (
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
CREATE TABLE IF NOT EXISTS payments (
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
CREATE TABLE IF NOT EXISTS spend_permissions (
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
CREATE TABLE IF NOT EXISTS split_shares (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  payment_id TEXT NOT NULL,
  recipient TEXT NOT NULL,
  bps INTEGER NOT NULL,
  amount INTEGER NOT NULL,
  FOREIGN KEY (payment_id) REFERENCES payments(payment_id)
);

-- Receipts
CREATE TABLE IF NOT EXISTS receipts (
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

-- Indexes for common queries
CREATE INDEX IF NOT EXISTS idx_events_block ON indexed_events(block_number);
CREATE INDEX IF NOT EXISTS idx_payments_merchant ON payments(merchant);
CREATE INDEX IF NOT EXISTS idx_payments_status ON payments(status);
CREATE INDEX IF NOT EXISTS idx_payments_authorized_at ON payments(authorized_at);
CREATE INDEX IF NOT EXISTS idx_receipts_payer ON receipts(payer);
CREATE INDEX IF NOT EXISTS idx_split_shares_payment ON split_shares(payment_id);
CREATE INDEX IF NOT EXISTS idx_spend_permissions_account ON spend_permissions(account);