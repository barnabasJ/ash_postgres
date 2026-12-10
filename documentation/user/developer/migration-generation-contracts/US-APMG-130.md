<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-130: Roll back a new deferrable reference

As a developer, I use the migration generator contract.

Given a newly generated deferrable foreign key, when I inspect its rollback migration, then the rollback does not alter a constraint that it already drops.

Proof: [native async regression](../../../../test/migration_generator_upstream_refresh_test.exs),
with the matching story tag. This preserves upstream acceptance coverage in the
fork's isolated fixture layout.
