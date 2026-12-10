<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# Delta snapshot source preservation

This document covers the delta behavior preserved when the owned fork's main
history and the consuming application's required pin are reconciled. It adds
no snapshot format, recovery mode or multiple-root interpretation.

The checked package source is version 2.16.0 at
`42e7c31ee030074f7573dd7062b93815ad6387be`. The prior owned main is
`da4461e204d175dd28c8be411a4fdcb344822b83`. The reconciliation retains both
as parents. Source presence is not package-gate or consumer-deployment proof.

## Ownership and invariants

`AshPostgres.MigrationGenerator` owns resource comparison, operation ordering,
snapshot paths and writing. `AshPostgres.MigrationGenerator.Operation.Codec`
owns canonical full-state encoding and version-2 delta encoding/decoding.
`AshPostgres.MigrationGenerator.Reducer` owns replay and chain-aware append
metadata. `Operation.Helper` supplies the tenant-column match used by rendered
foreign keys; `OperationDeps` uses the same match for ordering requirements.

Full-state hashes cover canonical ordered JSON without its previous hash
field. A stored delta link is different: it is the `resulting_hash` actually
written by an earlier file. Readers preserve those stored identities rather
than recomputing old links. An appended delta's `previous_hash` uses the stored
last link. Its `resulting_hash` covers the state the entire history plus the
decoded newly written operations materializes to. Generator-only metadata
that the codec does not persist cannot enter this hash.

Files replay in sorted filename order. Parent validation applies only when
`previous_hash` is non-null and prior stored resulting hashes exist. Under
that condition, the parent may name any earlier written resulting hash, so
sibling branches can merge; an unknown parent fails. Null-link and hashless
history behavior is retained compatibility, not a new root-policy guarantee.
`CreateTable` refreshes metadata rather than rejecting a duplicate create;
conflicting `AddAttribute` operations still fail through the reducer.

For table renames and schema moves, the writer reads the old directory before
moving history. The same chain-aware append seam is used for ordinary changes
and drop-table opt-out. Full-state generation remains supported separately.

## Public call chains

The chains name owned public callables and elide private orchestration.

Both `Codec.decode_full_state/1` and `Codec.decode_delta/1` parse binary JSON
keys through `Jason.decode!/1` or `Jason.decode/1`, then normalize only the
codec's finite structural-key vocabulary. Structural atoms belong to the codec
and do not require resource loading. Reference `match_with` maps keep column
names binary until `decode_references/3` performs its existing semantic name
conversion. Unknown structural keys raise without interning. The historical
ignored delta placement key stays binary and ignored. Encoding, version and
hash formats are unchanged.

`Mix.Tasks.AshPostgres.MigrateSnapshots.run/1` reaches
`Codec.decode_full_state/1`; `Mix.Tasks.AshPostgres.SquashSnapshots.run/1`
reaches `Codec.decode_delta/1` and `Reducer.apply_op/2`. Their former index-
module preload workarounds are removed because the shared decoder now owns
its structural vocabulary. These tasks do not require retired consumer
resources to define a reference column's atom before reading history.

- Generate: `Mix.Tasks.AshPostgres.GenerateMigrations.run/1` resolves domains
  through `AshPostgres.Mix.Helpers.domains!/2`, then calls
  `AshPostgres.MigrationGenerator.generate/2`. Invalid `--snapshot-format`
  input raises before generation. The repo/option format selects the branches
  below. Check/dry-run/snapshots-only flags keep their existing write policy.
- Read existing delta state:
  `MigrationGenerator.get_existing_snapshot/2` →
  `Reducer.load_reduced_state/2` → `Reducer.load_chain/2` →
  `Codec.delta?/1` and `Codec.decode_delta/1` → `Reducer.apply_op/2`.
  History discovery/reads use `File.ls/1` and `File.read!/1`. No files means
  no existing state. A legacy full-state file in this branch raises
  `Reducer.LegacyFormatError`; an invalid parent or operation raises
  `Reducer.ConflictError`. A malformed delta raises the codec's explicit
  decode error. These failures are not empty successful histories.
- Append delta: `MigrationGenerator.generate/2` → `Reducer.load_chain/2`
  for the applicable current or old-directory identity →
  `Reducer.encode_appended_delta/4` → `Codec.encode_delta/2` →
  `Codec.decode_delta/1` → `Reducer.apply_op/2` →
  `Reducer.canonical_hash/1` → `Codec.sanitize_snapshot/1` →
  `Codec.full_state_hash/1`, then `Codec.encode_delta/2` with the resulting
  metadata. Canonical encoding uses `Jason.encode!/2`; hashing uses
  `:crypto.hash/2`. The generator's ordinary output branch uses
  `Mix.Generator.create_file/3`. The drop opt-out branch uses the same append
  API and writes through `File.write!/2`.
- Full-state generation: `MigrationGenerator.generate/2` →
  `Codec.encode_full_state/1` → `Codec.full_state_hash/1` →
  `Jason.encode!/2` / `:crypto.hash/2`; ordinary output uses
  `Mix.Generator.create_file/3`. Full-state reads use `Codec.decode_full_state/1` instead
  of the delta reducer.
- Composite tenant ordering: `MigrationGenerator.generate/2` →
  `OperationDeps.requires/1` / `OperationDeps.provides/1`; reference
  requirements use `Operation.Helper.reference_match_with/2`. Rendered
  reference matching uses `Operation.Helper.with_match/2` → that same
  `reference_match_with/2`. Thus the ordered columns include the tenant match
  that the migration actually renders. An unresolved dependency or operation
  cycle remains a generator failure; it is not bypassed for publication.

## Proof obligations

Preserve the existing canonical-hash, resulting-hash, branch-merge,
existing-history and tenant-reference regressions and their recorded history
fixtures. Preserve main's native async fixtures, reference/constraint SQL and
full/delta parity tests. Full package checks must run on the reconciled source;
any failure must be compared with the true owned-main publication target.

The consumer must separately adopt the published exact main commit and prove
its migration/snapshot checks and deployed source. A source tree or package
test receipt alone does not establish that adoption.

See [migration tasks](../topics/development/migrations-and-tasks.md) and the
[change report](./reports/2026-12-10-owned-main-reconciliation.md).
