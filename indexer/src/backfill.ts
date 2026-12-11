// Historical backfill for BasePay Indexer

import { publicClient, fetchLogs, type DecodedEvent } from './client.js';
import { IndexerDB } from './db.js';
import { LogFetcher, CHUNK_SIZE, CONFIRMATIONS } from './fetch.js';
import { EventProcessor } from './process.js';
import type { Cursor } from './types.js';

export interface BackfillConfig {
  escrowAddress: `0x${string}`;
  receiptAddress: `0x${string}`;
  startBlock?: bigint;
  endBlock?: bigint; // Exclusive - defaults to current - CONFIRMATIONS
  chunkSize?: bigint;
  batchSize?: number; // Events per processing batch
}

export class Backfiller {
  private db: IndexerDB;
  private fetcher: LogFetcher;
  private processor: EventProcessor;
  private config: Required<BackfillConfig>;

  constructor(db: IndexerDB, config: BackfillConfig) {
    this.db = db;
    this.fetcher = new LogFetcher(db, {
      escrowAddress: config.escrowAddress,
      receiptAddress: config.receiptAddress,
      chunkSize: config.chunkSize,
    });
    this.processor = new EventProcessor(db, publicClient);
    this.config = {
      escrowAddress: config.escrowAddress,
      receiptAddress: config.receiptAddress,
      startBlock: config.startBlock ?? 0n,
      endBlock: config.endBlock ?? 0n, // 0 = will be set dynamically
      chunkSize: config.chunkSize ?? CHUNK_SIZE,
      batchSize: config.batchSize ?? 100,
    };
  }

  async run(): Promise<void> {
    console.log('Starting backfill...');

    // Get or initialize backfill cursor
    let cursor: Cursor;
    try {
      cursor = this.db.getCursor('backfill');
    } catch {
      this.db.initCursor('backfill', this.config.startBlock);
      cursor = this.db.getCursor('backfill');
    }

    // Determine end block (latest - CONFIRMATIONS)
    const latestBlock = await this.fetcher.getLatestBlock();
    const targetEndBlock = this.config.endBlock > 0n
      ? this.config.endBlock
      : latestBlock - CONFIRMATIONS;

    if (this.config.endBlock === 0n) {
      console.log(`Backfill will run to block ${targetEndBlock} (latest: ${latestBlock} - ${CONFIRMATIONS} confirmations)`);
    } else {
      console.log(`Backfill will run to block ${targetEndBlock} (configured)`);
    }

    if (cursor.lastProcessedBlock >= targetEndBlock) {
      console.log(`Backfill already complete (cursor: ${cursor.lastProcessedBlock}, target: ${targetEndBlock})`);
      return;
    }

    let currentFrom = cursor.lastProcessedBlock > this.config.startBlock
      ? cursor.lastProcessedBlock + 1n
      : this.config.startBlock;

    let totalProcessed = 0;
    let batch: DecodedEvent[] = [];

    while (currentFrom <= targetEndBlock) {
      const currentTo = currentFrom + this.config.chunkSize - 1n > targetEndBlock
        ? targetEndBlock
        : currentFrom + this.config.chunkSize - 1n;

      console.log(`Backfilling ${currentFrom} - ${currentTo}...`);

      // Fetch logs from both contracts
      const [escrowLogs, receiptLogs] = await Promise.all([
        fetchLogs(publicClient, currentFrom, currentTo, this.config.escrowAddress, []),
        fetchLogs(publicClient, currentFrom, currentTo, this.config.receiptAddress, []),
      ]);

      const allLogs = [...escrowLogs, ...receiptLogs];

      // Sort by blockNumber then logIndex
      allLogs.sort((a, b) => {
        if (a.blockNumber !== b.blockNumber) {
          return a.blockNumber > b.blockNumber ? 1 : -1;
        }
        return a.logIndex > b.logIndex ? 1 : -1;
      });

      // Process in batches
      for (const log of allLogs) {
        batch.push(log);
        if (batch.length >= this.config.batchSize) {
          await this.processor.processBatch(batch);
          totalProcessed += batch.length;
          batch = [];
        }
      }

      // Process remaining batch
      if (batch.length > 0) {
        await this.processor.processBatch(batch);
        totalProcessed += batch.length;
        batch = [];
      }

      // Update cursor after each chunk
      let lastBlockHash = '';
      try {
        const block = await publicClient.getBlock({ blockNumber: currentTo });
        lastBlockHash = block.hash;
      } catch {
        // Ignore
      }
      this.db.updateCursor('backfill', currentTo, lastBlockHash);

      console.log(`  Chunk done. Total events processed: ${totalProcessed}`);
      currentFrom = currentTo + 1n;
    }

    console.log(`Backfill complete! Total events processed: ${totalProcessed}`);
    console.log(`Final cursor: ${targetEndBlock}`);
  }

  // Reset backfill (for testing)
  reset(): void {
    this.db.updateCursor('backfill', this.config.startBlock, '');
    console.log('Backfill cursor reset to start block');
  }
}