export interface Cursor {
    name: string;
    lastProcessedBlock: bigint;
    lastProcessedBlockHash?: string;
    updatedAt: bigint;
}
export interface IndexedEvent {
    txHash: string;
    logIndex: number;
    blockNumber: bigint;
    blockHash: string;
    eventName: string;
    eventArgs: Record<string, unknown>;
    processedAt: bigint;
}
export interface Payment {
    paymentId: string;
    payer: string;
    merchant: string;
    amount: bigint;
    feeAmount: bigint;
    status: PaymentStatus;
    authorizedAt?: bigint;
    capturedAt?: bigint;
    voidedAt?: bigint;
    expiredAt?: bigint;
    refundedAt?: bigint;
    refundedAmount: bigint;
    splitAt?: bigint;
    orderRef?: string;
    metadata?: string;
    collector: string;
    createdAt: bigint;
    updatedAt: bigint;
}
export type PaymentStatus = 'AUTHORIZED' | 'CAPTURED' | 'VOIDED' | 'EXPIRED' | 'REFUNDED';
export interface SpendPermission {
    permissionId: string;
    account: string;
    spender: string;
    token: string;
    allowance: bigint;
    period: bigint;
    startTime: bigint;
    endTime: bigint;
    revoked: boolean;
    createdAt: bigint;
}
export interface SplitShare {
    id: number;
    paymentId: string;
    recipient: string;
    bps: number;
    amount: bigint;
}
export interface Receipt {
    tokenId: bigint;
    paymentId: string;
    payer: string;
    merchant: string;
    amount: bigint;
    timestamp: bigint;
    orderRef?: string;
    metadata?: string;
}
export interface ReconciliationRow {
    merchant: string;
    periodStart: bigint;
    periodEnd: bigint;
    grossCharged: bigint;
    grossCaptured: bigint;
    totalFees: bigint;
    grossVoided: bigint;
    grossRefunded: bigint;
    grossExpired: bigint;
    netPayout: bigint;
    onChainBalance: bigint;
    discrepancy: bigint;
    paymentCount: number;
}
export interface ReconciliationReport {
    generatedAt: bigint;
    fromBlock: bigint;
    toBlock: bigint;
    rows: ReconciliationRow[];
    summary: {
        totalGrossCharged: bigint;
        totalGrossCaptured: bigint;
        totalFees: bigint;
        totalGrossVoided: bigint;
        totalGrossRefunded: bigint;
        totalGrossExpired: bigint;
        totalNetPayout: bigint;
        totalDiscrepancy: bigint;
        merchantCount: number;
    };
}
export interface PaymentChargedArgs {
    paymentId: string;
    payer: string;
    receiver: string;
    amount: bigint;
    feeAmount: bigint;
    collector: string;
}
export interface PaymentAuthorizedArgs {
    paymentId: string;
    payer: string;
    receiver: string;
    amount: bigint;
    expiry: bigint;
    collector: string;
}
export interface PaymentCapturedArgs {
    paymentId: string;
    receiver: string;
    amount: bigint;
    feeAmount: bigint;
}
export interface PaymentRefundedArgs {
    paymentId: string;
    payer: string;
    amount: bigint;
}
export interface PaymentVoidedArgs {
    paymentId: string;
}
export interface PaymentExpiredArgs {
    paymentId: string;
}
export interface PaymentSplitArgs {
    paymentId: string;
    recipients: string[];
    amounts: bigint[];
}
export interface BatchPayoutArgs {
    admin: string;
    recipients: string[];
    amounts: bigint[];
    totalAmount: bigint;
}
export interface SpendPermissionCreatedArgs {
    permissionId: string;
    account: string;
    spender: string;
    token: string;
    allowance: bigint;
    period: bigint;
    start: bigint;
    end: bigint;
    salt: string;
}
export interface SpendPermissionChargedArgs {
    permissionId: string;
    receiver: string;
    amount: bigint;
    periodStart: bigint;
}
export interface SpendPermissionRevokedArgs {
    permissionId: string;
}
export interface ReceiptMintedArgs {
    tokenId: bigint;
    payer: string;
    merchant: string;
    amount: bigint;
    paymentId: string;
}
export type EventArgs = PaymentChargedArgs | PaymentAuthorizedArgs | PaymentCapturedArgs | PaymentRefundedArgs | PaymentVoidedArgs | PaymentExpiredArgs | PaymentSplitArgs | BatchPayoutArgs | SpendPermissionCreatedArgs | SpendPermissionChargedArgs | SpendPermissionRevokedArgs | ReceiptMintedArgs;
//# sourceMappingURL=types.d.ts.map