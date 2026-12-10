<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-127: Hash the canonical snapshot contents

As a developer, I use the migration generator contract.

Given a resource with attributes and references, when I generate its full-state snapshots, then each stored hash equals the digest of the canonical encoded contents without the hash field.

Proof: [native async regression](../../../../test/migration_generator_upstream_refresh_test.exs),
with the matching story tag. This preserves upstream acceptance coverage in the
fork's isolated fixture layout.
