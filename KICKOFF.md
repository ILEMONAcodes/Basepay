# How to start (about 10 minutes)

1. `mkdir basepay && cd basepay && git init`, then copy this whole kit into it (AGENTS.md, docs/, .agents/).
2. Open it in VS Code with your coding agent. Connect the Base docs MCP (https://docs.base.org/mcp).
   If your agent only reads `CLAUDE.md` or another filename, copy AGENTS.md to that name or tell it: "Read AGENTS.md first."
3. Add a `.gitignore` containing `.env`, `out/`, `cache/`, `node_modules/`.

## Prompt 1: Research (paste this first)
Read AGENTS.md, docs/PRD.md and every file in .agents/skills/. Do NOT write code yet.
Follow skill 01 and produce docs/RESEARCH.md from the current Base docs (start at https://docs.base.org/llms.txt).
Then explain in plain language what you found, flag anything that differs from the PRD, and wait for my approval.

## Prompt 2: Plan
Using the approved research, produce the build plan: slices S0-S16 with the Feature Ledger filled in
(contract/function and the test that will prove each feature), risks, and which skills load for each slice.
Explain it simply, then wait for approval.

## Prompt 3: Slice 0, environment
Do S0: check forge version, init the Foundry project, configure foundry.toml (fuzz runs, Base Sepolia RPC alias from docs),
add `.env.example`, and walk me through `cast wallet import`. Teach me what each tool does. Quiz me before S1.

## Prompt 4 onward: each slice
Start slice S<N>. Follow Teaching Mode: concept primer first, build in ~50-line chunks with WHY comments,
write the lesson file, update the ledger and BUILD_LOG, then quiz me one question at a time.

## Prompts you reuse any time
- "Explain `<function>` line by line. What could an attacker do to it? Quiz me with 3 questions."
- "Slower, with a simpler analogy."
- "Break it: show me a change that makes a test fail and explain why."
- "Teach-back: I'll explain this contract, correct me."
- "Show me the ledger and tell me what is still ⬜."
- Fresh session red team: use the prompt in .agents/skills/08-red-team-review.md.

## Slice map
S0 setup | S1 MerchantRegistry | S2 pay + request | S3 escrow auth/capture/void/expiry | S4 refunds | S5 splits
S6 batch payouts | S7 recurring | S8 soulbound receipt | S9-S11 watcher + reconciliation | S12-S14 x402 + buyer agent
S15 Builder Codes | S16 dashboards | S17 final red team + ledger review

## Pace (about 8 days)
Day 1 S0-S2 | Day 2 S3-S4 | Day 3 S5-S6 | Day 4 S7-S8 | Day 5 S9-S11 | Day 6 S12-S14 | Day 7 S15-S16 | Day 8 red team, fixes, README.
Never skip quizzes to save time; that is the point of this build.
