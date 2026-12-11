// Viem client and contract ABIs for BasePay Indexer
import { createPublicClient, http, parseEventLogs, decodeEventLog } from 'viem';
import { baseSepolia } from 'viem/chains';
import { config } from 'dotenv';
// Load environment variables
config();
export const RPC_URL = process.env.BASE_SEPOLIA_RPC_URL || 'https://sepolia.base.org';
export const PAYMENT_ESCROW_ADDRESS = process.env.PAYMENT_ESCROW_ADDRESS;
export const PURCHASE_RECEIPT_ADDRESS = process.env.PURCHASE_RECEIPT_ADDRESS;
if (!PAYMENT_ESCROW_ADDRESS) {
    throw new Error('PAYMENT_ESCROW_ADDRESS not set in .env');
}
if (!PURCHASE_RECEIPT_ADDRESS) {
    throw new Error('PURCHASE_RECEIPT_ADDRESS not set in .env');
}
// Create viem public client - use any to avoid type conflicts between viem versions
export const publicClient = createPublicClient({
    chain: baseSepolia,
    transport: http(RPC_URL),
});
// ============================================
// CONTRACT ABIs (subset of events we index)
// ============================================
// PaymentEscrow events
export const paymentEscrowAbi = [
    // PaymentCharged(paymentId, payer, receiver, amount, feeAmount, collector)
    {
        type: 'event',
        name: 'PaymentCharged',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
            { name: 'payer', type: 'address', indexed: true },
            { name: 'receiver', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
            { name: 'feeAmount', type: 'uint256', indexed: false },
            { name: 'collector', type: 'address', indexed: false },
        ],
    },
    // PaymentAuthorized(paymentId, payer, receiver, amount, expiry, collector)
    {
        type: 'event',
        name: 'PaymentAuthorized',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
            { name: 'payer', type: 'address', indexed: true },
            { name: 'receiver', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
            { name: 'expiry', type: 'uint256', indexed: false },
            { name: 'collector', type: 'address', indexed: false },
        ],
    },
    // PaymentCaptured(paymentId, receiver, amount, feeAmount)
    {
        type: 'event',
        name: 'PaymentCaptured',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
            { name: 'receiver', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
            { name: 'feeAmount', type: 'uint256', indexed: false },
        ],
    },
    // PaymentRefunded(paymentId, payer, amount)
    {
        type: 'event',
        name: 'PaymentRefunded',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
            { name: 'payer', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
        ],
    },
    // PaymentVoided(paymentId)
    {
        type: 'event',
        name: 'PaymentVoided',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
        ],
    },
    // PaymentExpired(paymentId)
    {
        type: 'event',
        name: 'PaymentExpired',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
        ],
    },
    // PaymentSplit(paymentId, recipients, amounts)
    {
        type: 'event',
        name: 'PaymentSplit',
        inputs: [
            { name: 'paymentId', type: 'bytes32', indexed: true },
            { name: 'recipients', type: 'address[]', indexed: false },
            { name: 'amounts', type: 'uint256[]', indexed: false },
        ],
    },
    // BatchPayout(admin, recipients, amounts, totalAmount)
    {
        type: 'event',
        name: 'BatchPayout',
        inputs: [
            { name: 'admin', type: 'address', indexed: true },
            { name: 'recipients', type: 'address[]', indexed: false },
            { name: 'amounts', type: 'uint256[]', indexed: false },
            { name: 'totalAmount', type: 'uint256', indexed: false },
        ],
    },
    // SpendPermissionCreated(permissionId, account, spender, token, allowance, period, start, end, salt)
    {
        type: 'event',
        name: 'SpendPermissionCreated',
        inputs: [
            { name: 'permissionId', type: 'bytes32', indexed: true },
            { name: 'account', type: 'address', indexed: true },
            { name: 'spender', type: 'address', indexed: true },
            { name: 'token', type: 'address', indexed: false },
            { name: 'allowance', type: 'uint256', indexed: false },
            { name: 'period', type: 'uint256', indexed: false },
            { name: 'start', type: 'uint256', indexed: false },
            { name: 'end', type: 'uint256', indexed: false },
            { name: 'salt', type: 'bytes32', indexed: false },
        ],
    },
    // SpendPermissionCharged(permissionId, receiver, amount, periodStart)
    {
        type: 'event',
        name: 'SpendPermissionCharged',
        inputs: [
            { name: 'permissionId', type: 'bytes32', indexed: true },
            { name: 'receiver', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
            { name: 'periodStart', type: 'uint256', indexed: false },
        ],
    },
    // SpendPermissionRevoked(permissionId)
    {
        type: 'event',
        name: 'SpendPermissionRevoked',
        inputs: [
            { name: 'permissionId', type: 'bytes32', indexed: true },
        ],
    },
];
// PurchaseReceipt events
export const purchaseReceiptAbi = [
    // ReceiptMinted(tokenId, payer, merchant, amount, paymentId)
    {
        type: 'event',
        name: 'ReceiptMinted',
        inputs: [
            { name: 'tokenId', type: 'uint256', indexed: true },
            { name: 'payer', type: 'address', indexed: true },
            { name: 'merchant', type: 'address', indexed: true },
            { name: 'amount', type: 'uint256', indexed: false },
            { name: 'paymentId', type: 'bytes32', indexed: false },
        ],
    },
];
// Combined ABI for fetching all events at once
export const combinedAbi = [...paymentEscrowAbi, ...purchaseReceiptAbi];
// Event names we care about
export const EVENT_NAMES = [
    'PaymentCharged',
    'PaymentAuthorized',
    'PaymentCaptured',
    'PaymentRefunded',
    'PaymentVoided',
    'PaymentExpired',
    'PaymentSplit',
    'BatchPayout',
    'SpendPermissionCreated',
    'SpendPermissionCharged',
    'SpendPermissionRevoked',
    'ReceiptMinted',
];
// Fetch logs for a block range
export async function fetchLogs(client, fromBlock, toBlock, address, abi) {
    const logs = await client.getLogs({
        address,
        fromBlock,
        toBlock,
    });
    // Parse using the ABI - don't filter by eventName to get all events
    const parsed = parseEventLogs({
        abi,
        logs,
    });
    return parsed.map((log, i) => ({
        eventName: log.eventName,
        args: log.args,
        blockNumber: logs[i].blockNumber,
        blockHash: logs[i].blockHash,
        transactionHash: logs[i].transactionHash,
        logIndex: logs[i].logIndex,
    }));
}
// Decode a single log (for watchContractEvent callback)
export function decodeLog(log) {
    try {
        const decoded = decodeEventLog({
            abi: combinedAbi,
            data: log.data,
            topics: log.topics,
        });
        return {
            eventName: decoded.eventName,
            args: decoded.args,
            blockNumber: log.blockNumber,
            blockHash: log.blockHash,
            transactionHash: log.transactionHash,
            logIndex: log.logIndex,
        };
    }
    catch {
        // Not an event we care about
        return null;
    }
}
//# sourceMappingURL=client.js.map