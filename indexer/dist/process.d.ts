import type { PublicClient } from 'viem';
import type { DecodedEvent } from './client.js';
import { IndexerDB } from './db.js';
export declare class EventProcessor {
    private db;
    private client;
    constructor(db: IndexerDB, client: PublicClient);
    processEvent(event: DecodedEvent): Promise<void>;
    private updateDerivedTables;
    private handlePaymentCharged;
    private handlePaymentAuthorized;
    private handlePaymentCaptured;
    private handlePaymentRefunded;
    private handlePaymentVoided;
    private handlePaymentExpired;
    private handlePaymentSplit;
    private handleSpendPermissionCreated;
    private handleSpendPermissionRevoked;
    private handleReceiptMinted;
    processBatch(events: DecodedEvent[]): Promise<void>;
}
//# sourceMappingURL=process.d.ts.map