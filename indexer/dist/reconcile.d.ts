import { IndexerDB } from './db.js';
import type { ReconciliationReport } from './types.js';
export interface ReconcileConfig {
    escrowAddress: `0x${string}`;
    outputDir?: string;
    fromTimestamp?: bigint;
    toTimestamp?: bigint;
}
export declare class Reconciler {
    private db;
    private config;
    constructor(db: IndexerDB, config: ReconcileConfig);
    generate(): Promise<ReconciliationReport>;
    private writeReport;
    fetchHeldForMerchant(merchant: string): Promise<bigint>;
}
export declare function formatUSDC(amount: bigint): string;
//# sourceMappingURL=reconcile.d.ts.map