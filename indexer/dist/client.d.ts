import { type Abi } from 'viem';
export declare const RPC_URL: string;
export declare const PAYMENT_ESCROW_ADDRESS: `0x${string}`;
export declare const PURCHASE_RECEIPT_ADDRESS: `0x${string}`;
export declare const publicClient: any;
export declare const paymentEscrowAbi: readonly [{
    readonly type: "event";
    readonly name: "PaymentCharged";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "feeAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "collector";
        readonly type: "address";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentAuthorized";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "expiry";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "collector";
        readonly type: "address";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentCaptured";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "feeAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentRefunded";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentVoided";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentExpired";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentSplit";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "recipients";
        readonly type: "address[]";
        readonly indexed: false;
    }, {
        readonly name: "amounts";
        readonly type: "uint256[]";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "BatchPayout";
    readonly inputs: readonly [{
        readonly name: "admin";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "recipients";
        readonly type: "address[]";
        readonly indexed: false;
    }, {
        readonly name: "amounts";
        readonly type: "uint256[]";
        readonly indexed: false;
    }, {
        readonly name: "totalAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionCreated";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "account";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "spender";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "token";
        readonly type: "address";
        readonly indexed: false;
    }, {
        readonly name: "allowance";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "period";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "start";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "end";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "salt";
        readonly type: "bytes32";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionCharged";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "periodStart";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionRevoked";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}];
export declare const purchaseReceiptAbi: readonly [{
    readonly type: "event";
    readonly name: "ReceiptMinted";
    readonly inputs: readonly [{
        readonly name: "tokenId";
        readonly type: "uint256";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "merchant";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: false;
    }];
}];
export declare const combinedAbi: readonly [{
    readonly type: "event";
    readonly name: "PaymentCharged";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "feeAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "collector";
        readonly type: "address";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentAuthorized";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "expiry";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "collector";
        readonly type: "address";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentCaptured";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "feeAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentRefunded";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentVoided";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentExpired";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}, {
    readonly type: "event";
    readonly name: "PaymentSplit";
    readonly inputs: readonly [{
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "recipients";
        readonly type: "address[]";
        readonly indexed: false;
    }, {
        readonly name: "amounts";
        readonly type: "uint256[]";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "BatchPayout";
    readonly inputs: readonly [{
        readonly name: "admin";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "recipients";
        readonly type: "address[]";
        readonly indexed: false;
    }, {
        readonly name: "amounts";
        readonly type: "uint256[]";
        readonly indexed: false;
    }, {
        readonly name: "totalAmount";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionCreated";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "account";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "spender";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "token";
        readonly type: "address";
        readonly indexed: false;
    }, {
        readonly name: "allowance";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "period";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "start";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "end";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "salt";
        readonly type: "bytes32";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionCharged";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }, {
        readonly name: "receiver";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "periodStart";
        readonly type: "uint256";
        readonly indexed: false;
    }];
}, {
    readonly type: "event";
    readonly name: "SpendPermissionRevoked";
    readonly inputs: readonly [{
        readonly name: "permissionId";
        readonly type: "bytes32";
        readonly indexed: true;
    }];
}, {
    readonly type: "event";
    readonly name: "ReceiptMinted";
    readonly inputs: readonly [{
        readonly name: "tokenId";
        readonly type: "uint256";
        readonly indexed: true;
    }, {
        readonly name: "payer";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "merchant";
        readonly type: "address";
        readonly indexed: true;
    }, {
        readonly name: "amount";
        readonly type: "uint256";
        readonly indexed: false;
    }, {
        readonly name: "paymentId";
        readonly type: "bytes32";
        readonly indexed: false;
    }];
}];
export declare const EVENT_NAMES: readonly ["PaymentCharged", "PaymentAuthorized", "PaymentCaptured", "PaymentRefunded", "PaymentVoided", "PaymentExpired", "PaymentSplit", "BatchPayout", "SpendPermissionCreated", "SpendPermissionCharged", "SpendPermissionRevoked", "ReceiptMinted"];
export type DecodedEvent = {
    eventName: string;
    args: Record<string, unknown>;
    blockNumber: bigint;
    blockHash: string;
    transactionHash: string;
    logIndex: number;
};
export declare function fetchLogs(client: any, fromBlock: bigint, toBlock: bigint, address: `0x${string}`, abi: Abi): Promise<DecodedEvent[]>;
export declare function decodeLog(log: any): DecodedEvent | null;
//# sourceMappingURL=client.d.ts.map