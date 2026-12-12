# US-APDELTA-66 — Codegen appends a delta over an array-carrying chain

As a developer, I need persisted delta snapshots to preserve migration semantics and reject inconsistent changes.

Given a delta chain whose table carries an array attribute.
When codegen appends a later delta to that chain, for example one that adds a plain attribute.
Then codegen writes the delta without crashing, the delta carries the new `AddAttribute`, and its `resulting_hash` is the digest of the state the whole chain replays to.

Owned by the case `appending a delta over an array-carrying chain writes the digest of its replay` in `test/delta_mode_structural_changes_test.exs`.
