// Event processing: decode logs and update derived tables
export class EventProcessor {
    db;
    client;
    constructor(db, client) {
        this.db = db;
        this.client = client;
    }
    // Process a single decoded event
    async processEvent(event) {
        // Store raw event (idempotent)
        const indexedEvent = {
            txHash: event.transactionHash,
            logIndex: event.logIndex,
            blockNumber: event.blockNumber,
            blockHash: event.blockHash,
            eventName: event.eventName,
            eventArgs: event.args,
            processedAt: BigInt(Date.now()),
        };
        const inserted = this.db.upsertEvent(indexedEvent);
        if (!inserted) {
            // Already processed, skip derived updates (idempotent)
            return;
        }
        // Update derived tables based on event type
        await this.updateDerivedTables(event);
    }
    async updateDerivedTables(event) {
        const now = BigInt(Date.now());
        switch (event.eventName) {
            case 'PaymentCharged':
                await this.handlePaymentCharged(event, now);
                break;
            case 'PaymentAuthorized':
                await this.handlePaymentAuthorized(event, now);
                break;
            case 'PaymentCaptured':
                await this.handlePaymentCaptured(event, now);
                break;
            case 'PaymentRefunded':
                await this.handlePaymentRefunded(event, now);
                break;
            case 'PaymentVoided':
                await this.handlePaymentVoided(event, now);
                break;
            case 'PaymentExpired':
                await this.handlePaymentExpired(event, now);
                break;
            case 'PaymentSplit':
                await this.handlePaymentSplit(event, now);
                break;
            case 'BatchPayout':
                // Just log for now - payouts are admin operations
                const bpArgs = event.args;
                console.log(`BatchPayout: ${bpArgs.recipients?.length ?? 0} recipients, total ${bpArgs.totalAmount ?? 0n}`);
                break;
            case 'SpendPermissionCreated':
                await this.handleSpendPermissionCreated(event, now);
                break;
            case 'SpendPermissionCharged':
                // Track for info; main logic is in spend permission state
                console.log(`SpendPermissionCharged: ${event.args.permissionId}, amount ${event.args.amount}`);
                break;
            case 'SpendPermissionRevoked':
                await this.handleSpendPermissionRevoked(event, now);
                break;
            case 'ReceiptMinted':
                await this.handleReceiptMinted(event, now);
                break;
            default:
                console.warn(`Unknown event: ${event.eventName}`);
        }
    }
    async handlePaymentCharged(event, now) {
        const args = event.args;
        const payment = {
            paymentId: args.paymentId,
            payer: args.payer,
            merchant: args.receiver,
            amount: args.amount,
            feeAmount: args.feeAmount,
            status: 'CAPTURED', // charge = immediate capture
            authorizedAt: now,
            capturedAt: now,
            collector: args.collector,
            createdAt: now,
            updatedAt: now,
            refundedAmount: 0n,
        };
        this.db.upsertPayment(payment);
        console.log(`PaymentCharged: ${args.paymentId} ${args.amount} -> ${args.receiver}`);
    }
    async handlePaymentAuthorized(event, now) {
        const args = event.args;
        const payment = {
            paymentId: args.paymentId,
            payer: args.payer,
            merchant: args.receiver,
            amount: args.amount,
            feeAmount: 0n, // Fee paid on capture
            status: 'AUTHORIZED',
            authorizedAt: now,
            collector: args.collector,
            createdAt: now,
            updatedAt: now,
            refundedAmount: 0n,
        };
        this.db.upsertPayment(payment);
        console.log(`PaymentAuthorized: ${args.paymentId} ${args.amount} -> ${args.receiver} (expires ${args.expiry})`);
    }
    async handlePaymentCaptured(event, now) {
        const args = event.args;
        const existing = this.db.getPayment(args.paymentId);
        if (!existing) {
            console.warn(`PaymentCaptured: payment ${args.paymentId} not found, creating`);
            const payment = {
                paymentId: args.paymentId,
                payer: '', // Unknown from this event alone
                merchant: args.receiver,
                amount: args.amount,
                feeAmount: args.feeAmount,
                status: 'CAPTURED',
                capturedAt: now,
                createdAt: now,
                updatedAt: now,
                refundedAmount: 0n,
                collector: '', // Unknown from this event alone
            };
            this.db.upsertPayment(payment);
            return;
        }
        // Update existing payment
        const updated = {
            ...existing,
            merchant: args.receiver,
            amount: args.amount,
            feeAmount: args.feeAmount,
            status: 'CAPTURED',
            capturedAt: now,
            updatedAt: now,
        };
        this.db.upsertPayment(updated);
        console.log(`PaymentCaptured: ${args.paymentId} ${args.amount} -> ${args.receiver}`);
    }
    async handlePaymentRefunded(event, now) {
        const args = event.args;
        const existing = this.db.getPayment(args.paymentId);
        if (!existing) {
            console.warn(`PaymentRefunded: payment ${args.paymentId} not found`);
            return;
        }
        const newRefundedAmount = existing.refundedAmount + args.amount;
        const isFullRefund = newRefundedAmount >= existing.amount;
        const updated = {
            ...existing,
            refundedAmount: newRefundedAmount,
            refundedAt: now,
            status: isFullRefund ? 'REFUNDED' : existing.status,
            updatedAt: now,
        };
        this.db.upsertPayment(updated);
        console.log(`PaymentRefunded: ${args.paymentId} ${args.amount} (total refunded: ${newRefundedAmount})`);
    }
    async handlePaymentVoided(event, now) {
        const args = event.args;
        const existing = this.db.getPayment(args.paymentId);
        if (!existing) {
            console.warn(`PaymentVoided: payment ${args.paymentId} not found`);
            return;
        }
        const updated = {
            ...existing,
            status: 'VOIDED',
            voidedAt: now,
            updatedAt: now,
        };
        this.db.upsertPayment(updated);
        console.log(`PaymentVoided: ${args.paymentId}`);
    }
    async handlePaymentExpired(event, now) {
        const args = event.args;
        const existing = this.db.getPayment(args.paymentId);
        if (!existing) {
            console.warn(`PaymentExpired: payment ${args.paymentId} not found`);
            return;
        }
        const updated = {
            ...existing,
            status: 'EXPIRED',
            expiredAt: now,
            updatedAt: now,
        };
        this.db.upsertPayment(updated);
        console.log(`PaymentExpired: ${args.paymentId}`);
    }
    async handlePaymentSplit(event, now) {
        const args = event.args;
        const existing = this.db.getPayment(args.paymentId);
        if (!existing) {
            console.warn(`PaymentSplit: payment ${args.paymentId} not found`);
            return;
        }
        // Remove old split shares and insert new ones
        this.db.deleteSplitShares(args.paymentId);
        for (let i = 0; i < args.recipients.length; i++) {
            const share = {
                paymentId: args.paymentId,
                recipient: args.recipients[i],
                bps: 0, // Would need total amount to calculate bps
                amount: args.amounts[i],
            };
            this.db.upsertSplitShare(share);
        }
        const updated = {
            ...existing,
            splitAt: now,
            updatedAt: now,
        };
        this.db.upsertPayment(updated);
        console.log(`PaymentSplit: ${args.paymentId} to ${args.recipients.length} recipients`);
    }
    async handleSpendPermissionCreated(event, now) {
        const args = event.args;
        const perm = {
            permissionId: args.permissionId,
            account: args.account,
            spender: args.spender,
            token: args.token,
            allowance: args.allowance,
            period: args.period,
            startTime: args.start,
            endTime: args.end,
            revoked: false,
            createdAt: now,
        };
        this.db.upsertSpendPermission(perm);
        console.log(`SpendPermissionCreated: ${args.permissionId} for ${args.account}`);
    }
    async handleSpendPermissionRevoked(event, now) {
        const args = event.args;
        const existing = this.db.getSpendPermission(args.permissionId);
        if (!existing) {
            console.warn(`SpendPermissionRevoked: permission ${args.permissionId} not found`);
            return;
        }
        const updated = {
            ...existing,
            revoked: true,
        };
        this.db.upsertSpendPermission(updated);
        console.log(`SpendPermissionRevoked: ${args.permissionId}`);
    }
    async handleReceiptMinted(event, now) {
        const args = event.args;
        const receipt = {
            tokenId: args.tokenId,
            paymentId: args.paymentId,
            payer: args.payer,
            merchant: args.merchant,
            amount: args.amount,
            timestamp: now,
        };
        this.db.upsertReceipt(receipt);
        console.log(`ReceiptMinted: token ${args.tokenId} for payment ${args.paymentId}`);
    }
    // Process a batch of events
    async processBatch(events) {
        for (const event of events) {
            await this.processEvent(event);
        }
    }
}
//# sourceMappingURL=process.js.map