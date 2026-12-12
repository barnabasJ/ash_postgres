# US-APDELTA-67 — Decoded array attribute types survive re-sanitization

As a developer, I need persisted delta snapshots to preserve migration semantics and reject inconsistent changes.

Given a replayed delta state whose array attribute types are already decoded, nested arrays included.
When the state is re-sanitized on the canonical-hash path.
Then array types decode to themselves, stored JSON forms still decode to the same types, and repeated sanitization leaves the digest unchanged.

Owned by the case `an already-decoded array attribute type re-sanitizes to itself and digests stably` in `test/snapshot_delta_test.exs`.
