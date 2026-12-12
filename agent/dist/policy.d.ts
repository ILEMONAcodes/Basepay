/**
 * Spend Policy Enforcement
 *
 * This module contains the HARD LIMITS that the agent enforces.
 * CRITICAL: API responses (including x402 payment requirements) are UNTRUSTED DATA.
 * The agent MUST validate all amounts against local policy before signing any payment.
 * This prevents prompt injection, malicious servers, or compromised responses from draining funds.
 */
import { SpendPolicy, SpendTracker, SpendCheckResult, X402PaymentRequirements } from "./types.js";
/**
 * Check if a host is allowlisted
 * Prevents SSRF and redirect attacks to unauthorized endpoints
 */
export declare function isHostAllowed(url: string, allowedHosts: string[]): boolean;
/**
 * Parse amount string to bigint (handles decimal strings)
 * x402 amounts come as strings, may have decimals
 */
export declare function parseAmount(amountStr: string, decimals?: number): bigint;
/**
 * Format bigint amount to human-readable string
 */
export declare function formatAmount(amount: bigint, decimals?: number): string;
/**
 * Validate x402 payment requirements against local spend policy
 * THIS IS THE CRITICAL SECURITY CHECK - runs before any signature is created
 */
export declare function validatePaymentRequirements(requirements: X402PaymentRequirements, policy: SpendPolicy, tracker: SpendTracker): SpendCheckResult;
/**
 * Create a new spend tracker
 */
export declare function createSpendTracker(): SpendTracker;
/**
 * Record a successful payment in the tracker
 */
export declare function recordPayment(tracker: SpendTracker, amount: bigint): void;
/**
 * Get remaining session budget
 */
export declare function getRemainingBudget(policy: SpendPolicy, tracker: SpendTracker): bigint;
/**
 * Log spend policy decision (for audit trail)
 */
export declare function logPolicyDecision(check: SpendCheckResult, requirements: X402PaymentRequirements, tracker: SpendTracker): void;
//# sourceMappingURL=policy.d.ts.map