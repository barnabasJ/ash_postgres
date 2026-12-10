<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-134: Keep earlier delta chains loading, replaying and extending

As a developer, I keep delta files that an earlier generator wrote.

Given a chain of delta files whose hashes were written the old way, when the generator loads it, replays it and appends a new delta to it, then every earlier file loads and replays to the state it describes, the check mode stays clean, and no earlier file is rewritten.

The appended delta links to the chain's stored last link, in whatever form the earlier file wrote it, and hashes the full replayed history. A renamed or schema-moved table's history is read by its old identity from where it lies. Snapshots-only mode moves no file: its delta carries the planned digest, and the destination alone is not claimed to replay.

Proof: the matching story tag in [existing history regression](../../../../test/migration_generator/existing_history_test.exs).
