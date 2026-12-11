// Reconciliation report generation for BasePay Indexer

import { publicClient } from './client.js';
import { IndexerDB } from './db.js';
import type { ReconciliationRow, ReconciliationReport } from './types.js';
import { writeFileSync } from 'fs';
import { join } from 'path';

export interface ReconcileConfig {
  escrowAddress: `0x${string}`;
  outputDir?: string;
  fromTimestamp?: bigint;
  toTimestamp?: bigint;
}

export class Reconciler {
  private db: IndexerDB;
  private config: Required<ReconcileConfig>;

  constructor(db: IndexerDB, config: ReconcileConfig) {
    this.db = db;
    this.config = {
      escrowAddress: config.escrowAddress,
      outputDir: config.outputDir ?? './reports',
      fromTimestamp: config.fromTimestamp ?? 0n,
      toTimestamp: config.toTimestamp ?? BigInt(Math.floor(Date.now() / 1000)),
    };
  }

  // Generate reconciliation report
  async generate(): Promise<ReconciliationReport> {
    console.log('Generating reconciliation report...');
    console.log(`Period: ${new Date(Number(this.config.fromTimestamp) * 1000).toISOString()} to ${new Date(Number(this.config.toTimestamp) * 1000).toISOString()}`);

    // Get aggregated data from DB
    const rows = this.db.getReconciliationData(
      this.config.fromTimestamp,
      this.config.toTimestamp
    );

    // Fetch on-chain balances for each merchant (heldForMerchant)
    // Note: This requires calling the PaymentEscrow contract
    // For now, we'll mark as TODO and fill with 0
    // In production, you'd call escrow.heldForMerchant(merchant) for each

    let totalGrossCharged = 0n;
    let totalGrossCaptured = 0n;
    let totalFees = 0n;
    let totalGrossVoided = 0n;
    let totalGrossRefunded = 0n;
    let totalGrossExpired = 0n;
    let totalNetPayout = 0n;
    let totalDiscrepancy = 0n;

    for (const row of rows) {
      // TODO: Fetch on-chain balance
      // row.onChainBalance = await this.fetchHeldForMerchant(row.merchant);
      row.onChainBalance = 0n; // Placeholder

      row.discrepancy = row.netPayout - row.onChainBalance;

      totalGrossCharged += row.grossCharged;
      totalGrossCaptured += row.grossCaptured;
      totalFees += row.totalFees;
      totalGrossVoided += row.grossVoided;
      totalGrossRefunded += row.grossRefunded;
      totalGrossExpired += row.grossExpired;
      totalNetPayout += row.netPayout;
      totalDiscrepancy += row.discrepancy;
    }

    const report: ReconciliationReport = {
      generatedAt: BigInt(Date.now()),
      fromBlock: 0n, // Would need to track
      toBlock: 0n,
      rows,
      summary: {
        totalGrossCharged,
        totalGrossCaptured,
        totalFees,
        totalGrossVoided,
        totalGrossRefunded,
        totalGrossExpired,
        totalNetPayout,
        totalDiscrepancy,
        merchantCount: rows.length,
      },
    };

    // Write outputs
    this.writeReport(report);

    // Log summary
    console.log('\n=== RECONCILIATION SUMMARY ===');
    console.log(`Merchants: ${report.summary.merchantCount}`);
    console.log(`Gross Charged: ${formatUSDC(report.summary.totalGrossCharged)}`);
    console.log(`Gross Captured: ${formatUSDC(report.summary.totalGrossCaptured)}`);
    console.log(`Total Fees: ${formatUSDC(report.summary.totalFees)}`);
    console.log(`Gross Voided: ${formatUSDC(report.summary.totalGrossVoided)}`);
    console.log(`Gross Refunded: ${formatUSDC(report.summary.totalGrossRefunded)}`);
    console.log(`Gross Expired: ${formatUSDC(report.summary.totalGrossExpired)}`);
    console.log(`Net Payout: ${formatUSDC(report.summary.totalNetPayout)}`);
    console.log(`Total Discrepancy: ${formatUSDC(report.summary.totalDiscrepancy)}`);

    if (report.summary.totalDiscrepancy !== 0n) {
      console.warn('\n⚠️  DISCREPANCY DETECTED - Review required!');
    } else {
      console.log('\n✅ All balanced');
    }

    return report;
  }

  private writeReport(report: ReconciliationReport): void {
    const timestamp = new Date().toISOString().replace(/[:.]/g, '-');

    // JSON output
    const jsonPath = join(this.config.outputDir, `reconciliation-${timestamp}.json`);
    writeFileSync(jsonPath, JSON.stringify(report, (_, v) =>
      typeof v === 'bigint' ? v.toString() : v
    , 2));
    console.log(`JSON report: ${jsonPath}`);

    // CSV output (summary)
    const csvPath = join(this.config.outputDir, `reconciliation-${timestamp}.csv`);
    const csvLines = [
      'merchant,gross_charged,gross_captured,total_fees,gross_voided,gross_refunded,gross_expired,net_payout,on_chain_balance,discrepancy,payment_count',
      ...report.rows.map(r =>
        `${r.merchant},${r.grossCharged},${r.grossCaptured},${r.totalFees},${r.grossVoided},${r.grossRefunded},${r.grossExpired},${r.netPayout},${r.onChainBalance},${r.discrepancy},${r.paymentCount}`
      ),
    ];
    writeFileSync(csvPath, csvLines.join('\n'));
    console.log(`CSV report: ${csvPath}`);

    // Detail CSV (per payment)
    const detailPath = join(this.config.outputDir, `reconciliation-detail-${timestamp}.csv`);
    // Would need to query individual payments
  }

  // Fetch heldForMerchant from contract (placeholder for now)
  async fetchHeldForMerchant(merchant: string): Promise<bigint> {
    // This would call the PaymentEscrow contract
    // const held = await publicClient.readContract({
    //   address: this.config.escrowAddress,
    //   abi: [...], // heldForMerchant function
    //   functionName: 'heldForMerchant',
    //   args: [merchant],
    // });
    // return held;
    return 0n;
  }
}

// Format bigint USDC (6 decimals) as string
export function formatUSDC(amount: bigint): string {
  const whole = amount / 1_000_000n;
  const frac = amount % 1_000_000n;
  return `${whole}.${frac.toString().padStart(6, '0')} USDC`;
}