<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-131: Order foreign keys after their complete tenant key

As a developer, I generate runnable composite-reference migrations.

Given an added or altered tenant-matching composite foreign key, when I generate its operation ordering, then the exact referenced unique index and all source matching columns precede the constraint.

Proof: the matching story tag in [operation dependency regression](../../../../test/migration_generator/tenant_reference_order_test.exs).
