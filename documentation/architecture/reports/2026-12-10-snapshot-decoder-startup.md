<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# Snapshot decoder startup contract

Reason: isolated PostgreSQL 16 verification exposed a retained-history failure
at recursive JSON-key atom conversion. The original focused scope passed
140/141 tests. The identical five-file public-API probe failed at the same
consumer column on true owned main `da4461e204d175dd28c8be411a4fdcb344822b83`
and the reconciliation candidate. This is a shared decoder defect rather than
a new graph/hash algorithm defect. Root adjudicated a source fix; atom
preloading and fixture alteration were rejected.

Additive architecture coverage explains the shared finite structural-key
boundary in [Delta snapshot source preservation](../delta-snapshot-publication.md)
and traces both public decoders and migration/squash callers. The implementation
keeps dynamic reference-match names until the existing semantic conversion,
rejects unknown structural keys without interning, and removes the two
superseded CustomIndex preload workarounds. No encoder, wire version, hash
format or dependency changes are part of this fix.

The vocabulary was checked against the current codec's operation encoding and
decoding, generator snapshot fields, CustomIndex/Statement fields, legacy
reference aliases and committed full-state/delta fixtures at package 2.16.0.
Extension-manifest keys are separate from snapshot structures. This is not a
general JSON parser or an atomization fallback.

New fresh-VM regressions failed before the production change: one passed and
two failed, including the actual retained consumer path and full-state
structural startup. They prove absent names before the public call and do not
load consumer resources. The original failure/control receipts remain with
the owning implementation job. The focused scope then passed all 144 tests,
including the original 141-case scope and three new owning regressions. The
child resolves its modules at runtime so compiler export checks cannot load
the codec before its absent-name assertion. Full matrix and independent
exact-delta review remain pending at authoring time.

Valid package-local Credo analysis exposed 46 undocumented internal fixture
modules and one chained filter in required pin-added helpers; true owned main
passed the same configured check. The fixture modules now declare their
internal documentation status and the equivalent filter uses one pass. No
resource DSL, fixture bytes, gate configuration or assertion was weakened.

PostgreSQL 18 then exposed a separate test-helper classification defect.
`ExistingHistoryTest.normalized_plan/2` treated extension manifests as delta
snapshots. True main also rejects that non-versioned payload through the public
delta decoder. The helper now compares extension metadata as decoded JSON.
Its regression verifies the metadata contents and detects version changes.
The affected PostgreSQL 18 history scope passed all 14 tests. No extension
keys were added to the snapshot codec.

Upstream REUSE 6.3.0 found 45 missing licensing obligations in required pin-added
files. Ten Markdown files now carry the existing project's SPDX header. Thirty-five
JSON fixtures use license sidecars, with their contents preserved byte for byte.
The unchanged true-main control reports 236 separate pre-existing obligations.
Those remain open debt; this report does not claim a green whole-project REUSE
gate or waive the configured check.
