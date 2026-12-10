<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-128: Restore columns before their custom indexes

As a developer, I use the migration generator contract.

Given a generated table whose column has a custom index, when I remove the column and index in the next resource version, then the rollback restores the column before recreating its index.

Proof: [native async regression](../../../../test/migration_generator_upstream_refresh_test.exs),
with the matching story tag. This preserves upstream acceptance coverage in the
fork's isolated fixture layout.
