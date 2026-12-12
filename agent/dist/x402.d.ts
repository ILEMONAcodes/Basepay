/**
 * x402 Client - Handles 402 payment flow
 *
 * Flow:
 * 1. Make request to API
 * 2. If 402, parse payment requirements
 * 3. Validate against spend policy (HARD LIMITS)
 * 4. Create EIP-3009 authorization signature
 * 5. Retry request with x402 payment header
 * 6. Server settles on-chain via PaymentEscrow.settleX402Exact/Upto
 * 7. Return response data
 */
import { Hex } from "viem";
import { AgentConfig, AgentCallResult } from "./types.js";
export declare class X402Client {
    private config;
    private walletClient;
    private domainSeparator;
    private tracker;
    private nonceCounter;
    constructor(config: AgentConfig);
    /**
     * Get the agent's wallet address
     */
    get address(): Hex;
    /**
     * Get current spend tracker (read-only)
     */
    getTracker(): {
        sessionSpent: bigint;
        requestCount: number;
        sessionStart: number;
    };
    /**
     * Get remaining session budget
     */
    getRemainingBudget(): bigint;
    /**
     * Make an API call with automatic x402 payment handling
     */
    call<T = unknown>(path: string, options?: RequestInit): Promise<AgentCallResult<T>>;
    /**
     * Make HTTP request with timeout
     */
    private makeRequest;
    /**
     * Create x402 payment header with EIP-3009 signature
     */
    private createPaymentHeader;
}
//# sourceMappingURL=x402.d.ts.map