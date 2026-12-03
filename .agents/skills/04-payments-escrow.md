# Skill 04: Payments & Escrow Design (P1-01..07, P1-12)

## State machine (draw in ASCII before coding)
NONE -> AUTHORIZED -> CAPTURED (partial allowed) -> SETTLED
        AUTHORIZED -> VOIDED (merchant) or EXPIRED (buyer reclaims)
        CAPTURED  -> REFUNDED (within refund window, partial/full)
Illegal transitions revert and are tested.

## Concepts to teach
- Authorize (lock) vs capture (release) vs void (unlock) vs expiry/reclaim.
- Partial capture: capture <= authorized; remainder returns to buyer.
- Refund window: timestamp bound; define where refund money comes from; document.
- Splits: platform fee in bps + seller shares in bps; last recipient gets the remainder so total == input exactly.
- Batch payouts: bounded loop, one bad recipient cannot block the rest.
- Recurring: use the docs-recommended spend-permission mechanism (research first); enforce max per period.
- Soulbound receipt (P1-12): non-transferable token minted on capture; transfers revert; unit + fuzz tests.
- Every payment has unique `paymentId` (bytes32) and an `orderRef` memo for off-chain matching.

## Slices
S1 MerchantRegistry (P1-01) -> S2 simple pay + payment request (P1-02) -> S3 auth/capture/void/expiry (P1-03)
-> S4 refunds (P1-04) -> S5 splits (P1-05) -> S6 batch payouts (P1-06) -> S7 recurring (P1-07) -> S8 receipt (P1-12)
