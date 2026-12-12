/**
 * BasePay Buyer Agent Types
 *
 * Defines the spend policy, x402 payment requirements, and agent state.
 * Policy limits are HARD CODED in the agent - API responses cannot override them.
 */

// ============ SPEND POLICY ============

/**
 * Hard spend limits enforced by the agent.
 * These are set at agent startup and CANNOT be changed by API responses.
 * This prevents prompt injection / malicious server responses from draining the wallet.
 */
export interface SpendPolicy {
  /** Maximum USDC (base units, 6 decimals) per single request */
  maxPerRequest: bigint;
  /** Maximum USDC (base units) total for this agent session */
  maxSession: bigint;
  /** Allowlisted hosts the agent will call (prevents SSRF / redirect attacks) */
  allowedHosts: string[];
  /** Chain ID for x402 payments (84532 = Base Sepolia) */
  chainId: number;
  /** USDC token address on the chain */
  usdcAddress: `0x${string}`;
  /** PaymentEscrow contract address for settlement */
  paymentEscrowAddress: `0x${string}`;
}

/**
 * Current spend tracking for the session
 */
export interface SpendTracker {
  /** Total USDC spent this session (base units) */
  sessionSpent: bigint;
  /** Number of requests made this session */
  requestCount: number;
  /** Timestamp when session started */
  sessionStart: number;
}

// ============ x402 PAYMENT ============

/**
 * x402 Payment Requirements from server (402 response)
 * Per x402 spec: https://github.com/coinbase/x402
 */
export interface X402PaymentRequirements {
  /** Scheme: "exact" (fixed price) or "upto" (usage-based cap) */
  scheme: "exact" | "upto";
  /** Network identifier (e.g., "base-sepolia") */
  network: string;
  /** Asset address (USDC) */
  asset: string;
  /** Payee address (merchant) */
  payTo: string;
  /** Amount in base units (for exact) or max amount (for upto) */
  maxAmount: string;
  /** Optional: actual amount for upto (filled by server after handler runs) */
  amount?: string;
  /** Optional: resource/method identifier */
  resource?: string;
  /** Optional: description */
  description?: string;
  /** Optional: mime type */
  mimeType?: string;
  /** Optional: output schema */
  outputSchema?: unknown;
}

/**
 * x402 Payment Header sent by client
 */
export interface X402PaymentHeader {
  /** x402 protocol version */
  x402Version: number;
  /** Scheme used */
  scheme: "exact" | "upto";
  /** Network */
  network: string;
  /** Asset address */
  asset: string;
  /** Payee */
  payTo: string;
  /** Amount in base units */
  amount: string;
  /** Authorization signature (EIP-3009) */
  authorization: {
    from: string;
    to: string;
    value: string;
    validAfter: string;
    validBefore: string;
    nonce: string;
    signature: string; // hex encoded v,r,s
  };
}

/**
 * Complete x402 payment payload for settlement
 */
export interface X402PaymentPayload {
  paymentId: `0x${string}`;
  payer: `0x${string}`;
  payTo: `0x${string}`;
  amount: bigint; // actual amount for exact, maxAmount for upto
  maxAmount: bigint; // same as amount for exact, max for upto
  deadline: bigint;
  authorization: {
    from: `0x${string}`;
    to: `0x${string}`;
    value: bigint;
    validAfter: bigint;
    validBefore: bigint;
    nonce: bigint;
    v: number;
    r: `0x${string}`;
    s: `0x${string}`;
  };
  /** Optional Builder Code for transaction attribution (ERC-8021) */
  builderCode?: `0x${string}`;
}

// ============ AGENT STATE ============

/**
 * Result of a spend policy check
 */
export interface SpendCheckResult {
  allowed: boolean;
  reason?: string;
  /** Amount that would be spent if allowed */
  amount: bigint;
}

/**
 * Result of an x402 API call
 */
export interface AgentCallResult<T = unknown> {
  success: boolean;
  data?: T;
  error?: string;
  /** x402 payment header used (if payment was made) */
  paymentHeader?: X402PaymentHeader;
  /** Amount actually paid (base units) */
  amountPaid?: bigint;
  /** Transaction hash if settled on-chain */
  txHash?: `0x${string}`;
}

/**
 * Agent configuration from environment
 */
export interface AgentConfig {
  rpcUrl: string;
  privateKey: `0x${string}`;
  apiUrl: string;
  policy: SpendPolicy;
  /** Builder Code configuration for transaction attribution */
  builderCode?: {
    code: string;
    additionalCodes?: string[];
  };
}