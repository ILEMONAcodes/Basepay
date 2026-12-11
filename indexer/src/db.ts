// Database layer for BasePay Indexer
// Uses better-sqlite3 for synchronous, fast SQLite operations

import Database from 'better-sqlite3';
import { readFileSync } from 'fs';
import { join } from 'path';
import { fileURLToPath } from 'url';
import { dirname } from 'path';
import type {
  Cursor,
  IndexedEvent,
  Payment,
  SpendPermission,
  SplitShare,
  Receipt,
  ReconciliationRow
} from './types.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

export class IndexerDB {
  private db: Database.Database;

  constructor(dbPath: string = 'indexer.db') {
    this.db = new Database(dbPath);
    this.db.pragma('journal_mode = WAL');
    this.db.pragma('foreign_keys = ON');
    this.initSchema();
  }

  private initSchema(): void {
    const schemaPath = join(__dirname, '..', 'schema.sql');
    const schema = readFileSync(schemaPath, 'utf-8');
    this.db.exec(schema);

    // Initialize cursors if not exist
    this.initCursor('main', 0n);
    this.initCursor('backfill', 0n);
  }

  public initCursor(name: string, startBlock: bigint): void {
    const stmt = this.db.prepare(`
      INSERT OR IGNORE INTO cursors (name, last_processed_block, updated_at)
      VALUES (?, ?, ?)
    `);
    stmt.run(name, startBlock, Date.now());
  }

  // ============ Cursor Operations ============

  getCursor(name: string): Cursor {
    const row = this.db.prepare('SELECT * FROM cursors WHERE name = ?').get(name) as
      { name: string; last_processed_block: bigint; last_processed_block_hash: string | null; updated_at: bigint } | undefined;

    if (!row) {
      throw new Error(`Cursor ${name} not found`);
    }
    return {
      name: row.name,
      lastProcessedBlock: row.last_processed_block,
      lastProcessedBlockHash: row.last_processed_block_hash || undefined,
      updatedAt: row.updated_at,
    };
  }

  updateCursor(name: string, block: bigint, blockHash: string): void {
    const stmt = this.db.prepare(`
      UPDATE cursors
      SET last_processed_block = ?, last_processed_block_hash = ?, updated_at = ?
      WHERE name = ?
    `);
    stmt.run(block, blockHash, Date.now(), name);
  }

  // ============ Raw Events (Idempotent) ============

  upsertEvent(event: IndexedEvent): boolean {
    // Returns true if inserted, false if already existed (ON CONFLICT DO NOTHING)
    const stmt = this.db.prepare(`
      INSERT INTO indexed_events (tx_hash, log_index, block_number, block_hash, event_name, event_args, processed_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (tx_hash, log_index) DO NOTHING
    `);
    const result = stmt.run(
      event.txHash,
      event.logIndex,
      event.blockNumber,
      event.blockHash,
      event.eventName,
      JSON.stringify(event.eventArgs),
      event.processedAt
    );
    return result.changes > 0;
  }

  getEventsByBlockRange(fromBlock: bigint, toBlock: bigint): IndexedEvent[] {
    const rows = this.db.prepare(`
      SELECT * FROM indexed_events
      WHERE block_number >= ? AND block_number <= ?
      ORDER BY block_number, log_index
    `).all(fromBlock, toBlock) as Array<{
      tx_hash: string;
      log_index: number;
      block_number: bigint;
      block_hash: string;
      event_name: string;
      event_args: string;
      processed_at: bigint;
    }>;

    return rows.map(row => ({
      txHash: row.tx_hash,
      logIndex: row.log_index,
      blockNumber: row.block_number,
      blockHash: row.block_hash,
      eventName: row.event_name,
      eventArgs: JSON.parse(row.event_args),
      processedAt: row.processed_at,
    }));
  }

  deleteEventsAfterBlock(block: bigint): number {
    const stmt = this.db.prepare('DELETE FROM indexed_events WHERE block_number > ?');
    const result = stmt.run(block);
    return result.changes;
  }

  // ============ Payments ============

  upsertPayment(payment: Payment): void {
    const stmt = this.db.prepare(`
      INSERT INTO payments (
        payment_id, payer, merchant, amount, fee_amount, status,
        authorized_at, captured_at, voided_at, expired_at, refunded_at,
        refunded_amount, split_at, order_ref, metadata, collector,
        created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (payment_id) DO UPDATE SET
        payer = excluded.payer,
        merchant = excluded.merchant,
        amount = excluded.amount,
        fee_amount = excluded.fee_amount,
        status = excluded.status,
        authorized_at = COALESCE(excluded.authorized_at, authorized_at),
        captured_at = COALESCE(excluded.captured_at, captured_at),
        voided_at = COALESCE(excluded.voided_at, voided_at),
        expired_at = COALESCE(excluded.expired_at, expired_at),
        refunded_at = COALESCE(excluded.refunded_at, refunded_at),
        refunded_amount = excluded.refunded_amount,
        split_at = COALESCE(excluded.split_at, split_at),
        order_ref = COALESCE(excluded.order_ref, order_ref),
        metadata = COALESCE(excluded.metadata, metadata),
        collector = COALESCE(excluded.collector, collector),
        updated_at = excluded.updated_at
    `);
    stmt.run(
      payment.paymentId,
      payment.payer,
      payment.merchant,
      payment.amount,
      payment.feeAmount,
      payment.status,
      payment.authorizedAt ?? null,
      payment.capturedAt ?? null,
      payment.voidedAt ?? null,
      payment.expiredAt ?? null,
      payment.refundedAt ?? null,
      payment.refundedAmount,
      payment.splitAt ?? null,
      payment.orderRef ?? null,
      payment.metadata ?? null,
      payment.collector,
      payment.createdAt,
      payment.updatedAt
    );
  }

  getPayment(paymentId: string): Payment | null {
    const row = this.db.prepare('SELECT * FROM payments WHERE payment_id = ?').get(paymentId) as
      | {
          payment_id: string;
          payer: string;
          merchant: string;
          amount: bigint;
          fee_amount: bigint;
          status: string;
          authorized_at: bigint | null;
          captured_at: bigint | null;
          voided_at: bigint | null;
          expired_at: bigint | null;
          refunded_at: bigint | null;
          refunded_amount: bigint;
          split_at: bigint | null;
          order_ref: string | null;
          metadata: string | null;
          collector: string;
          created_at: bigint;
          updated_at: bigint;
        }
      | undefined;

    if (!row) return null;

    return {
      paymentId: row.payment_id,
      payer: row.payer,
      merchant: row.merchant,
      amount: row.amount,
      feeAmount: row.fee_amount,
      status: row.status as Payment['status'],
      authorizedAt: row.authorized_at ?? undefined,
      capturedAt: row.captured_at ?? undefined,
      voidedAt: row.voided_at ?? undefined,
      expiredAt: row.expired_at ?? undefined,
      refundedAt: row.refunded_at ?? undefined,
      refundedAmount: row.refunded_amount,
      splitAt: row.split_at ?? undefined,
      orderRef: row.order_ref ?? undefined,
      metadata: row.metadata ?? undefined,
      collector: row.collector,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    };
  }

  getPaymentsByMerchant(merchant: string): Payment[] {
    const rows = this.db.prepare('SELECT * FROM payments WHERE merchant = ? ORDER BY authorized_at DESC').all(merchant) as Array<{
      payment_id: string;
      payer: string;
      merchant: string;
      amount: bigint;
      fee_amount: bigint;
      status: string;
      authorized_at: bigint | null;
      captured_at: bigint | null;
      voided_at: bigint | null;
      expired_at: bigint | null;
      refunded_at: bigint | null;
      refunded_amount: bigint;
      split_at: bigint | null;
      order_ref: string | null;
      metadata: string | null;
      collector: string;
      created_at: bigint;
      updated_at: bigint;
    }>;

    return rows.map(row => ({
      paymentId: row.payment_id,
      payer: row.payer,
      merchant: row.merchant,
      amount: row.amount,
      feeAmount: row.fee_amount,
      status: row.status as Payment['status'],
      authorizedAt: row.authorized_at ?? undefined,
      capturedAt: row.captured_at ?? undefined,
      voidedAt: row.voided_at ?? undefined,
      expiredAt: row.expired_at ?? undefined,
      refundedAt: row.refunded_at ?? undefined,
      refundedAmount: row.refunded_amount,
      splitAt: row.split_at ?? undefined,
      orderRef: row.order_ref ?? undefined,
      metadata: row.metadata ?? undefined,
      collector: row.collector,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    }));
  }

  getPaymentsInBlockRange(fromBlock: bigint, toBlock: bigint): Payment[] {
    // Note: payments table doesn't have block_number, so we join via events
    // For reconciliation we use authorized_at timestamp range instead
    const rows = this.db.prepare(`
      SELECT * FROM payments
      WHERE authorized_at >= ? AND authorized_at <= ?
      ORDER BY authorized_at
    `).all(fromBlock, toBlock) as Array<{
      payment_id: string;
      payer: string;
      merchant: string;
      amount: bigint;
      fee_amount: bigint;
      status: string;
      authorized_at: bigint | null;
      captured_at: bigint | null;
      voided_at: bigint | null;
      expired_at: bigint | null;
      refunded_at: bigint | null;
      refunded_amount: bigint;
      split_at: bigint | null;
      order_ref: string | null;
      metadata: string | null;
      collector: string;
      created_at: bigint;
      updated_at: bigint;
    }>;

    return rows.map(row => ({
      paymentId: row.payment_id,
      payer: row.payer,
      merchant: row.merchant,
      amount: row.amount,
      feeAmount: row.fee_amount,
      status: row.status as Payment['status'],
      authorizedAt: row.authorized_at ?? undefined,
      capturedAt: row.captured_at ?? undefined,
      voidedAt: row.voided_at ?? undefined,
      expiredAt: row.expired_at ?? undefined,
      refundedAt: row.refunded_at ?? undefined,
      refundedAmount: row.refunded_amount,
      splitAt: row.split_at ?? undefined,
      orderRef: row.order_ref ?? undefined,
      metadata: row.metadata ?? undefined,
      collector: row.collector,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    }));
  }

  deletePaymentsAfterBlock(block: bigint): number {
    // We don't have block_number in payments, so this is a no-op
    // Actual rollback is done via events + full reprocess
    return 0;
  }

  // ============ Spend Permissions ============

  upsertSpendPermission(perm: SpendPermission): void {
    const stmt = this.db.prepare(`
      INSERT INTO spend_permissions (
        permission_id, account, spender, token, allowance, period,
        start_time, end_time, revoked, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (permission_id) DO UPDATE SET
        account = excluded.account,
        spender = excluded.spender,
        token = excluded.token,
        allowance = excluded.allowance,
        period = excluded.period,
        start_time = excluded.start_time,
        end_time = excluded.end_time,
        revoked = excluded.revoked
    `);
    stmt.run(
      perm.permissionId,
      perm.account,
      perm.spender,
      perm.token,
      perm.allowance,
      perm.period,
      perm.startTime,
      perm.endTime,
      perm.revoked ? 1 : 0,
      perm.createdAt
    );
  }

  getSpendPermission(permissionId: string): SpendPermission | null {
    const row = this.db.prepare('SELECT * FROM spend_permissions WHERE permission_id = ?').get(permissionId) as
      | {
          permission_id: string;
          account: string;
          spender: string;
          token: string;
          allowance: bigint;
          period: bigint;
          start_time: bigint;
          end_time: bigint;
          revoked: number;
          created_at: bigint;
        }
      | undefined;

    if (!row) return null;

    return {
      permissionId: row.permission_id,
      account: row.account,
      spender: row.spender,
      token: row.token,
      allowance: row.allowance,
      period: row.period,
      startTime: row.start_time,
      endTime: row.end_time,
      revoked: row.revoked === 1,
      createdAt: row.created_at,
    };
  }

  // ============ Split Shares ============

  upsertSplitShare(share: Omit<SplitShare, 'id'>): void {
    const stmt = this.db.prepare(`
      INSERT INTO split_shares (payment_id, recipient, bps, amount)
      VALUES (?, ?, ?, ?)
      ON CONFLICT (payment_id, recipient) DO UPDATE SET
        bps = excluded.bps,
        amount = excluded.amount
    `);
    stmt.run(share.paymentId, share.recipient, share.bps, share.amount);
  }

  getSplitShares(paymentId: string): SplitShare[] {
    const rows = this.db.prepare('SELECT * FROM split_shares WHERE payment_id = ?').all(paymentId) as Array<{
      id: number;
      payment_id: string;
      recipient: string;
      bps: number;
      amount: bigint;
    }>;
    return rows.map(row => ({
      id: row.id,
      paymentId: row.payment_id,
      recipient: row.recipient,
      bps: row.bps,
      amount: row.amount,
    }));
  }

  deleteSplitShares(paymentId: string): number {
    const stmt = this.db.prepare('DELETE FROM split_shares WHERE payment_id = ?');
    return stmt.run(paymentId).changes;
  }

  // ============ Receipts ============

  upsertReceipt(receipt: Receipt): void {
    const stmt = this.db.prepare(`
      INSERT INTO receipts (token_id, payment_id, payer, merchant, amount, timestamp, order_ref, metadata)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (token_id) DO UPDATE SET
        payment_id = excluded.payment_id,
        payer = excluded.payer,
        merchant = excluded.merchant,
        amount = excluded.amount,
        timestamp = excluded.timestamp,
        order_ref = excluded.order_ref,
        metadata = excluded.metadata
    `);
    stmt.run(
      receipt.tokenId,
      receipt.paymentId,
      receipt.payer,
      receipt.merchant,
      receipt.amount,
      receipt.timestamp,
      receipt.orderRef ?? null,
      receipt.metadata ?? null
    );
  }

  getReceiptsByPayer(payer: string): Receipt[] {
    const rows = this.db.prepare('SELECT * FROM receipts WHERE payer = ? ORDER BY timestamp DESC').all(payer) as Array<{
      token_id: bigint;
      payment_id: string;
      payer: string;
      merchant: string;
      amount: bigint;
      timestamp: bigint;
      order_ref: string | null;
      metadata: string | null;
    }>;
    return rows.map(row => ({
      tokenId: row.token_id,
      paymentId: row.payment_id,
      payer: row.payer,
      merchant: row.merchant,
      amount: row.amount,
      timestamp: row.timestamp,
      orderRef: row.order_ref ?? undefined,
      metadata: row.metadata ?? undefined,
    }));
  }

  // ============ Reconciliation ============

  getReconciliationData(fromTimestamp: bigint, toTimestamp: bigint): ReconciliationRow[] {
    // Aggregate by merchant and day
    const rows = this.db.prepare(`
      SELECT
        merchant,
        SUM(CASE WHEN status IN ('AUTHORIZED', 'CAPTURED') THEN amount ELSE 0 END) as gross_charged,
        SUM(CASE WHEN status = 'CAPTURED' THEN amount ELSE 0 END) as gross_captured,
        SUM(CASE WHEN status = 'CAPTURED' THEN fee_amount ELSE 0 END) as total_fees,
        SUM(CASE WHEN status = 'VOIDED' THEN amount ELSE 0 END) as gross_voided,
        SUM(refunded_amount) as gross_refunded,
        SUM(CASE WHEN status = 'EXPIRED' THEN amount ELSE 0 END) as gross_expired,
        COUNT(*) as payment_count
      FROM payments
      WHERE authorized_at >= ? AND authorized_at <= ?
      GROUP BY merchant
    `).all(fromTimestamp, toTimestamp) as Array<{
      merchant: string;
      gross_charged: bigint;
      gross_captured: bigint;
      total_fees: bigint;
      gross_voided: bigint;
      gross_refunded: bigint;
      gross_expired: bigint;
      payment_count: number;
    }>;

    return rows.map(row => {
      const netPayout = row.gross_captured - row.total_fees - row.gross_refunded;
      // Note: onChainBalance would require querying the contract, not in DB
      return {
        merchant: row.merchant,
        periodStart: fromTimestamp,
        periodEnd: toTimestamp,
        grossCharged: row.gross_charged,
        grossCaptured: row.gross_captured,
        totalFees: row.total_fees,
        grossVoided: row.gross_voided,
        grossRefunded: row.gross_refunded,
        grossExpired: row.gross_expired,
        netPayout,
        onChainBalance: 0n, // Filled by reconcile.ts with contract call
        discrepancy: 0n,    // Filled after onChainBalance
        paymentCount: row.payment_count,
      };
    });
  }

  // ============ Utilities ============

  close(): void {
    this.db.close();
  }

  // Transaction wrapper for atomic operations
  transaction<T>(fn: () => T): T {
    return this.db.transaction(fn)();
  }
}