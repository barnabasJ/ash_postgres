# SPDX-FileCopyrightText: 2026 ash_postgres contributors
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.DecoderStartupTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.Operation.Codec

  @moduletag :tmp_dir

  @tag story: "US-APMG-136"
  test "both public decoders own their structural keys in a fresh VM", %{tmp_dir: tmp_dir} do
    attribute = %{
      source: :decoder_value,
      type: :integer,
      references: nil,
      allow_nil?: true,
      generated?: false,
      primary_key?: false,
      default: "nil"
    }

    snapshot = %{
      attributes: [attribute],
      identities: [],
      custom_indexes: [],
      table: "decoder_startup",
      repo: AshPostgres.TestRepo,
      multitenancy: %{strategy: nil, attribute: nil, global: nil}
    }

    full_path = Path.join(tmp_dir, "full.json")
    delta_path = Path.join(tmp_dir, "delta.json")
    File.write!(full_path, Codec.encode_full_state(snapshot))

    File.write!(
      delta_path,
      Codec.encode_delta([
        %Operation.AddAttribute{table: snapshot.table, attribute: attribute}
      ])
    )

    assert_child("structural-full", full_path, tmp_dir)
    assert_child("structural-delta", delta_path, tmp_dir)
  end

  @tag story: "US-APMG-137"
  test "a fresh VM replays retained consumer history without its resource modules", %{
    tmp_dir: tmp_dir
  } do
    root = Path.join(tmp_dir, "snapshots")
    :ok = AshPostgres.Test.DeltaHistoryHelpers.copy_candidate_history(root)
    assert_child("history", root, tmp_dir)
  end

  @tag story: "US-APMG-138"
  test "unknown structural keys are rejected without interning in either public decoder", %{
    tmp_dir: tmp_dir
  } do
    assert_child("unknown-full", "unused", tmp_dir)
    assert_child("unknown-delta", "unused", tmp_dir)
  end

  defp assert_child(mode, input, tmp_dir) do
    script = Path.expand("test/support/snapshot_decoder_child.exs")

    paths =
      Mix.Project.build_path()
      |> Path.join("lib/*/ebin")
      |> Path.wildcard()
      |> Enum.flat_map(&["-pa", &1])

    args = ["--signal=TERM", "--kill-after=5s", "45s", System.find_executable("elixir")]
    args = args ++ paths ++ [script, mode, input]

    {output, status} =
      System.cmd(System.find_executable("timeout"), args,
        cd: tmp_dir,
        env: [{"ERL_FLAGS", "+S 1:1"}],
        stderr_to_stdout: true
      )

    assert status == 0, "#{mode}: #{output}"
    assert output == "PASS #{mode}\n"
  end
end
