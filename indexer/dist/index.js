// Main indexer loop - runs continuously to process new blocks
import { config } from 'dotenv';
import { publicClient } from './client.js';
import { IndexerDB } from './db.js';
import { LogFetcher } from './fetch.js';
import { EventProcessor } from './process.js';
import { Backfiller } from './backfill.js';
import { Reconciler } from './reconcile.js';
// Load environment
config();
// Configuration from environment
const PAYMENT_ESCROW_ADDRESS = process.env.PAYMENT_ESCROW_ADDRESS;
const PURCHASE_RECEIPT_ADDRESS = process.env.PURCHASE_RECEIPT_ADDRESS;
const POLL_INTERVAL_MS = parseInt(process.env.POLL_INTERVAL_MS || '10000', 10); // 10 seconds default
const RUN_BACKFILL = process.env.RUN_BACKFILL === 'true';
const RUN_RECONCILE = process.env.RUN_RECONCILE === 'true';
if (!PAYMENT_ESCROW_ADDRESS || !PURCHASE_RECEIPT_ADDRESS) {
    console.error('Missing required env vars: PAYMENT_ESCROW_ADDRESS, PURCHASE_RECEIPT_ADDRESS');
    process.exit(1);
}
async function main() {
    console.log('╔══════════════════════════════════════════════════════════════╗');
    console.log('║                    BasePay Event Indexer                       ║');
    console.log('╚══════════════════════════════════════════════════════════════╝');
    console.log(`Escrow: ${PAYMENT_ESCROW_ADDRESS}`);
    console.log(`Receipt: ${PURCHASE_RECEIPT_ADDRESS}`);
    console.log(`Poll interval: ${POLL_INTERVAL_MS}ms`);
    console.log(`Backfill: ${RUN_BACKFILL}`);
    console.log(`Reconcile: ${RUN_RECONCILE}`);
    console.log('');
    // Initialize database
    const db = new IndexerDB('indexer.db');
    // Initialize components
    const fetcher = new LogFetcher(db, {
        escrowAddress: PAYMENT_ESCROW_ADDRESS,
        receiptAddress: PURCHASE_RECEIPT_ADDRESS,
    });
    const processor = new EventProcessor(db, publicClient);
    // Run backfill if requested
    if (RUN_BACKFILL) {
        console.log('\n--- Running Backfill ---');
        const backfiller = new Backfiller(db, {
            escrowAddress: PAYMENT_ESCROW_ADDRESS,
            receiptAddress: PURCHASE_RECEIPT_ADDRESS,
        });
        await backfiller.run();
        console.log('--- Backfill Complete ---\n');
    }
    // Run reconciliation if requested
    if (RUN_RECONCILE) {
        console.log('\n--- Running Reconciliation ---');
        const reconciler = new Reconciler(db, {
            escrowAddress: PAYMENT_ESCROW_ADDRESS,
        });
        await reconciler.generate();
        console.log('--- Reconciliation Complete ---\n');
    }
    // If neither backfill nor reconcile, run live indexer
    if (!RUN_BACKFILL && !RUN_RECONCILE) {
        console.log('\n--- Starting Live Indexer ---');
        console.log('Press Ctrl+C to stop\n');
        let consecutiveEmpty = 0;
        const MAX_EMPTY_BEFORE_BACKOFF = 6; // 6 * 10s = 1 minute
        while (true) {
            try {
                const hadWork = await fetcher.indexOnce('main', async (events) => {
                    await processor.processBatch(events);
                });
                if (!hadWork) {
                    consecutiveEmpty++;
                    if (consecutiveEmpty > MAX_EMPTY_BEFORE_BACKOFF) {
                        // Exponential backoff: 10s, 20s, 40s, 80s, 160s, max 320s
                        const backoff = Math.min(POLL_INTERVAL_MS * Math.pow(2, consecutiveEmpty - MAX_EMPTY_BEFORE_BACKOFF), 320_000);
                        console.log(`No new blocks for ${consecutiveEmpty} polls, backing off to ${backoff}ms`);
                        await new Promise(resolve => setTimeout(resolve, backoff));
                    }
                    else {
                        await new Promise(resolve => setTimeout(resolve, POLL_INTERVAL_MS));
                    }
                }
                else {
                    consecutiveEmpty = 0;
                    await new Promise(resolve => setTimeout(resolve, POLL_INTERVAL_MS));
                }
            }
            catch (error) {
                console.error('Indexer error:', error);
                // Wait before retrying
                await new Promise(resolve => setTimeout(resolve, 5000));
            }
        }
    }
    db.close();
}
// Handle graceful shutdown
process.on('SIGINT', () => {
    console.log('\nShutting down...');
    process.exit(0);
});
process.on('SIGTERM', () => {
    console.log('\nShutting down...');
    process.exit(0);
});
main().catch(console.error);
//# sourceMappingURL=index.js.map