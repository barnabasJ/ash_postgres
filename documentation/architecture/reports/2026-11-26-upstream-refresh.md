<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Upstream refresh and canonical snapshot hashes

Reason: the consuming application required the fork to include current upstream
before changing migration ordering. The prior pin was `da4461e2` (2.15.2).
The refresh rebases all 24 fork commits onto upstream
`19bc7ace3c65d0280e6a558d7166cf932455374c` (2.16.0 plus subsequent fixes).
Existing branches and remote refs remain intact.

The additive topic coverage explains canonical snapshot hashing and its public
call chain. Upstream hashes the normalized, ordered JSON without its hash field.
The fork had extracted that writer into `Operation.Codec`. The refresh applies
the upstream behavior there and uses the same digest for delta result metadata.
It preserves legacy reading, temporal state and the existing delta codec.

Source verification: inspected upstream commit `1b0c9b2b` for the hashing change
and upstream `19bc7ace` for the dependency fixes. The refreshed lock selects Ash
3.38.1, AshSQL 0.8.9 and DBConnection 2.10.3. Native fixtures preserve the four
upstream migration regressions added after the previous shared ancestor.

Verification: PostgreSQL target setting 16, four BEAM schedulers, at most four
ExUnit cases. The selected upstream migration, snapshot delta, delta security
and operation-dependency files pass: 110 tests, seed 614280, warnings treated as
errors. Formatting checks on all four touched Elixir files pass. These receipts
cover the selected scope, not the full PostgreSQL version matrix.

Author review checked the four migrated upstream scenarios and the canonical
writer against the upstream implementation. Independent review remains pending.
The separate tenant-composite migration ordering defect remains unfixed in this
refresh and will be re-evaluated on this base.
