<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# US-APMG-137: Replay retained consumer history in a fresh VM

Given the retained consumer delta-history fixture and none of that consumer's
resource modules, when a fresh VM calls the public reducer, then the history
replays with its attributes and composite-reference column matches intact.

The child proves the consumer column name was not interned before the call.
The decoder preserves dynamic reference-match keys as names until the existing
semantic reference conversion. Fixture bytes and hash/chain semantics remain
unchanged.

Proof: the owning story tag in
[decoder startup regression](../../../../test/migration_generator/decoder_startup_test.exs).
