<!--
SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# US-APMG-135: Read a delta chain as the graph it is

As a developer, I work on more than one branch at once.

Given two branches that each write a delta continuing the same earlier delta, when their files are merged into one chain, then the chain replays with both branches' changes, and the next delta links to the merged chain and hashes its whole replay.

A delta whose `previous_hash` is a link no earlier delta wrote is refused with the chain's error. Siblings whose operations conflict are refused with the conflict's error.

Proof: the matching story tag in [branch merge regression](../../../../test/migration_generator/branch_merge_test.exs).
