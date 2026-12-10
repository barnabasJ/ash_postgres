<!--
SPDX-FileCopyrightText: 2026 ash_postgres contributors

SPDX-License-Identifier: MIT
-->

# US-APMG-138: Reject unknown structural keys without interning

Given an unknown structural JSON key, when either public snapshot decoder
receives it, then decoding fails and the key has not become an atom.

A structural field is different from a valid reference-match column name. The
known structural-key vocabulary does not silently expand with modules loaded
elsewhere in the VM.

Proof: the owning story tag in
[decoder startup regression](../../../../test/migration_generator/decoder_startup_test.exs).
