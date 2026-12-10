# SPDX-FileCopyrightText: 2026 ash_postgres contributors
#
# SPDX-License-Identifier: MIT

[mode, input] = System.argv()

# Resolve at runtime so the script compiler does not load the decoder to check
# remote calls before the absent-name assertion observes the fresh VM.
codec = Module.concat(["AshPostgres", "MigrationGenerator", "Operation", "Codec"])
reducer = Module.concat(["AshPostgres", "MigrationGenerator", "Reducer"])
generator = Module.concat(["AshPostgres", "MigrationGenerator"])

absent = fn name ->
  try do
    :erlang.binary_to_existing_atom(name, :utf8)
    raise "name already interned before the public call: #{name}"
  rescue
    ArgumentError -> :ok
  end
end

case mode do
  "structural-" <> format ->
    absent.("allow_nil?")
    json = File.read!(input)

    attribute =
      case format do
        "full" ->
          codec.decode_full_state(json).attributes |> hd()

        "delta" ->
          codec.decode_delta(json).operations |> hd() |> Map.fetch!(:attribute)
      end

    true = Map.fetch!(attribute, String.to_existing_atom("allow_nil?"))

  "history" ->
    absent.("run_id")

    snapshot = %{
      table: "workflow_execution_steps",
      schema: nil,
      repo: AshPostgres.TestRepo,
      multitenancy: %{strategy: nil, attribute: nil, global: nil}
    }

    opts = struct!(generator, snapshot_path: input, snapshot_format: :delta, dev: false)
    state = reducer.load_reduced_state(snapshot, opts)
    column = String.to_existing_atom("run_id")
    true = Enum.any?(state.attributes, &(&1.source == column))

    true =
      Enum.any?(state.attributes, fn attribute ->
        reference = Map.get(attribute, :references)
        is_map(reference) and Map.get(reference, :match_with, %{})[column] == column
      end)

  "unknown-" <> format ->
    unknown =
      "unsupported_snapshot_structure_" <> Integer.to_string(System.unique_integer([:positive]))

    absent.(unknown)
    json = Jason.encode!(%{"version" => 2, "operations" => [], unknown => true})

    rejected =
      try do
        case format do
          "full" -> codec.decode_full_state(json)
          "delta" -> codec.decode_delta(json)
        end

        false
      rescue
        ArgumentError -> true
      end

    true = rejected
    absent.(unknown)
end

IO.puts("PASS #{mode}")
