import { IndexerDB } from './db.js';
export interface BackfillConfig {
    escrowAddress: `0x${string}`;
    receiptAddress: `0x${string}`;
    startBlock?: bigint;
    endBlock?: bigint;
    chunkSize?: bigint;
    batchSize?: number;
}
export declare class Backfiller {
    private db;
    private fetcher;
    private processor;
    private config;
    constructor(db: IndexerDB, config: BackfillConfig);
    run(): Promise<void>;
    reset(): void;
}
//# sourceMappingURL=backfill.d.ts.map