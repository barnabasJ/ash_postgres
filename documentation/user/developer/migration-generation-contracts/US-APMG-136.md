<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# US-APMG-136: Decode structural fields without resource preloading

Given full-state and delta snapshots written by the codec, when a fresh VM
decodes them through the public codec APIs before resource modules are loaded,
then the codec recognizes its own structural fields and preserves their values.

The child process proves the structural key was not already interned before
the call. The same contract applies to migration and squash entrypoints; callers
do not load an unrelated resource or index module to supply parser atoms.

Proof: the owning story tag in
[decoder startup regression](../../../../test/migration_generator/decoder_startup_test.exs).
