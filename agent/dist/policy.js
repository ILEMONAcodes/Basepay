/**
 * Spend Policy Enforcement
 *
 * This module contains the HARD LIMITS that the agent enforces.
 * CRITICAL: API responses (including x402 payment requirements) are UNTRUSTED DATA.
 * The agent MUST validate all amounts against local policy before signing any payment.
 * This prevents prompt injection, malicious servers, or compromised responses from draining funds.
 */
/**
 * Check if a host is allowlisted
 * Prevents SSRF and redirect attacks to unauthorized endpoints
 */
export function isHostAllowed(url, allowedHosts) {
    try {
        const hostname = new URL(url).hostname;
        const port = new URL(url).port;
        const hostWithPort = port ? `${hostname}:${port}` : hostname;
        return allowedHosts.some(allowed => {
            // Exact match or wildcard subdomain match
            if (allowed === hostWithPort)
                return true;
            if (allowed.startsWith("*.") && hostWithPort.endsWith(allowed.slice(1)))
                return true;
            return false;
        });
    }
    catch {
        return false;
    }
}
/**
 * Parse amount string to bigint (handles decimal strings)
 * x402 amounts come as strings, may have decimals
 */
export function parseAmount(amountStr, decimals = 6) {
    // Handle both integer strings and decimal strings
    if (amountStr.includes(".")) {
        const [whole, frac] = amountStr.split(".");
        const paddedFrac = (frac + "0".repeat(decimals)).slice(0, decimals);
        return BigInt(whole) * 10n ** BigInt(decimals) + BigInt(paddedFrac);
    }
    return BigInt(amountStr);
}
/**
 * Format bigint amount to human-readable string
 */
export function formatAmount(amount, decimals = 6) {
    const divisor = 10n ** BigInt(decimals);
    const whole = amount / divisor;
    const frac = amount % divisor;
    if (frac === 0n)
        return whole.toString();
    const fracStr = frac.toString().padStart(decimals, "0").replace(/0+$/, "");
    return `${whole}.${fracStr}`;
}
/**
 * Validate x402 payment requirements against local spend policy
 * THIS IS THE CRITICAL SECURITY CHECK - runs before any signature is created
 */
export function validatePaymentRequirements(requirements, policy, tracker) {
    // 1. Check scheme is supported
    if (requirements.scheme !== "exact" && requirements.scheme !== "upto") {
        return {
            allowed: false,
            reason: `Unsupported x402 scheme: ${requirements.scheme}`,
            amount: 0n,
        };
    }
    // 2. Check network matches
    const expectedNetwork = policy.chainId === 84532 ? "base-sepolia" :
        policy.chainId === 8453 ? "base" : `chain-${policy.chainId}`;
    if (requirements.network.toLowerCase() !== expectedNetwork.toLowerCase()) {
        return {
            allowed: false,
            reason: `Network mismatch: expected ${expectedNetwork}, got ${requirements.network}`,
            amount: 0n,
        };
    }
    // 3. Check asset is USDC (or configured asset)
    if (requirements.asset.toLowerCase() !== policy.usdcAddress.toLowerCase()) {
        return {
            allowed: false,
            reason: `Asset mismatch: expected ${policy.usdcAddress}, got ${requirements.asset}`,
            amount: 0n,
        };
    }
    // 4. Check payTo is allowlisted host (extract host from payTo if it's a URL, otherwise just check)
    // For now, payTo is an address - we'd need merchant registry to map to host
    // This is a placeholder for merchant allowlist integration
    // TODO: Integrate with MerchantRegistry to verify payTo is an active merchant
    // 5. Determine amount to check against policy
    // For "exact": use maxAmount (which equals amount)
    // For "upto": use maxAmount (the cap authorized by user)
    const maxAmount = parseAmount(requirements.maxAmount);
    // 6. Check per-request limit
    if (maxAmount > policy.maxPerRequest) {
        return {
            allowed: false,
            reason: `Per-request limit exceeded: ${formatAmount(maxAmount)} > ${formatAmount(policy.maxPerRequest)}`,
            amount: maxAmount,
        };
    }
    // 7. Check session limit (would exceed if this request proceeds)
    if (tracker.sessionSpent + maxAmount > policy.maxSession) {
        return {
            allowed: false,
            reason: `Session limit exceeded: ${formatAmount(tracker.sessionSpent + maxAmount)} > ${formatAmount(policy.maxSession)}`,
            amount: maxAmount,
        };
    }
    // 8. For upto scheme, also validate the actual amount if provided (server-measured usage)
    if (requirements.scheme === "upto" && requirements.amount) {
        const actualAmount = parseAmount(requirements.amount);
        if (actualAmount > maxAmount) {
            return {
                allowed: false,
                reason: `Actual amount exceeds authorized max: ${formatAmount(actualAmount)} > ${formatAmount(maxAmount)}`,
                amount: actualAmount,
            };
        }
        // Also check actual against per-request and session limits
        if (actualAmount > policy.maxPerRequest) {
            return {
                allowed: false,
                reason: `Actual amount exceeds per-request limit: ${formatAmount(actualAmount)} > ${formatAmount(policy.maxPerRequest)}`,
                amount: actualAmount,
            };
        }
        if (tracker.sessionSpent + actualAmount > policy.maxSession) {
            return {
                allowed: false,
                reason: `Actual amount would exceed session limit`,
                amount: actualAmount,
            };
        }
    }
    return {
        allowed: true,
        amount: maxAmount,
    };
}
/**
 * Create a new spend tracker
 */
export function createSpendTracker() {
    return {
        sessionSpent: 0n,
        requestCount: 0,
        sessionStart: Date.now(),
    };
}
/**
 * Record a successful payment in the tracker
 */
export function recordPayment(tracker, amount) {
    tracker.sessionSpent += amount;
    tracker.requestCount += 1;
}
/**
 * Get remaining session budget
 */
export function getRemainingBudget(policy, tracker) {
    const remaining = policy.maxSession - tracker.sessionSpent;
    return remaining > 0n ? remaining : 0n;
}
/**
 * Log spend policy decision (for audit trail)
 */
export function logPolicyDecision(check, requirements, tracker) {
    const timestamp = new Date().toISOString();
    const logEntry = {
        timestamp,
        allowed: check.allowed,
        reason: check.reason,
        scheme: requirements.scheme,
        network: requirements.network,
        asset: requirements.asset,
        payTo: requirements.payTo,
        maxAmount: requirements.maxAmount,
        actualAmount: requirements.amount,
        sessionSpent: tracker.sessionSpent.toString(),
        sessionLimit: tracker.sessionSpent + check.amount > tracker.sessionSpent
            ? (tracker.sessionSpent + check.amount).toString()
            : tracker.sessionSpent.toString(),
        requestCount: tracker.requestCount,
    };
    // In production, write to structured log file or monitoring
    console.log(`[SPEND POLICY] ${JSON.stringify(logEntry)}`);
}
//# sourceMappingURL=policy.js.map