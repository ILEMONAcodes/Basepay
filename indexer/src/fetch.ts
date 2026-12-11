// Log fetching with chunking, confirmations, and reorg handling

import { publicClient, fetchLogs, paymentEscrowAbi, purchaseReceiptAbi, type DecodedEvent } from './client.js';
import { IndexerDB } from './db.js';
import type { Cursor } from './types.js';

// Constants (Base Sepolia: ~2 min finality = ~12 blocks at 10s/block)
export const CONFIRMATIONS = 12n;
export const CHUNK_SIZE = 10_000n;
export const OVERLAP_BLOCKS = 50n;

export interface FetchConfig {
  escrowAddress: `0x${string}`;
  receiptAddress: `0x${string}`;
  confirmations?: bigint;
  chunkSize?: bigint;
}

export class LogFetcher {
  private db: IndexerDB;
  private config: Required<FetchConfig>;

  constructor(db: IndexerDB, config: FetchConfig) {
    this.db = db;
    this.config = {
      confirmations: config.confirmations ?? CONFIRMATIONS,
      chunkSize: config.chunkSize ?? CHUNK_SIZE,
      escrowAddress: config.escrowAddress,
      receiptAddress: config.receiptAddress,
    };
  }

  // Get the latest block number from the chain
  async getLatestBlock(): Promise<bigint> {
    const block = await publicClient.getBlockNumber();
    return block;
  }

  // Get the target block (latest - confirmations)
  getTargetBlock(latestBlock: bigint): bigint {
    if (latestBlock <= this.config.confirmations) {
      return 0n;
    }
    return latestBlock - this.config.confirmations;
  }

  // Fetch and process logs for a block range (with chunking)
  async fetchAndProcessRange(
    fromBlock: bigint,
    toBlock: bigint,
    processor: (events: DecodedEvent[]) => Promise<void>
  ): Promise<{ processed: number; lastBlock: bigint; lastBlockHash: string }> {
    if (fromBlock > toBlock) {
      return { processed: 0, lastBlock: fromBlock - 1n, lastBlockHash: '' };
    }

    let totalProcessed = 0;
    let currentFrom = fromBlock;

    while (currentFrom <= toBlock) {
      const currentTo = currentFrom + this.config.chunkSize - 1n > toBlock
        ? toBlock
        : currentFrom + this.config.chunkSize - 1n;

      console.log(`Fetching logs ${currentFrom} - ${currentTo}...`);

      // Fetch from both contracts in parallel with correct ABIs
      const [escrowLogs, receiptLogs] = await Promise.all([
        fetchLogs(publicClient, currentFrom, currentTo, this.config.escrowAddress, paymentEscrowAbi),
        fetchLogs(publicClient, currentFrom, currentTo, this.config.receiptAddress, purchaseReceiptAbi),
      ]);

      const allLogs = [...escrowLogs, ...receiptLogs];

      // Sort by blockNumber then logIndex
      allLogs.sort((a, b) => {
        if (a.blockNumber !== b.blockNumber) {
          return a.blockNumber > b.blockNumber ? 1 : -1;
        }
        return a.logIndex > b.logIndex ? 1 : -1;
      });

      if (allLogs.length > 0) {
        await processor(allLogs);
        totalProcessed += allLogs.length;
      }

      currentFrom = currentTo + 1n;
    }

    // Get block hash for the last processed block (for reorg detection)
    const lastBlock = toBlock;
    let lastBlockHash = '';
    try {
      const block = await publicClient.getBlock({ blockNumber: lastBlock });
      lastBlockHash = block.hash;
    } catch {
      // Block might not be available yet
    }

    return { processed: totalProcessed, lastBlock, lastBlockHash };
  }

  // Check for reorg at a specific block height
  async checkReorg(blockNumber: bigint, storedHash: string): Promise<boolean> {
    try {
      const block = await publicClient.getBlock({ blockNumber });
      return block.hash !== storedHash;
    } catch {
      // If we can't fetch, assume no reorg
      return false;
    }
  }

  // Rollback cursor to before reorg point
  rollbackCursor(cursorName: string, reorgBlock: bigint): void {
    const rollbackTo = reorgBlock > OVERLAP_BLOCKS
      ? reorgBlock - OVERLAP_BLOCKS
      : 0n;

    console.log(`Reorg detected at block ${reorgBlock}, rolling back ${cursorName} to ${rollbackTo}`);

    // Delete events after rollback point
    const deletedEvents = this.db.deleteEventsAfterBlock(rollbackTo);
    console.log(`Deleted ${deletedEvents} events after rollback point`);

    // Update cursor
    const cursor = this.db.getCursor(cursorName);
    this.db.updateCursor(cursorName, rollbackTo, '');
  }

  // Main indexing loop iteration
  async indexOnce(cursorName: string, processor: (events: DecodedEvent[]) => Promise<void>): Promise<boolean> {
    const cursor = this.db.getCursor(cursorName);
    const latestBlock = await this.getLatestBlock();
    const targetBlock = this.getTargetBlock(latestBlock);

    if (targetBlock <= cursor.lastProcessedBlock) {
      // Nothing new to process
      return false;
    }

    // Check for reorg at cursor position (if we have a hash)
    if (cursor.lastProcessedBlockHash && cursor.lastProcessedBlock > 0n) {
      const reorged = await this.checkReorg(cursor.lastProcessedBlock, cursor.lastProcessedBlockHash);
      if (reorged) {
        this.rollbackCursor(cursorName, cursor.lastProcessedBlock);
        return true; // Retry after rollback
      }
    }

    const fromBlock = cursor.lastProcessedBlock + 1n;
    console.log(`Indexing ${fromBlock} to ${targetBlock} (latest: ${latestBlock}, confirmations: ${this.config.confirmations})`);

    const result = await this.fetchAndProcessRange(fromBlock, targetBlock, processor);

    if (result.lastBlockHash) {
      this.db.updateCursor(cursorName, result.lastBlock, result.lastBlockHash);
    } else {
      this.db.updateCursor(cursorName, result.lastBlock, '');
    }

    console.log(`Processed ${result.processed} events, cursor now at ${result.lastBlock}`);
    return true; // More work might be available
  }
}