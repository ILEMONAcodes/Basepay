import { type DecodedEvent } from './client.js';
import { IndexerDB } from './db.js';
export declare const CONFIRMATIONS = 12n;
export declare const CHUNK_SIZE = 10000n;
export declare const OVERLAP_BLOCKS = 50n;
export interface FetchConfig {
    escrowAddress: `0x${string}`;
    receiptAddress: `0x${string}`;
    confirmations?: bigint;
    chunkSize?: bigint;
}
export declare class LogFetcher {
    private db;
    private config;
    constructor(db: IndexerDB, config: FetchConfig);
    getLatestBlock(): Promise<bigint>;
    getTargetBlock(latestBlock: bigint): bigint;
    fetchAndProcessRange(fromBlock: bigint, toBlock: bigint, processor: (events: DecodedEvent[]) => Promise<void>): Promise<{
        processed: number;
        lastBlock: bigint;
        lastBlockHash: string;
    }>;
    checkReorg(blockNumber: bigint, storedHash: string): Promise<boolean>;
    rollbackCursor(cursorName: string, reorgBlock: bigint): void;
    indexOnce(cursorName: string, processor: (events: DecodedEvent[]) => Promise<void>): Promise<boolean>;
}
//# sourceMappingURL=fetch.d.ts.map