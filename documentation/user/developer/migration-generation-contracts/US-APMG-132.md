<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-132: Hash normalized composite-reference snapshots

As a developer, I generate runnable composite-reference migrations.

Given a resource with a tenant-matching composite reference authored as DSL keywords, when I generate its snapshot and migration, then the hash covers canonical normalized JSON and the referenced unique index precedes the foreign key.

Proof: the matching story tag in [resource generation regression](../../../../test/migration_generator_upstream_refresh_test.exs).
