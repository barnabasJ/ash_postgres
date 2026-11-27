# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.ResultingHashTest do
  use ExUnit.Case, async: true
  import AshPostgres.Test.DeltaHistoryHelpers
  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.Reducer
  alias AshPostgres.Test.DeltaHistory

  @moduletag :migration
  @moduletag :tmp_dir

  # The five shapes of the consumer chain whose written digests were found unequal to their replay
  # (r635's 6f), each under a name of this fork's own — see test/support/delta_history_resources.ex.
  @shapes ~w(digest_runs digest_steps digest_edges digest_environments digest_grants)

  setup %{tmp_dir: tmp_dir} do
    %{
      snapshot_path: Path.join(tmp_dir, "snapshots"),
      migration_path: Path.join(tmp_dir, "migrations")
    }
  end

  @tag story: "US-APMG-133"
  test "a first delta's resulting_hash is the digest of the state its own replay yields",
       context do
    # Writer: create_new_snapshot/5, lib/migration_generator/migration_generator.ex:1713 — its call of the seam.
    %{snapshot_path: snapshot_path} = context
    generate(DeltaHistory.Shapes.Domain, context)

    for table <- @shapes do
      assert [delta_file] = delta_files(snapshot_path, table),
             "#{table}: expected one first delta"

      delta = read_delta(delta_file)

      assert delta.previous_hash == nil, "#{table}: a table without history links to nothing"

      assert delta.resulting_hash ==
               digest_by_production_path(table_snapshot(table), generator_opts(snapshot_path)),
             "#{table}: the written resulting_hash is not the digest of the replayed state"
    end
  end

  @tag story: "US-APMG-133"
  test "a later delta links to the chain's stored last link and hashes the whole replayed chain",
       context do
    # Writer: create_new_snapshot/5, lib/migration_generator/migration_generator.ex:1713 — its call of the seam.
    %{snapshot_path: snapshot_path} = context

    generate(DeltaHistory.Chain.DomainV1, context)
    assert [first_file] = delta_files(snapshot_path, "history_runs")
    first = read_delta(first_file)

    generate(DeltaHistory.Chain.DomainV2, context)
    assert [^first_file, second_file] = delta_files(snapshot_path, "history_runs")
    second = read_delta(second_file)

    assert second.previous_hash == first.resulting_hash,
           "the second delta does not link to the first delta's stored resulting_hash"

    assert second.resulting_hash ==
             digest_by_production_path(
               table_snapshot("history_runs"),
               generator_opts(snapshot_path)
             )

    refute second.resulting_hash == first.resulting_hash
  end

  @tag story: "US-APMG-133"
  test "an opt-out-only delta on an existing table hashes the state that carries the opt-out",
       context do
    # Writer: record_drop_table_opt_out_delta/2,
    # lib/migration_generator/migration_generator.ex:3480 — the second writer, on chains that
    # already exist: the fixture's four-delta chain of history_runs and two-delta chain of
    # history_notes.
    %{snapshot_path: snapshot_path} = context
    copy_fixture("at-the-pin", snapshot_path)

    opts = generator_opts(snapshot_path)

    chains =
      Map.new([{"history_runs", 4}, {"history_notes", 2}], fn {table, file_count} ->
        files = delta_files(snapshot_path, table)
        assert length(files) == file_count, "#{table}: the fixture's chain"
        {table, %{files: files, bytes: Map.new(files, &{&1, File.read!(&1)})}}
      end)

    # Only history_tags keeps a resource; each drop prompt is answered "no".
    generate(DeltaHistory.Chain.TagsOnlyDomain, context, input: "n\nn\n")

    for {table, chain} <- chains do
      assert [opt_out_file] = delta_files(snapshot_path, table) -- chain.files,
             "#{table}: expected exactly one new delta, the opt-out"

      for {file, bytes} <- chain.bytes do
        assert File.read!(file) == bytes, "#{table}: an earlier file was rewritten"
      end

      opt_out = read_delta(opt_out_file)
      stored_link = chain.files |> List.last() |> read_delta() |> Map.fetch!(:resulting_hash)

      assert [%Operation.OptOutDropTable{table: ^table}] = opt_out.operations,
             "#{table}: the delta is opt-out-only"

      assert opt_out.previous_hash == stored_link,
             "#{table}: the opt-out delta does not link to the chain's stored last link"

      # The reduced state carries the opt-out: the digest is over that state, not the one before it.
      state = Reducer.load_reduced_state(table_snapshot(table), opts)
      assert state.drop_table_opted_out == true, "#{table}: the replay carries the opt-out"
      assert state.empty? == false

      assert opt_out.resulting_hash == digest_by_production_path(table_snapshot(table), opts),
             "#{table}: the opt-out delta's resulting_hash is not the digest of its replay"

      refute opt_out.resulting_hash == stored_link
    end
  end
end
