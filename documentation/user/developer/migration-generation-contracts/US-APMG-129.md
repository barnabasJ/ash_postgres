<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-129: Preserve shared-table nullability for synthetic creates

As a developer, I use the migration generator contract.

Given two resource projections of one table with manual creates marked as synthetic, when I generate the shared table, then projection-specific required attributes remain nullable in the physical shared table.

Proof: [native async regression](../../../../test/migration_generator_upstream_refresh_test.exs),
with the matching story tag. This preserves upstream acceptance coverage in the
fork's isolated fixture layout.
