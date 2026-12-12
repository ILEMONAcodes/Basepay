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

import { createWalletClient, http, parseEther, formatEther, keccak256, encodeAbiParameters, toHex, Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { baseSepolia } from "viem/chains";
import { X402PaymentRequirements, X402PaymentHeader, X402PaymentPayload, AgentConfig, AgentCallResult } from "./types.js";
import { validatePaymentRequirements, logPolicyDecision, recordPayment, createSpendTracker } from "./policy.js";
import { createBuilderCodeSuffix, DEFAULT_BASEPAY_BUILDER_CODE_CONFIG } from "./attribution.js";

// ============ EIP-3009 CONSTANTS ============

// EIP-3009 TransferWithAuthorization typehash (matches PaymentEscrow)
const EIP3009_TYPEHASH = keccak256(
  encodeAbiParameters(
    [{ type: "string", name: "TransferWithAuthorization" }],
    ["TransferWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,uint256 nonce)"]
  )
);

// EIP-712 Domain for USDC on Base Sepolia (matches PaymentEscrow constructor)
const USDC_NAME = "USD Coin";
const USDC_VERSION = "2";
const USDC_CHAIN_ID = 84532n; // Base Sepolia

// ============ HELPER FUNCTIONS ============

/**
 * Compute EIP-712 domain separator for USDC EIP-3009
 */
function computeEIP3009DomainSeparator(usdcAddress: Hex): Hex {
  const domainTypeHash = keccak256(
    encodeAbiParameters(
      [{ type: "string", name: "EIP712Domain" }],
      ["EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"]
    )
  );

  const nameHash = keccak256(encodeAbiParameters([{ type: "string" }], [USDC_NAME]));
  const versionHash = keccak256(encodeAbiParameters([{ type: "string" }], [USDC_VERSION]));

  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "bytes32" }, { type: "bytes32" }, { type: "uint256" }, { type: "address" }],
      [domainTypeHash, nameHash, versionHash, USDC_CHAIN_ID, usdcAddress]
    )
  );
}

/**
 * Compute EIP-3009 struct hash
 */
function computeEIP3009StructHash(
  from: Hex,
  to: Hex,
  value: bigint,
  validAfter: bigint,
  validBefore: bigint,
  nonce: bigint
): Hex {
  return keccak256(
    encodeAbiParameters(
      [
        { type: "bytes32" },
        { type: "address" },
        { type: "address" },
        { type: "uint256" },
        { type: "uint256" },
        { type: "uint256" },
        { type: "uint256" },
      ],
      [EIP3009_TYPEHASH, from, to, value, validAfter, validBefore, nonce]
    )
  );
}

/**
 * Compute full EIP-3009 digest for signing
 */
function computeEIP3009Digest(
  domainSeparator: Hex,
  from: Hex,
  to: Hex,
  value: bigint,
  validAfter: bigint,
  validBefore: bigint,
  nonce: bigint
): Hex {
  const structHash = computeEIP3009StructHash(from, to, value, validAfter, validBefore, nonce);
  return keccak256(encodeAbiParameters(
    [{ type: "bytes" }, { type: "bytes32" }, { type: "bytes32" }],
    [toHex("\x19\x01"), domainSeparator, structHash]
  ));
}

/**
 * Generate a secure random nonce
 */
function generateNonce(): bigint {
  // Use timestamp + random for uniqueness
  return BigInt(Date.now()) * 1000000n + BigInt(Math.floor(Math.random() * 1000000));
}

// ============ X402 CLIENT CLASS ============

export class X402Client {
  private config: AgentConfig;
  private walletClient: ReturnType<typeof createWalletClient>;
  private domainSeparator: Hex;
  private builderCodeSuffix: `0x${string}` | undefined;
  private tracker = createSpendTracker();
  private nonceCounter = 0n;

  constructor(config: AgentConfig) {
    this.config = config;

    const account = privateKeyToAccount(config.privateKey);

    // Configure Builder Code attribution if provided
    if (config.builderCode?.code) {
      this.builderCodeSuffix = createBuilderCodeSuffix({
        code: config.builderCode.code,
        additionalCodes: config.builderCode.additionalCodes,
      });
    }

    this.walletClient = createWalletClient({
      account,
      chain: baseSepolia,
      transport: http(config.rpcUrl),
      dataSuffix: this.builderCodeSuffix, // Auto-append Builder Code to all transactions
    });

    this.domainSeparator = computeEIP3009DomainSeparator(config.policy.usdcAddress);
  }

  /**
   * Get the agent's wallet address
   */
  get address(): Hex {
    return this.walletClient.account!.address;
  }

  /**
   * Get current spend tracker (read-only)
   */
  getTracker() {
    return { ...this.tracker };
  }

  /**
   * Get remaining session budget
   */
  getRemainingBudget() {
    return this.config.policy.maxSession - this.tracker.sessionSpent;
  }

  /**
   * Make an API call with automatic x402 payment handling
   */
  async call<T = unknown>(
    path: string,
    options: RequestInit = {}
  ): Promise<AgentCallResult<T>> {
    const url = `${this.config.apiUrl}${path}`;

    // Check host allowlist
    if (!isHostAllowed(url, this.config.policy.allowedHosts)) {
      return {
        success: false,
        error: `Host not allowlisted: ${new URL(url).host}`,
      };
    }

    // First request (may return 402)
    const response = await this.makeRequest(url, options);

    // If not 402, return response
    if (response.status !== 402) {
      if (!response.ok) {
        return {
          success: false,
          error: `HTTP ${response.status}: ${await response.text()}`,
        };
      }
      const data = await response.json() as T;
      return { success: true, data };
    }

    // Handle 402 - parse payment requirements
    const paymentRequirements = await response.json() as X402PaymentRequirements;

    // Validate against spend policy (CRITICAL SECURITY CHECK)
    const policyCheck = validatePaymentRequirements(paymentRequirements, this.config.policy, this.tracker);
    logPolicyDecision(policyCheck, paymentRequirements, this.tracker);

    if (!policyCheck.allowed) {
      return {
        success: false,
        error: `Spend policy rejected: ${policyCheck.reason}`,
      };
    }

    // Create payment header
    const paymentHeader = await this.createPaymentHeader(paymentRequirements, policyCheck.amount);

    // Retry request with payment header
    const retryResponse = await this.makeRequest(url, {
      ...options,
      headers: {
        ...options.headers,
        "X-PAYMENT": JSON.stringify(paymentHeader),
      },
    });

    if (!retryResponse.ok) {
      const errorText = await retryResponse.text();
      return {
        success: false,
        error: `Payment rejected (HTTP ${retryResponse.status}): ${errorText}`,
        paymentHeader,
        amountPaid: policyCheck.amount,
      };
    }

    const data = await retryResponse.json() as T;

    // Record successful payment
    recordPayment(this.tracker, policyCheck.amount);

    return {
      success: true,
      data,
      paymentHeader,
      amountPaid: policyCheck.amount,
    };
  }

  /**
   * Make HTTP request with timeout
   */
  private async makeRequest(url: string, options: RequestInit): Promise<Response> {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 30000);

    try {
      return await fetch(url, {
        ...options,
        signal: controller.signal,
      });
    } finally {
      clearTimeout(timeoutId);
    }
  }

  /**
   * Create x402 payment header with EIP-3009 signature
   */
  private async createPaymentHeader(
    requirements: X402PaymentRequirements,
    amount: bigint
  ): Promise<X402PaymentHeader & { builderCode?: `0x${string}` }> {
    const payer = this.address;
    const payTo = requirements.payTo as Hex;
    const usdcAddress = this.config.policy.usdcAddress;

    // Generate unique nonce
    const nonce = generateNonce();

    // Timestamps
    const validAfter = BigInt(Math.floor(Date.now() / 1000)) - 60n; // 1 min ago
    const deadline = BigInt(Math.floor(Date.now() / 1000)) + 300n; // 5 min from now

    // For upto scheme, the authorization value = maxAmount (user authorizes cap)
    // For exact scheme, value = amount
    const authValue = requirements.scheme === "upto"
      ? parseAmount(requirements.maxAmount)
      : amount;

    // Compute digest
    const digest = computeEIP3009Digest(
      this.domainSeparator,
      payer,
      usdcAddress, // EIP-3009 "to" is the token contract (USDC)
      authValue,
      validAfter,
      deadline,
      nonce
    );

    // Sign digest - returns 65-byte hex string (r + s + v)
    const signature = await this.walletClient.signMessage({
      message: { raw: digest },
      account: this.walletClient.account!
    });

    // Build authorization object (matches PaymentEscrow X402Lib.TransferWithAuthorization)
    // signature is the full 65-byte hex string (r || s || v)
    const authorization = {
      from: payer,
      to: usdcAddress,
      value: authValue.toString(),
      validAfter: validAfter.toString(),
      validBefore: deadline.toString(),
      nonce: nonce.toString(),
      signature: signature, // full hex signature
    };

    // Build payment header
    const header: X402PaymentHeader & { builderCode?: `0x${string}` } = {
      x402Version: 1,
      scheme: requirements.scheme,
      network: requirements.network,
      asset: requirements.asset,
      payTo: requirements.payTo,
      amount: amount.toString(), // actual amount being paid this request
      authorization,
    };

    // Include Builder Code for server-side settlement attribution
    if (this.builderCodeSuffix) {
      header.builderCode = this.builderCodeSuffix;
    }

    return header;
  }
}

// Re-export isHostAllowed from policy (avoid circular import)
function isHostAllowed(url: string, allowedHosts: string[]): boolean {
  try {
    const hostname = new URL(url).hostname;
    const port = new URL(url).port;
    const hostWithPort = port ? `${hostname}:${port}` : hostname;

    return allowedHosts.some(allowed => {
      if (allowed === hostWithPort) return true;
      if (allowed.startsWith("*.") && hostWithPort.endsWith(allowed.slice(1))) return true;
      return false;
    });
  } catch {
    return false;
  }
}

function parseAmount(amountStr: string, decimals: number = 6): bigint {
  if (amountStr.includes(".")) {
    const [whole, frac] = amountStr.split(".");
    const paddedFrac = (frac + "0".repeat(decimals)).slice(0, decimals);
    return BigInt(whole) * 10n ** BigInt(decimals) + BigInt(paddedFrac);
  }
  return BigInt(amountStr);
}