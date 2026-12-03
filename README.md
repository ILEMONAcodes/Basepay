# BasePay

A merchant payments platform on Base Sepolia. Shoppers pay in USDC, funds sit in escrow until delivery, the platform splits money among sellers, and a paid API charges per request via x402.

**Status:** Early development — S1 complete (MerchantRegistry), S2 in progress (PaymentEscrow)

---

## What Works

| Feature | Contract | Tests |
|---------|----------|-------|
| Merchant onboarding | `MerchantRegistry` | 26/26 passing |
| Merchant pause/unpause (admin) | `MerchantRegistry` | ✅ |
| Metadata updates | `MerchantRegistry` | ✅ |

---

## Quickstart

### Prerequisites
- [Foundry](https://book.getfoundry.sh/getting-started/installation) (forge, cast, anvil)
- Node.js 18+ (for frontend later)

### Install
```bash
git clone https://github.com/ILEMONAcodes/Basepay.git
cd Basepay
forge build
forge test
```

### Configure
```bash
cp .env.example .env
# Edit .env with your Alchemy/QuickNode RPC (optional but recommended)
```

### Testnet Wallet (Keystore — Never Put Keys in .env)
```bash
# Import your testnet private key into an encrypted keystore
cast wallet import deployer --interactive
# Enter password, then paste private key

# Verify
cast wallet list
cast wallet address deployer
```

### Fund Your Address
- **Test ETH:** [Coinbase Dev Platform Faucet](https://portal.cdp.coinbase.com/onchain-tools/faucet) (0.1 ETH/24h)
- **Test USDC:** [Circle Faucet](https://faucet.circle.com) → select **Base Sepolia**

---

## Project Structure

```
src/
  MerchantRegistry.sol      # Merchant onboarding + pause/unpause
  PaymentEscrow.sol         # (S2) Escrow: charge, authorize, capture, void, refund
  ReceiptToken.sol          # (S8) Soulbound purchase receipts
test/
  MerchantRegistry.t.sol    # 26 unit tests
script/
  Deploy.s.sol              # Deployment script (later)
docs/
  PRD.md                    # Product requirements
  FEATURES.md               # Feature ledger (P1-01..P1-14)
  PLAN.md                   # Build plan (S0–S16)
  RESEARCH.md               # Base Sepolia facts from docs
  BUILD_LOG.md              # Step-by-step narration
  LEARNING_JOURNAL.md       # Concepts mastered / shaky / not seen
  lessons/                  # Per-slice teaching artifacts
```

---

## Commands

```bash
# Build
forge build

# Test (all)
forge test -vv

# Test specific contract
forge test --match-contract MerchantRegistryTest -vv

# Format
forge fmt

# Gas snapshot
forge snapshot

# Local node
anvil

# Deploy to Base Sepolia (later)
forge script script/Deploy.s.sol --rpc-url base_sepolia --account deployer --broadcast
```

---

## Network: Base Sepolia

| Property | Value |
|----------|-------|
| Chain ID | 84532 |
| RPC | `https://sepolia.base.org` |
| Sequencer | `https://sepolia-sequencer.base.org` |
| Explorer | https://sepolia.basescan.org |
| USDC | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` (Circle native) |

---

## Security

- **Testnet only** — never mainnet without audit
- **Keystores only** — `cast wallet import`, never `.env` private keys
- **OpenZeppelin** — Ownable, SafeERC20, ReentrancyGuard
- **Custom errors** — cheaper, testable
- **Checks-effects-interactions** — state changes before external calls
- **Fuzz testing** — 10k runs on invariant tests

---

## Roadmap (P1-01..P1-14)

| Slice | Feature | Status |
|-------|---------|--------|
| S0 | Environment setup | ✅ |
| S1 | MerchantRegistry | ✅ |
| S2 | PaymentEscrow.charge (ERC-3009) | 🔄 |
| S3 | Authorize/capture/void/expiry | ⬜ |
| S4 | Refunds within window | ⬜ |
| S5 | Marketplace splits (exact bps) | ⬜ |
| S6 | Batch payouts | ⬜ |
| S7 | Recurring (spend permissions) | ⬜ |
| S8 | Soulbound receipts | ⬜ |
| S9–S11 | Event watcher + reconciliation | ⬜ |
| S12–S14 | x402 API + buyer agent | ⬜ |
| S15 | Builder Codes | ⬜ |
| S16 | Next.js + wagmi dashboards | ⬜ |
| S17 | Red team + audit prep | ⬜ |

---

## License

MIT — see [LICENSE](LICENSE) (to be added)