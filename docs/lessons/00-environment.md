# Lesson 00: Environment Setup (S0)

## What We Built (3 lines)
1. Initialized a Foundry project (`forge init`) with standard layout: `src/`, `test/`, `script/`, `lib/forge-std`.
2. Configured `foundry.toml` with Base Sepolia RPC aliases (`base_sepolia`, `base_sepolia_sequencer`) and Basescan verification.
3. Created `.env.example` documenting all needed env vars (RPC, API key, USDC address) — **no real keys committed**.

---

## Code Tour: Key Files

### `foundry.toml`
```toml
[profile.default]
src = "src"
out = "out"
libs = ["lib"]
solc_version = "0.8.24"

[rpc_endpoints]
base_sepolia = "https://sepolia.base.org"
base_sepolia_sequencer = "https://sepolia-sequencer.base.org"

[etherscan]
base_sepolia = { url = "https://api-sepolia.basescan.org/api", key = "${ETHERSCAN_API_KEY}" }
```
- **`rpc_endpoints`**: Nicknames for RPC URLs. Use `--rpc-url base_sepolia` instead of pasting the full URL.
- **`sequencer` endpoint**: Specialized for transaction submission (lower latency). Use for `--broadcast`.
- **`etherscan`**: Enables `forge verify-contract` on Basescan. Key comes from env var.

### `.env.example`
```bash
BASE_SEPOLIA_RPC=https://sepolia.base.org
ETHERSCAN_API_KEY=
PRIVATE_KEY=        # NEVER fill this — use cast wallet import instead
USDC_ADDRESS=0x036CbD53842c5426634e7929541eC2318f3dCF7e
CHAIN_ID=84532
```
- **Why no `PRIVATE_KEY`?** `.env` files get committed by accident. Keystores stay encrypted in `~/.foundry/keystores/`.
- **`USDC_ADDRESS`**: Circle-native USDC on Base Sepolia (from docs).

---

## Glossary

| Term | Meaning |
|------|---------|
| **Foundry** | Rust-based Ethereum toolchain: `forge` (build/test), `cast` (chain CLI), `anvil` (local node), `chisel` (REPL) |
| **forge-std** | Standard library for testing (cheatcodes: `vm.prank`, `vm.deal`, `vm.warp`, `vm.expectRevert`, `vm.expectEmit`) |
| **Keystore** | Encrypted private key file (password-protected), stored outside the repo |
| **RPC alias** | Short name → full RPC URL mapping in `foundry.toml` |
| **Sequencer** | Base's transaction ordering service; dedicated endpoint for faster tx submission |
| **Basescan** | Block explorer for Base (API compatible with Etherscan) |

---

## Break It Exercise

**Change:** Edit `foundry.toml`, set `base_sepolia = "https://invalid.rpc.url"`, then run:
```bash
forge script script/Counter.s.sol --rpc-url base_sepolia
```

**Watch it fail:** `Error: RPC error: ...` — proves the alias is actually used.

**Fix:** Restore correct URL.

---

## Attack Thinking

| Threat | How Code Stops It |
|--------|-------------------|
| **Private key leaked via `.env`** | `.gitignore` excludes `.env`; `.env.example` has placeholder; keystore workflow taught |
| **Wrong network (mainnet)** | `foundry.toml` only has Sepolia aliases; no mainnet RPC configured |
| **Rate-limited public RPC** | Docs warn; `.env.example` suggests Alchemy/QuickNode for production use |
| **Unverified contracts** | Etherscan config ready; deploy script will verify automatically |

---

## Quiz Questions (answers at bottom)

### Q1: Conceptual
Why do we use `cast wallet import` (keystore) instead of putting a private key in `.env`?

### Q2: Code Reading
In `foundry.toml`, what is the difference between `base_sepolia` and `base_sepolia_sequencer` RPC endpoints? When would you use each?

### Q3: Security
You accidentally commit `.env` with a real private key to a public GitHub repo. What should you do immediately?

---

## Answers (hidden — scroll down)

<details>
<summary>Click to reveal answers</summary>

**A1:** Keystores are encrypted with a password and stored in `~/.foundry/keystores/` (outside the repo). `.env` files are easily committed by accident, exposing the key. Even if `.gitignore` excludes `.env`, a single `git add .` mistake leaks it. Keystores never enter the repo.

**A2:** `base_sepolia` = general RPC (reads, estimates, simulation). `base_sepolia_sequencer` = optimized for transaction submission (lower latency, higher throughput for writes). Use `--rpc-url base_sepolia` for `forge test`/`forge script` (simulation); use `--rpc-url base_sepolia_sequencer` for `--broadcast` deployments.

**A3:** **Immediately revoke/rotate the key.** On testnet: import a new keystore, fund it, update any allowlists. On mainnet: sweep funds to a new address ASAP, revoke approvals (revoke.cash), consider the address burned. Never reuse a compromised key.

</details>