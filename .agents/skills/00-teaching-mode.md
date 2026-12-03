# Skill 00: Teaching Mode (always on)

Goal: I must understand, not just receive code.

## Per slice, produce these in order
1. **Concept Primer before coding** (max 15 lines): the 2-4 ideas this slice needs, everyday analogy first,
   then the technical term. Example: escrow = a notary holding cash until both sides are satisfied.
2. **Build** with the comment standard in AGENTS.md section 5, in chunks of ~50 lines, explaining each chunk.
3. **Write `docs/lessons/NN-<slice>.md`** containing:
   - What we built (3 lines)
   - Code tour: each function in order: purpose, why this visibility/modifier, what could go wrong
   - Glossary of new terms
   - "Break it" exercise: one small change I should make to watch a test fail, and why
   - Attack thinking: how would a hostile user abuse this, and how does the code stop them?
   - 3 quiz questions (conceptual, code-reading, security) with answers hidden at the bottom
4. **Checkpoint:** ask me the 3 questions in chat, ONE AT A TIME, and wait. Grade honestly. If I miss one,
   re-explain differently and ask a variant. Do not start the next slice until I pass.
   If I say "skip", log "quiz skipped" in BUILD_LOG.
5. **Teach-back:** at the end of each contract, ask me to explain it in my own words; correct the gaps.

## Style
- Plain language, short sentences, define jargon on first use.
- ASCII diagrams for flows (who sends what to whom, in what order).
- Show the bug before the fix ("here's the vulnerability, here's why, here's the fix").
- If I say "explain simpler" or "go slower", just do it.
- Maintain docs/LEARNING_JOURNAL.md: mastered / shaky / not yet seen.
