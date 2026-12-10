# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.ExistingHistoryTest do
  use ExUnit.Case, async: true
  import AshPostgres.Test.DeltaHistoryHelpers
  alias AshPostgres.MigrationGenerator
  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.Operation.Codec
  alias AshPostgres.MigrationGenerator.Reducer
  alias AshPostgres.Test.DeltaHistory

  @moduletag :migration
  @moduletag :tmp_dir

  # The fixture "at-the-pin" was written by the generator AT 4aaffb5c6306, with lib/ untouched: every
  # resulting_hash in it is the hash of the in-memory snapshot as the pin's writer computed it
  # (migration_generator.ex:1694 there), and no delta links to the one before it.
  @at_the_pin %{
    "history_runs" => %{
      files: 4,
      sources: ["id", "title", "archived"],
      identities: ["unique_title"]
    },
    "history_tags" => %{files: 1, sources: ["id", "name"], identities: []},
    "history_notes" => %{files: 2, sources: ["id", "text"], identities: []}
  }

  # The consumer's committed history, as byte-identical copies of the committed files: the eight
  # r635's 6f named, and the ninth beside them (workflow_execution_steps' fifth, generated in r635).
  @candidate %{
    "env_environments" => 1,
    "workflow_checkout_grants" => 1,
    "workflow_execution_steps" => 5,
    "workflow_executions" => 1,
    "workflow_phase_edges" => 1
  }

  # A renamed or schema-moved table's history still lies in the OLD table's directory when its new
  # delta is encoded (migration_generator.ex:659 at the pin, 666 now); the pipeline moves it
  # afterwards, and not at all under check, dry-run or snapshots-only (migration_generator.ex:3817).
  @by_old_identity %{
    rename: %{
      family: "at-the-pin-rename",
      old_table: "history_rename_old",
      old_schema: nil,
      new_table: "history_rename_new",
      new_schema: nil,
      domain: DeltaHistory.Rename.DomainV2,
      operation: Operation.RenameTable,
      added_attribute: "subject"
    },
    move: %{
      family: "at-the-pin-move",
      old_table: "history_move_messages",
      old_schema: nil,
      new_table: "history_move_messages",
      new_schema: "digest_moved",
      domain: DeltaHistory.Move.DomainV2,
      operation: Operation.MoveTableSchema,
      added_attribute: "read_at"
    }
  }

  # Check mode is its own case: `yes?/2` answers "no" there to every question without asking it
  # (migration_generator.ex:1464), so no rename or schema move is ever confirmed under check.

  setup %{tmp_dir: tmp_dir} do
    %{
      snapshot_path: Path.join(tmp_dir, "snapshots"),
      migration_path: Path.join(tmp_dir, "migrations")
    }
  end

  @tag story: "US-APMG-134"
  test "chains written the old way load, replay to the state they describe and pass the check mode",
       context do
    %{snapshot_path: snapshot_path} = context
    copy_fixture("at-the-pin", snapshot_path)

    opts = generator_opts(snapshot_path)
    before = tree_bytes(snapshot_path)

    for {table, described} <- @at_the_pin do
      files = delta_files(snapshot_path, table)
      assert length(files) == described.files, "#{table}: the chain's length"

      chain_digest = digest_by_production_path(table_snapshot(table), opts)

      for file <- files do
        delta = read_delta(file)
        assert delta.previous_hash == nil, "#{table}: an old-form delta links to nothing"

        refute delta.resulting_hash == chain_digest,
               "#{table}: the fixture file is not old-form, so this proves no tolerance"
      end

      state = Reducer.load_reduced_state(table_snapshot(table), opts)
      assert Enum.map(state.attributes, &to_string(&1.source)) == described.sources
      assert Enum.map(state.identities, &to_string(&1.name)) == described.identities
      assert state.drop_table_opted_out == false
    end

    # The generator's check mode, over the resource versions that wrote the last deltas.
    assert_check_clean(DeltaHistory.Chain.DomainV4, context)
    assert tree_bytes(snapshot_path) == before, "the check mode wrote something"
    assert migration_files(context.migration_path) == []
  end

  @tag story: "US-APMG-134"
  test "a new delta on top of old-form chains links to the stored last link, hashes the whole replay and rewrites nothing",
       context do
    %{snapshot_path: snapshot_path} = context
    copy_fixture("at-the-pin", snapshot_path)

    opts = generator_opts(snapshot_path)
    before = tree_bytes(snapshot_path)

    chains =
      Map.new(~w(history_runs history_tags history_notes), fn table ->
        {table, delta_files(snapshot_path, table)}
      end)

    # The subsequent append, by the real generator: every table gains an attribute.
    generate(DeltaHistory.Chain.DomainV5, context)

    appended_sources = %{
      "history_runs" => ["id", "title", "archived", "note"],
      "history_tags" => ["id", "name", "color"],
      "history_notes" => ["id", "text", "author"]
    }

    for {table, earlier} <- chains do
      assert [appended_file] = delta_files(snapshot_path, table) -- earlier,
             "#{table}: expected exactly one appended delta"

      appended = read_delta(appended_file)
      stored_link = earlier |> List.last() |> read_delta() |> Map.fetch!(:resulting_hash)

      assert appended.previous_hash == stored_link,
             "#{table}: the appended delta does not link to the chain's stored last link"

      assert appended.resulting_hash == digest_by_production_path(table_snapshot(table), opts),
             "#{table}: the appended delta's resulting_hash is not the digest of the whole replay"

      refute appended.resulting_hash == stored_link

      state = Reducer.load_reduced_state(table_snapshot(table), opts)
      assert Enum.map(state.attributes, &to_string(&1.source)) == appended_sources[table]
    end

    # No earlier file was rewritten: every file the fixture held is byte for byte as it was.
    after_tree = tree_bytes(snapshot_path)

    for {path, bytes} <- before do
      assert Map.fetch!(after_tree, path) == bytes, "#{path}: an earlier file was rewritten"
    end

    # The check stays clean after the append.
    assert_check_clean(DeltaHistory.Chain.DomainV5, context)
    assert tree_bytes(snapshot_path) == after_tree, "the check mode wrote something"
  end

  # Write and dry-run: the modes that confirm the move and in which the new delta continues the old
  # history — write lands it, dry-run prints it.
  for kind <- Map.keys(@by_old_identity), mode <- [:write, :dry_run] do
    @tag story: "US-APMG-134"
    test "a #{kind} table's new delta links to the old history and hashes the full replay — #{mode} mode",
         context do
      assert_delta_continues_old_history(context, unquote(kind), unquote(mode))
    end
  end

  # Snapshots-only writes the new delta into the destination and moves nothing, so the history that
  # delta continues stays in the old directory: this case proves the PLANNED digest and nothing about
  # the destination replaying alone (see assert_delta_continues_old_history/3, its snapshots-only branch).
  for kind <- Map.keys(@by_old_identity) do
    @tag story: "US-APMG-134"
    test "a #{kind} table's new delta in snapshots-only mode carries the digest planned over the full history — and the old history is not moved",
         context do
      assert_delta_continues_old_history(context, unquote(kind), :snapshots_only)
    end
  end

  for kind <- Map.keys(@by_old_identity) do
    @tag story: "US-APMG-134"
    test "a #{kind} table in check mode: nothing is asked, nothing moves, the pending delta is its whole history",
         context do
      assert_check_mode_leaves_history_where_it_lies(context, unquote(kind))
    end
  end

  @tag story: "US-APMG-134"
  test "the consumer's committed history loads and replays in order, to the state its operations describe",
       %{snapshot_path: snapshot_path} do
    copy_candidate_history(snapshot_path)
    opts = generator_opts(snapshot_path)

    for {table, file_count} <- @candidate do
      files = delta_files(snapshot_path, table)
      assert length(files) == file_count, "#{table}: the committed chain's length"

      # An independent reading of what the files say, sharing nothing with the reducer's replay.
      assert {sources, identities, custom_indexes, opted_out} = described_by(files)

      state = Reducer.load_reduced_state(table_snapshot(table), opts)
      replayed_sources = Enum.map(state.attributes, &to_string(&1.source))
      replayed_identities = Enum.map(state.identities, &to_string(&1.name))
      replayed_indexes = Enum.map(state.custom_indexes, &to_string(Map.get(&1, :name)))

      assert replayed_sources == sources,
             "#{table}: the replayed attributes #{inspect(replayed_sources)} against the operations' #{inspect(sources)}"

      assert replayed_identities == identities,
             "#{table}: the replayed identities #{inspect(replayed_identities)} against the operations' #{inspect(identities)}"

      assert replayed_indexes == custom_indexes,
             "#{table}: the replayed custom indexes #{inspect(replayed_indexes)} against the operations' #{inspect(custom_indexes)}"

      assert state.drop_table_opted_out == opted_out, "#{table}: the replayed opt-out"

      for file <- files do
        assert read_delta(file).previous_hash == nil,
               "#{table}: no committed delta links to another"
      end

      stored_link = files |> List.last() |> read_delta() |> Map.fetch!(:resulting_hash)

      refute stored_link == digest_by_production_path(table_snapshot(table), opts),
             "#{table}: the committed history is old-form"
    end
  end

  @tag story: "US-APMG-134"
  test "the consumer's longest chain takes an opt-out-only delta by the production codec and reducer",
       %{snapshot_path: snapshot_path} do
    table = "workflow_execution_steps"
    copy_candidate_history(snapshot_path)
    opts = generator_opts(snapshot_path)

    committed = delta_files(snapshot_path, table)
    assert length(committed) == 5, "the committed chain's length"
    committed_bytes = Map.new(committed, &{&1, File.read!(&1)})
    last_committed = List.last(committed)
    stored_link = last_committed |> read_delta() |> Map.fetch!(:resulting_hash)

    snapshot = table_snapshot(table)

    # The chain as the production load reads it: its state and its stored last link.
    {state, link} = Reducer.load_chain(snapshot, opts)
    assert link == stored_link, "the stored last link is the last committed file's own value"

    # What record_drop_table_opt_out_delta/2 (migration_generator.ex:3480) writes once a table's
    # resource is gone and its drop is declined — an opt-out-only delta, through the one seam. The
    # consumer's resources are not this fork's, so the writer's seam is called as the writer calls it.
    operation = %Operation.OptOutDropTable{
      table: table,
      schema: nil,
      multitenancy: no_multitenancy()
    }

    binary =
      Reducer.encode_appended_delta({state, link}, snapshot, [operation], %{migration: nil})

    appended =
      Path.join(Path.dirname(last_committed), next_snapshot_name(last_committed))

    refute File.exists?(appended)
    File.write!(appended, binary)

    delta = read_delta(appended)
    assert [%Operation.OptOutDropTable{table: ^table}] = delta.operations

    assert delta.previous_hash == stored_link,
           "the opt-out delta does not link to the chain's stored last link"

    assert delta.resulting_hash == digest_by_production_path(snapshot, opts),
           "the opt-out delta's resulting_hash is not the digest of the whole replay"

    refute delta.resulting_hash == stored_link

    state = Reducer.load_reduced_state(snapshot, opts)
    assert state.drop_table_opted_out == true

    for {file, bytes} <- committed_bytes do
      assert File.read!(file) == bytes, "#{file}: a committed file was rewritten"
    end

    assert [^appended] = delta_files(snapshot_path, table) -- committed
  end

  @tag story: "US-APMG-134"
  test "an old-form opt-out delta on an existing chain loads, replays, and prompts for nothing",
       context do
    %{snapshot_path: snapshot_path} = context
    copy_fixture("at-the-pin-opt-out", snapshot_path)

    opts = generator_opts(snapshot_path)
    before = tree_bytes(snapshot_path)

    for table <- ~w(history_runs history_notes) do
      files = delta_files(snapshot_path, table)
      assert length(files) == 2, "#{table}: a first delta, then the opt-out"
      assert [%Operation.OptOutDropTable{}] = read_delta(List.last(files)).operations

      state = Reducer.load_reduced_state(table_snapshot(table), opts)
      assert state.drop_table_opted_out == true, "#{table}: the replay carries the opt-out"

      stored_link = List.last(files) |> read_delta() |> Map.fetch!(:resulting_hash)
      refute stored_link == digest_by_production_path(table_snapshot(table), opts)
    end

    # Both opted-out tables are orphans again. With no answer given, a prompt would read as "no" and
    # write another opt-out. The contract is about the table deltas: every one byte for byte as it
    # was, none appended, and no migration. Extension manifests are not deltas and are left out of
    # that comparison: in receipt 38 the only files such a generation wrote were two of them —
    # bookkeeping, and nothing of a delta's business.
    deltas_before =
      snapshot_path
      |> all_delta_files()
      |> Map.new(&{Path.relative_to(&1, snapshot_path), File.read!(&1)})

    generate(DeltaHistory.Chain.TagsOnlyDomain, context, input: "")

    assert Enum.sort(Map.keys(deltas_before)) ==
             Enum.sort(
               Enum.map(all_delta_files(snapshot_path), &Path.relative_to(&1, snapshot_path))
             ),
           "a delta was appended to an opted-out chain"

    for {relative, bytes} <- deltas_before do
      assert File.read!(Path.join(snapshot_path, relative)) == bytes,
             "#{relative}: a table delta was rewritten"
    end

    assert migration_files(context.migration_path) == [], "a migration was written"

    assert_only_extension_manifests_differ(snapshot_path, before)
  end

  # A rename or a schema move that IS confirmed. The new delta's digest is taken over the FULL
  # history: the old chain read from the old directory by its old identity, then the new delta's
  # operations — by the production codec and reducer, composed here from the public functions.
  defp assert_delta_continues_old_history(context, kind, mode) do
    %{snapshot_path: snapshot_path, migration_path: migration_path} = context
    spec = Map.fetch!(@by_old_identity, kind)
    copy_fixture(spec.family, snapshot_path)

    opts = generator_opts(snapshot_path)
    [old_file] = delta_files(snapshot_path, spec.old_table)
    old_directory = Path.dirname(old_file)
    old_bytes = tree_bytes(old_directory)

    old_state =
      Reducer.load_reduced_state(table_snapshot(spec.old_table, spec.old_schema), opts)

    assert old_state != nil, "the old chain replays to a state"
    stored_link = old_file |> read_delta() |> Map.fetch!(:resulting_hash)
    refute stored_link == digest_of(old_state), "the old chain is old-form"

    {printed, binary} = new_delta_as_produced(spec, context, mode)
    assert printed =~ "[Yn]", "#{mode} mode asked whether to #{kind} the table"

    delta = Codec.decode_delta(binary)
    assert [operation | _] = delta.operations
    assert operation.__struct__ == spec.operation
    assert operation.table == spec.new_table
    assert Map.get(operation, :old_table, spec.old_table) == spec.old_table
    assert Map.get(operation, :old_schema, spec.old_schema) == spec.old_schema
    assert Map.get(operation, :new_schema, spec.new_schema) == spec.new_schema

    # The link is the chain's stored last link, in whatever form the old file wrote it.
    assert delta.previous_hash == stored_link,
           "the new delta does not link to the old chain's stored last link"

    # The digest is of the whole replayed history.
    expected =
      old_state
      |> replay(delta.operations, table_snapshot(spec.new_table, spec.new_schema))
      |> digest_of()

    assert delta.resulting_hash == expected,
           "the new delta's resulting_hash is not the digest of the full replayed history"

    refute delta.resulting_hash == stored_link

    case mode do
      :write ->
        # The pipeline moved the history after encoding the delta: the old directory is gone,
        # nothing is duplicated or left behind, and the reader replays the whole chain where the
        # table now lives.
        refute File.dir?(old_directory), "the old directory was left behind"

        [moved, appended] =
          delta_files_in_identity(snapshot_path, spec.new_table, spec.new_schema)

        assert File.read!(moved) == Map.fetch!(old_bytes, Path.basename(old_file))
        assert File.read!(appended) == binary

        assert delta.resulting_hash ==
                 digest_by_production_path(
                   table_snapshot(spec.new_table, spec.new_schema),
                   opts
                 ),
               "the reader's digest of the moved chain differs from the written one"

        state =
          Reducer.load_reduced_state(table_snapshot(spec.new_table, spec.new_schema), opts)

        assert state.table == spec.new_table
        assert state.schema == spec.new_schema
        assert spec.added_attribute in Enum.map(state.attributes, &to_string(&1.source))
        assert [_ | _] = migration_files(migration_path)

        assert delta_files_in_identity(snapshot_path, spec.old_table, spec.old_schema) == [],
               "the old identity's directory still holds a delta after the move"

      _ ->
        # Nothing moved: dry-run and snapshots-only read the old directory and leave it there
        # (migration_generator.ex:3817). Snapshots-only is said exactly: it proves the PLANNED digest
        # — the old history read by its old identity, then the new delta's operations — and the
        # destination is not loaded here. That destination holds the new delta without the history it
        # continues, and a load of it alone raises a ConflictError on the opening rename or move, at
        # the pin and after this change alike (r664's receipts, "the destination loaded alone", one at
        # each): a finding for the release's review, recorded there, not a behaviour this change makes
        # or repairs.
        assert tree_bytes(old_directory) == old_bytes, "#{mode} mode moved or changed the history"

        case mode do
          :snapshots_only ->
            assert [written] =
                     delta_files_in_identity(snapshot_path, spec.new_table, spec.new_schema)

            assert File.read!(written) == binary
            assert migration_files(migration_path) == []

          :dry_run ->
            assert delta_files_in_identity(snapshot_path, spec.new_table, spec.new_schema) == [],
                   "dry-run mode wrote a delta"

            assert migration_files(migration_path) == []
        end
    end
  end

  # The same tables in CHECK mode, exactly as today. `yes?/2` answers "no" there to every question
  # without asking it (migration_generator.ex:1464), so a rename or a schema move is declined: the old
  # table stays where it is, nothing is written, and the new table's pending delta starts from an
  # empty table — that delta IS the whole history it describes, and its digest is taken over it. The
  # plan is deterministic: three runs name the same pending files holding the same things.
  defp assert_check_mode_leaves_history_where_it_lies(context, kind) do
    %{snapshot_path: snapshot_path, migration_path: migration_path} = context
    spec = Map.fetch!(@by_old_identity, kind)
    copy_fixture(spec.family, snapshot_path)

    before = tree_bytes(snapshot_path)
    directory = table_directory_name(spec.new_table, spec.new_schema)
    [old_file] = delta_files(snapshot_path, spec.old_table)
    stored_link = old_file |> read_delta() |> Map.fetch!(:resulting_hash)

    {binaries, plans} =
      Enum.reduce(1..3, {[], []}, fn _run, {binaries, plans} ->
        {printed, path, binary, pending} = check_mode_plan(spec, context)

        refute printed =~ "[Yn]", "check mode asked a question"
        assert Path.basename(Path.dirname(path)) == directory

        {binaries ++ [binary], plans ++ [normalized_plan(pending, context)]}
      end)

    [binary | _] = binaries
    [plan | again] = plans
    assert again == List.duplicate(plan, 2), "the check's plan differs from one run to the next"

    delta = Codec.decode_delta(binary)
    assert [%Operation.CreateTable{} | _] = delta.operations, "the table counts as new"
    assert delta.previous_hash == nil, "a new table links to nothing"

    expected =
      replay(nil, delta.operations, table_snapshot(spec.new_table, spec.new_schema))
      |> digest_of()

    assert delta.resulting_hash == expected,
           "the pending delta's resulting_hash is not the digest of the history it describes"

    refute delta.resulting_hash == stored_link

    # Nothing is written under any path: every file the fixture holds is byte for byte as it was.
    assert tree_bytes(snapshot_path) == before, "check mode wrote a file"
    assert delta_files_in_identity(snapshot_path, spec.new_table, spec.new_schema) == []
    assert migration_files(migration_path) == []
  end

  # One run of the check, with what it printed, the new table's pending delta and its path, and every
  # pending file. The printing survives the raise, so a run can be asserted to have asked nothing.
  defp check_mode_plan(spec, context) do
    {outcome, printed} =
      ExUnit.CaptureIO.with_io([input: "y\n"], fn ->
        try do
          {:returned,
           MigrationGenerator.generate(spec.domain, generator_options(context, check: true))}
        rescue
          error -> {:raised, error}
        end
      end)

    {:raised, %Ash.Error.Framework.PendingCodegen{diff: pending}} = outcome

    directory = table_directory_name(spec.new_table, spec.new_schema)

    assert [{path, binary}] =
             Enum.filter(pending, fn {path, _contents} ->
               Path.basename(Path.dirname(path)) == directory and
                 String.ends_with?(path, ".json")
             end),
           "the check reports exactly one pending delta for the new table"

    {printed, path, binary, pending}
  end

  @tag story: "US-APMG-134"
  test "pending-plan normalization preserves separate extension metadata", %{tmp_dir: tmp_dir} do
    context = %{migration_path: Path.join(tmp_dir, "migrations")}
    path = Path.join(tmp_dir, "snapshots/test_repo/extensions.json")
    metadata = %{"installed" => ["ash-functions"], "ash_functions_version" => 7}

    assert [{"snapshots/test_repo", ".json", ^metadata}] =
             normalized_plan([{path, Jason.encode!(metadata)}], context)

    changed = Map.put(metadata, "ash_functions_version", 8)

    refute normalized_plan([{path, Jason.encode!(metadata)}], context) ==
             normalized_plan([{path, Jason.encode!(changed)}], context)
  end

  # What each pending file would be and hold, without what differs from one run to the next by
  # construction: a file name carries a timestamp, and a migration's module line carries the unique
  # migration name of its run.
  defp normalized_plan(pending, context) do
    Enum.map(pending, fn {path, contents} ->
      where = Path.relative_to(Path.dirname(path), Path.dirname(context.migration_path))

      holds =
        cond do
          Path.basename(path) == "extensions.json" ->
            Jason.decode!(contents)

          String.ends_with?(path, ".json") ->
            delta = Codec.decode_delta(contents)

            {Enum.map(delta.operations, & &1.__struct__), delta.previous_hash,
             delta.resulting_hash}

          true ->
            contents
            |> String.split("\n")
            |> Enum.reject(&(String.trim_leading(&1) |> String.starts_with?("defmodule ")))
        end

      {where, Path.extname(path), holds}
    end)
    |> Enum.sort()
  end

  # The new delta, as the pipeline produced it in a mode that confirms the move, with what the
  # generator printed: read from the table's new directory where a mode writes, from what it prints
  # where it only shows. The directory is matched on the full identity — a moved table has two
  # directories while the old one stands, and which one a file is in is the difference between the
  # history and the delta that continues it.
  defp new_delta_as_produced(spec, context, mode)
       when mode in [:write, :dry_run, :snapshots_only] do
    mode_options =
      case mode do
        :dry_run -> [dry_run: true]
        :snapshots_only -> [snapshots_only: true]
        :write -> []
      end

    {outcome, printed} =
      ExUnit.CaptureIO.with_io([input: "y\n"], fn ->
        try do
          {:returned,
           MigrationGenerator.generate(spec.domain, generator_options(context, mode_options))}
        rescue
          error -> {:raised, error}
        end
      end)

    assert {:returned, :ok} = outcome, "in #{mode} mode the generator did not finish as expected"

    binary =
      case mode do
        :dry_run ->
          binary_from_printed(printed, context, spec)

        _ ->
          files = delta_files_in_identity(context.snapshot_path, spec.new_table, spec.new_schema)

          # In write mode the moved history is in the same directory; the appended delta sorts last.
          assert files != []
          List.last(files) |> File.read!()
      end

    {printed, binary}
  end

  # Every file that a generation added or changed under `snapshot_path` is an extension manifest:
  # nothing of a delta's.
  defp assert_only_extension_manifests_differ(snapshot_path, before) do
    after_tree = tree_bytes(snapshot_path)

    differed =
      (Map.keys(after_tree) -- Map.keys(before)) ++
        for({path, bytes} <- before, Map.get(after_tree, path) != bytes, do: path)

    assert Enum.all?(differed, &String.ends_with?(&1, "extensions.json")),
           "files other than extension manifests differ: #{inspect(differed)}"
  end

  # One file as the dry run prints it: a line holding the path, then its contents up to the next
  # file's path line. The contents are indented JSON or Elixir; a path line starts at a column.
  defp binary_from_printed(printed, context, spec) do
    roots =
      [context.snapshot_path, context.migration_path, Path.dirname(context.migration_path)]
      |> Enum.map(&Path.absname/1)

    directory = table_directory_name(spec.new_table, spec.new_schema)
    lines = String.split(printed, "\n")

    header =
      Enum.find(lines, fn line ->
        path_under?(line, roots) and Path.basename(Path.dirname(line)) == directory and
          String.ends_with?(line, ".json")
      end)

    assert header != nil, "the dry run did not print the new table's delta"
    header_index = Enum.find_index(lines, &(&1 == header))

    body =
      lines
      |> Enum.drop(header_index + 1)
      |> Enum.take_while(&(not path_under?(&1, roots)))
      |> Enum.join("\n")

    assert byte_size(body) > 0
    body
  end

  defp path_under?(line, roots) do
    String.trim(line) == line and
      Enum.any?(roots, &String.starts_with?(line, &1 <> "/")) and
      not String.starts_with?(line, "{")
  end

  # The generator's check mode, clean for the tables: it returns without raising. A pending file is
  # only tolerated when it is an extension one, which depends on the server version under test and
  # never on a delta chain. The helper returns what the generator printed; that it returns is the point.
  defp assert_check_clean(domain, context) do
    generate(domain, context, check: true)
    :ok
  rescue
    error in Ash.Error.Framework.PendingCodegen ->
      only_extensions? =
        Enum.all?(error.diff, fn {path, _contents} -> String.contains?(path, "extensions") end)

      assert only_extensions?,
             "the check mode has pending files that are not extensions: #{inspect(Enum.map(error.diff, &elem(&1, 0)))}"
  end

  # What the files say, read from their operations alone: the attribute sources in order, the
  # identities, the custom indexes, and whether a drop was opted out of. Every clause takes the whole
  # four-element accumulator — a `{sources, rest}` pattern matches no four-element tuple, and a tally
  # whose clauses never match counts nothing (receipt 40).
  defp described_by(files) do
    Enum.reduce(files, {[], [], [], false}, fn file, described ->
      file
      |> read_delta()
      |> Map.fetch!(:operations)
      |> Enum.reduce(described, &tally_operation/2)
    end)
  end

  defp tally_operation(
         %Operation.AddAttribute{attribute: %{source: source}},
         {sources, identities, indexes, opted_out}
       ) do
    {sources ++ [to_string(source)], identities, indexes, opted_out}
  end

  defp tally_operation(
         %Operation.RemoveAttribute{attribute: %{source: source}},
         {sources, identities, indexes, opted_out}
       ) do
    {List.delete(sources, to_string(source)), identities, indexes, opted_out}
  end

  defp tally_operation(
         %Operation.AlterAttribute{old_attribute: old, new_attribute: new},
         {sources, identities, indexes, opted_out}
       ) do
    {replace(sources, to_string(old.source), to_string(new.source)), identities, indexes,
     opted_out}
  end

  defp tally_operation(
         %Operation.RenameAttribute{old_attribute: old, new_attribute: new},
         {sources, identities, indexes, opted_out}
       ) do
    {replace(sources, to_string(old.source), to_string(new.source)), identities, indexes,
     opted_out}
  end

  defp tally_operation(
         %Operation.AddUniqueIndex{identity: %{name: name}},
         {sources, identities, indexes, opted_out}
       ) do
    {sources, identities ++ [to_string(name)], indexes, opted_out}
  end

  defp tally_operation(
         %Operation.RemoveUniqueIndex{identity: %{name: name}},
         {sources, identities, indexes, opted_out}
       ) do
    {sources, List.delete(identities, to_string(name)), indexes, opted_out}
  end

  defp tally_operation(
         %Operation.RenameUniqueIndex{old_identity: old, new_identity: new},
         {sources, identities, indexes, opted_out}
       ) do
    {sources, replace(identities, to_string(old.name), to_string(new.name)), indexes, opted_out}
  end

  defp tally_operation(
         %Operation.AddCustomIndex{index: %{name: name}},
         {sources, identities, indexes, opted_out}
       ) do
    {sources, identities, indexes ++ [to_string(name)], opted_out}
  end

  defp tally_operation(
         %Operation.RemoveCustomIndex{index: %{name: name}},
         {sources, identities, indexes, opted_out}
       ) do
    {sources, identities, List.delete(indexes, to_string(name)), opted_out}
  end

  defp tally_operation(%Operation.OptOutDropTable{}, {sources, identities, indexes, _opted_out}) do
    {sources, identities, indexes, true}
  end

  defp tally_operation(_operation, described), do: described

  defp replace(names, old, new) do
    Enum.map(names, fn
      ^old -> new
      name -> name
    end)
  end
end
