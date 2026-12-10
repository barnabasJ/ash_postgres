<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-133: Hash a new delta over the chain it continues

As a developer, I generate migrations and snapshots in the delta format.

Given a table with or without earlier deltas, when the generator writes a new delta for it, whether from `create_new_snapshot/5` or from `record_drop_table_opt_out_delta/2`, then the delta's `resulting_hash` is the digest of the state its whole chain replays to, and its `previous_hash` is the chain's stored last link.

This holds for a first delta, for a later one, and for an opt-out-only delta on an existing table, whose digest covers the state carrying `drop_table_opted_out`.

Proof: the matching story tag in [resulting hash regression](../../../../test/migration_generator/resulting_hash_test.exs).
