/**
 * Builder Codes Attribution Helper
 *
 * ERC-8021 data suffix for transaction attribution.
 * Appends Builder Code to transaction calldata so off-chain indexers
 * can attribute on-chain activity to this agent/app.
 *
 * References:
 * - https://docs.base.org/specifications/builder-codes/overview
 * - https://docs.base.org/specifications/builder-codes/for-app-developers
 * - https://eip.tools/eip/8021
 * - https://github.com/ox-org/ox/tree/main/src/erc8021
 */

import { Attribution } from "ox/erc8021";

/**
 * Builder Code configuration
 * Get your code from Base Dashboard > Settings > Project Settings > Builder Code
 * Format: "bc_xxxxxxxx" (e.g., "bc_b7k3p9da")
 */
export interface BuilderCodeConfig {
  /** Builder Code from Base Dashboard */
  code: string;
  /** Optional: additional codes (e.g., wallet's code) */
  additionalCodes?: string[];
}

/**
 * Generate ERC-8021 data suffix for transaction attribution
 *
 * The suffix format (read backwards from calldata end):
 * - 16-byte marker: 0x80218021802180218021802180218021
 * - 1-byte schema ID: 0x00 (comma-separated ASCII codes)
 * - 1-byte length: number of bytes in codes payload
 * - Codes payload: comma-separated ASCII (e.g., "bc_b7k3p9da")
 *
 * Example for "bc_b7k3p9da":
 * 0x62635f62376b33703964610b0080218021802180218021802180218021
 *                    ^^^^^^^^^^^^^^^^^^^^^^ ^^ ^^^^^^^^^^^^^^^^^
 *                    codes payload          len  16-byte marker
 *
 * @param config Builder code configuration
 * @returns Hex string data suffix ready for viem/wagmi dataSuffix parameter
 * @dev Gas cost: ~16 gas per non-zero byte (~200-300 gas total)
 * @dev Smart contracts ignore extra calldata - zero contract changes needed
 */
export function createBuilderCodeSuffix(config: BuilderCodeConfig): `0x${string}` {
  const codes = [config.code, ...(config.additionalCodes || [])];

  // Validate format (bc_ prefix + alphanumeric, variable length)
  for (const code of codes) {
    if (!/^bc_[a-z0-9]+$/i.test(code)) {
      throw new Error(`Invalid Builder Code format: ${code}. Expected: bc_ followed by alphanumeric`);
    }
  }

  return Attribution.toDataSuffix({ codes });
}

/**
 * Create a wallet client with Builder Code attribution (viem)
 * Usage:
 *   const wallet = await createWalletClientWithAttribution(account, chain, transport, { code: "bc_xxx" });
 *   await wallet.sendTransaction({ to: "...", value: 1n }); // auto-appends suffix
 *
 * @param account Wallet account
 * @param chain Viem chain
 * @param transport Viem transport
 * @param config Builder code config
 * @returns Wallet client with dataSuffix configured
 */
export async function createWalletClientWithAttribution(
  account: any,
  chain: any,
  transport: any,
  config: BuilderCodeConfig
): Promise<any> {
  const { createWalletClient, http } = await import("viem");

  const DATA_SUFFIX = createBuilderCodeSuffix(config);

  return createWalletClient({
    account,
    chain,
    transport: transport || http(),
    dataSuffix: DATA_SUFFIX,
  });
}

/**
 * Get the data suffix for manual use with wagmi/viem write calls
 * Usage with wagmi:
 *   writeContract({ ..., dataSuffix: getBuilderCodeSuffix({ code: "bc_xxx" }) })
 *
 * @param config Builder code config
 * @returns Hex data suffix
 */
export function getBuilderCodeSuffix(config: BuilderCodeConfig): `0x${string}` {
  return createBuilderCodeSuffix(config);
}

/**
 * Verify a transaction has the expected Builder Code
 * Use with viem public client to check tx.input
 *
 * @param txInput Transaction input data (calldata)
 * @param expectedCode Expected builder code
 * @returns True if code found in attribution suffix
 */
export function verifyAttribution(
  txInput: `0x${string}`,
  expectedCode: string
): boolean {
  try {
    const result = Attribution.fromData(txInput);
    return result?.codes?.includes(expectedCode) ?? false;
  } catch {
    return false;
  }
}

/**
 * Extract all Builder Codes from transaction calldata
 * @param txInput Transaction input data (calldata)
 * @returns Array of builder codes found, empty if none
 */
export function extractBuilderCodes(txInput: `0x${string}`): readonly string[] {
  try {
    const result = Attribution.fromData(txInput);
    return result?.codes ?? [];
  } catch {
    return [];
  }
}

/**
 * Default configuration for BasePay agent
 * Replace with your actual Builder Code from Base Dashboard
 */
export const DEFAULT_BASEPAY_BUILDER_CODE_CONFIG: BuilderCodeConfig = {
  code: "bc_basepay01", // REPLACE: Get from Base Dashboard > Settings > Project Settings > Builder Code
  additionalCodes: [],
};