<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# Owned-main source reconciliation coverage

Reason: the consuming application uses delta snapshots and requires the built
fork source to be published on the owned GitHub main branch. Older owned main
does not contain all required canonical hash, tenant-reference, append-chain
and sibling-branch fixes.

Additive change: added
[Delta snapshot source preservation](../delta-snapshot-publication.md), with
ownership, hash/link distinctions, success/failure public call chains and
verification/adoption obligations. Linked it from the migration task topic.
No unrelated design text or historical report was rewritten.

Source verification: package version 2.16.0 at
`42e7c31ee030074f7573dd7062b93815ad6387be`, compared with owned main
`da4461e204d175dd28c8be411a4fdcb344822b83`. The seven known merge conflicts
were resolved to preserve the required source. Before these additive docs,
the complete resolved tree equals the required pin, including the native
async/constraint/parity fixture content also present on main. The two-parent
candidate preserves both histories. No test, build or deployment ran during
source preparation.

Historical upstream `e27639129513ba03b3b162f1bbcd96f045750de9` is an ancestor
of both parents. This is ancestry proof only. It does not complete the older
maintenance acceptance or adopt today's upstream. Future upstream drift remains
separate work under the existing maintenance owners.

Author source review checked the exact effective library diff, automatic
merges, canonical writer/reducer and tenant match/order contract. Independent
exact-candidate review and package/consumer verification remain required.
