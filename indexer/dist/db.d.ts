import type { Cursor, IndexedEvent, Payment, SpendPermission, SplitShare, Receipt, ReconciliationRow } from './types.js';
export declare class IndexerDB {
    private db;
    constructor(dbPath?: string);
    private initSchema;
    initCursor(name: string, startBlock: bigint): void;
    getCursor(name: string): Cursor;
    updateCursor(name: string, block: bigint, blockHash: string): void;
    upsertEvent(event: IndexedEvent): boolean;
    getEventsByBlockRange(fromBlock: bigint, toBlock: bigint): IndexedEvent[];
    deleteEventsAfterBlock(block: bigint): number;
    upsertPayment(payment: Payment): void;
    getPayment(paymentId: string): Payment | null;
    getPaymentsByMerchant(merchant: string): Payment[];
    getPaymentsInBlockRange(fromBlock: bigint, toBlock: bigint): Payment[];
    deletePaymentsAfterBlock(block: bigint): number;
    upsertSpendPermission(perm: SpendPermission): void;
    getSpendPermission(permissionId: string): SpendPermission | null;
    upsertSplitShare(share: Omit<SplitShare, 'id'>): void;
    getSplitShares(paymentId: string): SplitShare[];
    deleteSplitShares(paymentId: string): number;
    upsertReceipt(receipt: Receipt): void;
    getReceiptsByPayer(payer: string): Receipt[];
    getReconciliationData(fromTimestamp: bigint, toTimestamp: bigint): ReconciliationRow[];
    close(): void;
    transaction<T>(fn: () => T): T;
}
//# sourceMappingURL=db.d.ts.map