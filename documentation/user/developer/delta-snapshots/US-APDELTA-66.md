# US-APDELTA-66 — Decoded array attribute types survive re-sanitization

As a developer, I need persisted delta snapshots to preserve migration semantics and reject inconsistent changes.

Given a replayed delta state whose array attribute types are already decoded, nested arrays included.
When the state is re-sanitized on the canonical-hash path, or a new delta is appended over it.
Then array types decode to themselves, stored JSON forms still decode to the same types, and the written `resulting_hash` is the digest of the state the chain replays to.

Owned by the case `an already-decoded array attribute type re-sanitizes to itself and digests stably` in `test/snapshot_delta_test.exs`.
