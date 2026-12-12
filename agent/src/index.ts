/**
 * BasePay Buyer Agent - Main Entry Point
 *
 * A CLI agent that makes x402-protected API calls with hard spend limits.
 * Policy limits are enforced locally and CANNOT be overridden by server responses.
 *
 * Usage:
 *   npm run dev -- <path> [options]
 *   npm run dev -- /api/paid --method POST --body '{"key":"value"}'
 */

import { program } from "commander";
import dotenv from "dotenv";
import { X402Client } from "./x402.js";
import { AgentConfig, SpendPolicy } from "./types.js";
import { createSpendTracker, formatAmount } from "./policy.js";

// Load environment
dotenv.config();

// ============ CONFIGURATION ============

function loadConfig(): AgentConfig {
  const required = [
    "BASE_SEPOLIA_RPC_URL",
    "AGENT_PRIVATE_KEY",
    "X402_API_URL",
    "MAX_PER_REQUEST_USDC",
    "MAX_SESSION_USDC",
    "ALLOWED_HOSTS",
    "USDC_ADDRESS",
    "PAYMENT_ESCROW_ADDRESS",
  ];

  for (const key of required) {
    if (!process.env[key]) {
      throw new Error(`Missing required env var: ${key}`);
    }
  }

  const policy: SpendPolicy = {
    maxPerRequest: BigInt(process.env.MAX_PER_REQUEST_USDC!),
    maxSession: BigInt(process.env.MAX_SESSION_USDC!),
    allowedHosts: process.env.ALLOWED_HOSTS!.split(",").map(h => h.trim()),
    chainId: parseInt(process.env.CHAIN_ID || "84532"),
    usdcAddress: process.env.USDC_ADDRESS! as `0x${string}`,
    paymentEscrowAddress: process.env.PAYMENT_ESCROW_ADDRESS! as `0x${string}`,
  };

  // Optional Builder Code for transaction attribution
  const builderCode = process.env.BUILDER_CODE ? {
    code: process.env.BUILDER_CODE,
    additionalCodes: process.env.BUILDER_CODE_ADDITIONAL?.split(",").map(c => c.trim()) || [],
  } : undefined;

  return {
    rpcUrl: process.env.BASE_SEPOLIA_RPC_URL!,
    privateKey: process.env.AGENT_PRIVATE_KEY! as `0x${string}`,
    apiUrl: process.env.X402_API_URL!,
    policy,
    builderCode,
  };
}

// ============ CLI COMMANDS ============

const config = loadConfig();
const client = new X402Client(config);

program
  .name("basepay-agent")
  .description("x402 buyer agent with hard spend limits")
  .version("1.0.0");

program
  .command("call <path>")
  .description("Make an API call with automatic x402 payment")
  .option("-m, --method <method>", "HTTP method", "GET")
  .option("-b, --body <body>", "Request body (JSON)")
  .option("-H, --header <header>", "Additional header (can repeat)", [])
  .action(async (path, options) => {
    console.log(`[Agent] Calling ${options.method} ${config.apiUrl}${path}`);
    console.log(`[Agent] Wallet: ${client.address}`);
    console.log(`[Agent] Session spent: ${formatAmount(client.getTracker().sessionSpent)} / ${formatAmount(config.policy.maxSession)} USDC`);
    console.log(`[Agent] Per-request limit: ${formatAmount(config.policy.maxPerRequest)} USDC`);
    console.log("---");

    const headers: Record<string, string> = {
      "Content-Type": "application/json",
    };
    for (const h of options.header) {
      const [key, ...valParts] = h.split(":");
      if (valParts.length > 0) {
        headers[key.trim()] = valParts.join(":").trim();
      }
    }

    const result = await client.call(path, {
      method: options.method,
      body: options.body,
      headers,
    });

    console.log("---");
    if (result.success) {
      console.log(`✅ Success!`);
      if (result.amountPaid) {
        console.log(`💰 Paid: ${formatAmount(result.amountPaid)} USDC`);
      }
      if (result.paymentHeader) {
        console.log(`🔐 Scheme: ${result.paymentHeader.scheme}`);
        console.log(`📝 Payment ID: ${result.paymentHeader.authorization.nonce}`);
      }
      console.log(`📊 Session total: ${formatAmount(client.getTracker().sessionSpent)} USDC`);
      console.log(`📊 Requests this session: ${client.getTracker().requestCount}`);
      if (result.data) {
        console.log(`📄 Response: ${JSON.stringify(result.data, null, 2)}`);
      }
    } else {
      console.log(`❌ Failed: ${result.error}`);
      if (result.amountPaid) {
        console.log(`💰 Amount attempted: ${formatAmount(result.amountPaid)} USDC`);
      }
      process.exit(1);
    }
  });

program
  .command("status")
  .description("Show agent status and spend policy")
  .action(() => {
    const tracker = client.getTracker();
    console.log("=== BasePay Buyer Agent Status ===");
    console.log(`Wallet: ${client.address}`);
    console.log(`API Endpoint: ${config.apiUrl}`);
    console.log(`Chain: Base Sepolia (${config.policy.chainId})`);
    console.log(`USDC: ${config.policy.usdcAddress}`);
    console.log(`PaymentEscrow: ${config.policy.paymentEscrowAddress}`);
    if (config.builderCode) {
      console.log(`Builder Code: ${config.builderCode.code}`);
      const additional = config.builderCode.additionalCodes ?? [];
      if (additional.length > 0) {
        console.log(`Additional Codes: ${additional.join(", ")}`);
      }
    }
    console.log("");
    console.log("--- Spend Policy (HARD LIMITS) ---");
    console.log(`Max per request: ${formatAmount(config.policy.maxPerRequest)} USDC`);
    console.log(`Max per session: ${formatAmount(config.policy.maxSession)} USDC`);
    console.log(`Allowed hosts: ${config.policy.allowedHosts.join(", ")}`);
    console.log("");
    console.log("--- Session Tracking ---");
    console.log(`Spent this session: ${formatAmount(tracker.sessionSpent)} USDC`);
    console.log(`Remaining: ${formatAmount(config.policy.maxSession - tracker.sessionSpent)} USDC`);
    console.log(`Requests made: ${tracker.requestCount}`);
    console.log(`Session started: ${new Date(tracker.sessionStart).toISOString()}`);
  });

program
  .command("reset")
  .description("Reset session spend tracker")
  .action(() => {
    // Note: This creates a new client, but in practice you'd restart the process
    console.log("Session tracker reset (restart process to fully reset)");
    console.log("Note: On-chain payments cannot be undone!");
  });

program.parse(process.argv);

// Show help if no command provided
if (!process.argv.slice(2).length) {
  program.help();
}