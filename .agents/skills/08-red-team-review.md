# Skill 08: Red-Team Review

When: after each contract is "done" and at project end. I run it in a FRESH session with no history:

"You are a hostile auditor. Read only src/ and tests. Find ways to steal funds, lock funds, or break invariants.
For each finding: severity, exploit steps, a failing Foundry test, suggested fix."

Builder agent then: reproduces each finding, fixes it, keeps the test, logs it in docs/AUDIT_NOTES.md.
Also run `forge coverage`, `slither .` if available, and fuzz at `--fuzz-runs 10000`.
Teach me each finding: root cause, why the AI-written code missed it, how I can spot it myself next time.
