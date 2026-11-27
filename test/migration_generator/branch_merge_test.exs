# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.BranchMergeTest do
  use ExUnit.Case, async: true
  import AshPostgres.Test.DeltaHistoryHelpers
  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.Operation.Codec
  alias AshPostgres.MigrationGenerator.Reducer
  alias AshPostgres.Test.DeltaHistory.Branches

  @moduletag :migration
  @moduletag :tmp_dir

  # The chain is read as the graph it is: a delta's previous_hash is the written
  # resulting_hash of a file before it — its parent — so two branches off one
  # parent merge, in file order, and a link no earlier delta wrote is refused.
  @table "history_branches"

  setup %{tmp_dir: tmp_dir} do
    contexts =
      for {name, directory} <- [main: "main", a: "a", b: "b"] do
        {name,
         %{
           snapshot_path: Path.join(tmp_dir, "#{directory}/snapshots"),
           migration_path: Path.join(tmp_dir, "#{directory}/migrations")
         }}
      end

    Map.new(contexts)
  end

  @tag story: "US-APMG-135"
  test "independent branches merge in file order, and the next delta links to the merged chain and hashes its whole replay",
       %{main: main, a: a, b: b} do
    generate(Branches.BaseDomain, main)
    [base_file] = delta_files(main.snapshot_path, @table)
    base_name = Path.basename(base_file)
    base = read_delta(base_file)

    # Branch A's first change; branch B's only change; then branch A's second
    # change — so that, once merged, A's second delta follows its sibling B
    # rather than its own first delta.
    fork(main, a)
    generate(Branches.DomainA1, a)
    fork(main, b)
    generate(Branches.DomainB1, b)
    generate(Branches.DomainA2, a)

    [a1_file, a2_file] =
      Enum.reject(delta_files(a.snapshot_path, @table), &(Path.basename(&1) == base_name))

    [b1_file] =
      Enum.reject(delta_files(b.snapshot_path, @table), &(Path.basename(&1) == base_name))

    a1 = read_delta(a1_file)
    a2 = read_delta(a2_file)
    b1 = read_delta(b1_file)

    # Each delta links to its own parent: the first of each branch to the base
    # they share, the second of branch A to the first.
    assert a1.previous_hash == base.resulting_hash
    assert b1.previous_hash == base.resulting_hash
    assert a2.previous_hash == a1.resulting_hash
    refute a1.resulting_hash == b1.resulting_hash

    # Each branch's last delta is the digest of that branch's own replay.
    assert a2.resulting_hash ==
             digest_by_production_path(table_snapshot(@table), generator_opts(a.snapshot_path))

    assert b1.resulting_hash ==
             digest_by_production_path(table_snapshot(@table), generator_opts(b.snapshot_path))

    # The merge: branch B's new delta lands beside branch A's.
    File.cp!(b1_file, Path.join(Path.dirname(a1_file), Path.basename(b1_file)))

    merged_files = delta_files(a.snapshot_path, @table)

    assert Enum.map(merged_files, &Path.basename/1) ==
             Enum.map([base_file, a1_file, b1_file, a2_file], &Path.basename/1),
           "the merged chain reads base, A1, B1, A2 — in file order"

    old_bytes = Map.new(merged_files, &{&1, File.read!(&1)})
    opts = generator_opts(a.snapshot_path)

    # The merged chain replays through the production codec and reducer.
    merged = Reducer.load_reduced_state(table_snapshot(@table), opts)

    assert Enum.sort(Enum.map(merged.attributes, &to_string(&1.source))) ==
             ~w(archived body id tags title)

    # The merged definition generates nothing.
    migrations_before = migration_files(a.migration_path)
    generate(Branches.DomainMerged, a)

    assert Enum.map(delta_files(a.snapshot_path, @table), &Path.basename/1) ==
             Enum.map(merged_files, &Path.basename/1)

    assert migration_files(a.migration_path) == migrations_before

    # A real change after the merge.
    generate(Branches.DomainNext, a)
    assert [next_file] = delta_files(a.snapshot_path, @table) -- merged_files
    next = read_delta(next_file)

    # It links to the merged chain's stored last link …
    assert next.previous_hash ==
             merged_files |> List.last() |> read_delta() |> Map.fetch!(:resulting_hash)

    # … and its digest is of the whole replay: both branches and this delta.
    assert next.resulting_hash == digest_by_production_path(table_snapshot(@table), opts)

    state = Reducer.load_reduced_state(table_snapshot(@table), opts)
    assert :note in Enum.map(state.attributes, & &1.source)

    # No file of the merged chain was rewritten.
    for {file, bytes} <- old_bytes do
      assert File.read!(file) == bytes, "#{file}: a merged file was rewritten"
    end
  end

  @tag story: "US-APMG-135"
  test "a delta whose previous_hash is a link no earlier delta wrote is refused, with the chain's own error",
       %{
         main: main
       } do
    generate(Branches.BaseDomain, main)
    [base_file] = delta_files(main.snapshot_path, @table)
    directory = Path.dirname(base_file)
    opts = generator_opts(main.snapshot_path)

    # A delta that continues the base: accepted.
    accepted = Path.join(directory, next_snapshot_name(base_file))

    File.write!(
      accepted,
      Codec.encode_delta([add_attribute(:body)], %{
        previous_hash: read_delta(base_file).resulting_hash,
        resulting_hash: "ACCEPTED"
      })
    )

    state = Reducer.load_reduced_state(table_snapshot(@table), opts)
    assert :body in Enum.map(state.attributes, & &1.source)

    # A delta whose link no earlier delta wrote — not the base's, not the accepted one's.
    File.write!(
      Path.join(directory, next_snapshot_name(accepted)),
      Codec.encode_delta([add_attribute(:tags)], %{
        previous_hash: "A_LINK_NO_DELTA_WROTE",
        resulting_hash: "REFUSED"
      })
    )

    assert_raise Reducer.ConflictError,
                 ~r/previous_hash.*does not match.*delta chain has diverged/,
                 fn ->
                   Reducer.load_reduced_state(table_snapshot(@table), opts)
                 end
  end

  @tag story: "US-APMG-135"
  test "a delta that names its own hash as its parent is refused: a file is not its own parent",
       %{
         main: main
       } do
    generate(Branches.BaseDomain, main)
    [base_file] = delta_files(main.snapshot_path, @table)
    opts = generator_opts(main.snapshot_path)

    File.write!(
      Path.join(Path.dirname(base_file), next_snapshot_name(base_file)),
      Codec.encode_delta([add_attribute(:tags)], %{
        previous_hash: "ITS_OWN",
        resulting_hash: "ITS_OWN"
      })
    )

    assert_raise Reducer.ConflictError,
                 ~r/previous_hash.*does not match.*delta chain has diverged/,
                 fn ->
                   Reducer.load_reduced_state(table_snapshot(@table), opts)
                 end
  end

  @tag story: "US-APMG-135"
  test "siblings whose operations conflict are refused, with the conflict's own error", %{
    main: main,
    a: a,
    b: b
  } do
    generate(Branches.BaseDomain, main)
    base_name = delta_files(main.snapshot_path, @table) |> hd() |> Path.basename()

    # Two branches off one base add the same attribute incompatibly.
    fork(main, a)
    generate(Branches.DomainClashText, a)
    fork(main, b)
    generate(Branches.DomainClashCount, b)

    [a_file] =
      Enum.reject(delta_files(a.snapshot_path, @table), &(Path.basename(&1) == base_name))

    [b_file] =
      Enum.reject(delta_files(b.snapshot_path, @table), &(Path.basename(&1) == base_name))

    base_link =
      main.snapshot_path
      |> delta_files(@table)
      |> hd()
      |> read_delta()
      |> Map.fetch!(:resulting_hash)

    assert read_delta(a_file).previous_hash == base_link
    assert read_delta(b_file).previous_hash == base_link

    File.cp!(b_file, Path.join(Path.dirname(a_file), Path.basename(b_file)))

    # The links are right; the operations are not.
    assert_raise Reducer.ConflictError, ~r/AddAttribute: attribute :note already exists/, fn ->
      Reducer.load_reduced_state(table_snapshot(@table), generator_opts(a.snapshot_path))
    end
  end

  # A branch: the snapshot and migration directories of another working copy,
  # carried from the same point, as a `git checkout -b` carries them.
  defp fork(from, to) do
    File.mkdir_p!(Path.dirname(to.snapshot_path))
    File.cp_r!(from.snapshot_path, to.snapshot_path)
    File.mkdir_p!(Path.dirname(to.migration_path))
    File.cp_r!(from.migration_path, to.migration_path)
    to
  end

  defp add_attribute(source) do
    %Operation.AddAttribute{
      table: @table,
      schema: nil,
      multitenancy: no_multitenancy(),
      old_multitenancy: no_multitenancy(),
      attribute: %{
        source: source,
        type: :text,
        default: "nil",
        size: nil,
        precision: nil,
        scale: nil,
        primary_key?: false,
        allow_nil?: true,
        generated?: false,
        references: nil
      }
    }
  end
end
