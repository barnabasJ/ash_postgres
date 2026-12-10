# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.Test.DeltaHistoryHelpers do
  @moduledoc false
  # Helpers of the delta-chain stories (US-APMG-133, US-APMG-134).
  #
  # Every digest a test compares a written `resulting_hash` with is composed here from the
  # generator's PUBLIC functions — `Reducer.load_reduced_state/2`, `Codec.sanitize_snapshot/1`,
  # `Codec.full_state_hash/1` — and never taken from the writer's own seam: a test that compared the
  # writer with itself would prove nothing. Nothing here calls a function that the pin
  # (4aaffb5c6306) lacks, so the same tests run red there and green on the commit that repairs it.
  import ExUnit.CaptureIO
  alias AshPostgres.MigrationGenerator
  alias AshPostgres.MigrationGenerator.Operation.Codec
  alias AshPostgres.MigrationGenerator.Reducer

  @fixture_root "test/fixtures/delta_history"
  @no_multitenancy %{strategy: nil, attribute: nil, global: nil}

  @spec fixture_root() :: Path.t()
  def fixture_root, do: @fixture_root

  @spec no_multitenancy() :: map()
  def no_multitenancy, do: @no_multitenancy

  @doc "Generator options in the delta format, reading and writing under `snapshot_path`."
  @spec generator_opts(snapshot_path :: Path.t(), extra :: keyword()) :: struct()
  def generator_opts(snapshot_path, extra \\ []) do
    struct!(
      MigrationGenerator,
      Keyword.merge(
        [
          snapshot_path: snapshot_path,
          snapshot_format: :delta,
          quiet: true,
          format: false,
          dev: false
        ],
        extra
      )
    )
  end

  @doc "The minimal snapshot the generator resolves a table's snapshot directory from."
  @spec table_snapshot(table :: String.t(), schema :: String.t() | nil) :: map()
  def table_snapshot(table, schema \\ nil) do
    %{table: table, schema: schema, repo: AshPostgres.TestRepo, multitenancy: @no_multitenancy}
  end

  @doc "The options the generator is run with in these stories, in the delta format."
  @spec generator_options(context :: map(), extra :: keyword()) :: keyword()
  def generator_options(context, extra \\ []) do
    [
      snapshot_path: context.snapshot_path,
      migration_path: context.migration_path,
      tenant_migration_path: Path.join(Path.dirname(context.migration_path), "tenant_migrations"),
      quiet: true,
      format: false,
      snapshot_format: :delta,
      name: "delta_history_#{System.unique_integer([:positive])}",
      auto_name: true
    ]
    |> Keyword.merge(extra)
  end

  @doc "Runs the real generator for `domain` and returns what it printed."
  @spec generate(domain :: module(), context :: map(), extra :: keyword()) :: String.t()
  def generate(domain, context, extra \\ []) do
    {input, extra} = Keyword.pop(extra, :input, "")

    capture_io([input: input], fn ->
      MigrationGenerator.generate(domain, generator_options(context, extra))
    end)
  end

  @doc """
  The delta files of one table under `snapshot_path`, in the order the reducer reads them. Only a
  file whose contents pass `Codec.delta?/1` and whose name passes the snapshot filename predicate is
  a delta: the extension manifests beside the chains are not, and are never listed.
  """
  @spec delta_files(snapshot_path :: Path.t(), table :: String.t()) :: [Path.t()]
  def delta_files(snapshot_path, table) do
    delta_file = delta_file?()

    snapshot_path
    |> json_files_under()
    |> Enum.filter(fn file ->
      delta_file.(file) and table_directory?(Path.dirname(file), table)
    end)
    |> Enum.sort()
  end

  @doc "Every delta file under `snapshot_path`, in read order."
  @spec all_delta_files(snapshot_path :: Path.t()) :: [Path.t()]
  def all_delta_files(snapshot_path) do
    snapshot_path |> json_files_under() |> Enum.filter(delta_file?()) |> Enum.sort()
  end

  @doc "The regular files under `root`, by path relative to it and bytes."
  @spec tree_bytes(root :: Path.t()) :: %{Path.t() => binary()}
  def tree_bytes(root) do
    root
    |> Path.join("**/*")
    |> Path.wildcard()
    |> Enum.filter(&File.regular?/1)
    |> Map.new(&{Path.relative_to(&1, root), File.read!(&1)})
  end

  @doc "The migration files under `migration_path`; the extension migrations are not among them."
  @spec migration_files(migration_path :: Path.t()) :: [Path.t()]
  def migration_files(migration_path) do
    migration_path
    |> Path.join("**/*.exs")
    |> Path.wildcard()
    |> Enum.reject(&String.contains?(&1, "extensions"))
    |> Enum.sort()
  end

  @doc """
  Copies a fixture family's whole snapshot root — every repository directory in it, the extension
  manifests included, exactly as the pin's generator left it — to `snapshot_path`, which must not
  exist yet. The generator compares the installed extensions against those manifests on every run,
  so a root copied without them would have a pending file that is no delta's business.
  """
  @spec copy_fixture(family :: String.t(), snapshot_path :: Path.t()) :: :ok
  def copy_fixture(family, snapshot_path) do
    if File.exists?(snapshot_path) do
      raise ArgumentError,
            "#{snapshot_path} exists already; a fixture is copied onto an empty path"
    end

    File.cp_r!(Path.join([@fixture_root, family]), snapshot_path)
    :ok
  end

  @doc "Copies the consumer's committed delta files, table by table, under `snapshot_path`."
  @spec copy_candidate_history(snapshot_path :: Path.t()) :: :ok
  def copy_candidate_history(snapshot_path) do
    source = Path.join([@fixture_root, "candidate"])

    for table <- File.ls!(source) do
      # The target must not exist yet: `cp_r!` copies a directory INTO one that does.
      target = Path.join([snapshot_path, "test_repo", table])
      File.mkdir_p!(Path.dirname(target))
      File.cp_r!(Path.join(source, table), target)
    end

    :ok
  end

  @spec read_delta(path :: Path.t()) :: map()
  def read_delta(path), do: Codec.decode_delta(File.read!(path))

  @doc """
  The digest of a table's state by the production load and normalization path: the reducer's load
  (`Reducer.load_reduced_state/2`), the codec's sanitize (`Codec.sanitize_snapshot/1`), then the
  digest (`Codec.full_state_hash/1`).
  """
  @spec digest_by_production_path(snapshot :: map(), opts :: struct()) :: String.t()
  def digest_by_production_path(snapshot, opts) do
    snapshot
    |> Reducer.load_reduced_state(opts)
    |> digest_of()
  end

  @doc "The digest of a state the test holds: the codec's sanitize, then the digest."
  @spec digest_of(state :: map()) :: String.t()
  def digest_of(state), do: state |> Codec.sanitize_snapshot() |> Codec.full_state_hash()

  @doc "Applies `operations` to a state with the reducer's own `apply_op/2`, in order."
  @spec replay(state :: map() | nil, operations :: [struct()], snapshot :: map()) :: map()
  def replay(nil, operations, snapshot) do
    Enum.reduce(operations, Reducer.empty_state(snapshot), &Reducer.apply_op(&2, &1))
  end

  def replay(state, operations, _snapshot) do
    Enum.reduce(operations, state, &Reducer.apply_op(&2, &1))
  end

  @doc "The snapshot file name one second after `name`, so an appended delta sorts after it."
  @spec next_snapshot_name(name :: Path.t()) :: String.t()
  def next_snapshot_name(name) do
    <<y::binary-4, m::binary-2, d::binary-2, hh::binary-2, mm::binary-2, ss::binary-2>> =
      name |> Path.basename() |> Path.rootname()

    seconds =
      :calendar.datetime_to_gregorian_seconds({
        {String.to_integer(y), String.to_integer(m), String.to_integer(d)},
        {String.to_integer(hh), String.to_integer(mm), String.to_integer(ss)}
      })

    {{y, m, d}, {hh, mm, ss}} = :calendar.gregorian_seconds_to_datetime(seconds + 1)
    "#{pad(y)}#{pad(m)}#{pad(d)}#{pad(hh)}#{pad(mm)}#{pad(ss)}.json"
  end

  defp pad(number) when number < 10, do: <<?0, ?0 + number>>
  defp pad(number), do: to_string(number)

  defp json_files_under(root), do: root |> Path.join("**/*.json") |> Path.wildcard()

  # An actual delta file: its contents pass `Codec.delta?/1` and its name the snapshot filename
  # predicate. The extension manifests beside the chains pass neither.
  defp delta_file? do
    fn path ->
      case File.read(path) do
        {:ok, contents} ->
          Codec.delta?(contents) and MigrationGenerator.snapshot_filename?(Path.basename(path))

        _ ->
          false
      end
    end
  end

  @doc """
  Whether `directory` is a table's snapshot directory: named for the table, or `<schema>.<table>`
  once the table has a schema.
  """
  @spec table_directory?(directory :: Path.t(), table :: String.t()) :: boolean()
  def table_directory?(directory, table) do
    basename = Path.basename(directory)
    basename == table or String.ends_with?(basename, ".#{table}")
  end

  @doc "The name of the directory a table's deltas live in under a repository, for one identity."
  @spec table_directory_name(table :: String.t(), schema :: String.t() | nil) :: String.t()
  def table_directory_name(table, nil), do: table
  def table_directory_name(table, schema), do: "#{schema}.#{table}"

  @doc """
  The delta files of one table under `snapshot_path` that live in the directory of ONE identity. A
  moved table has two directories while both namings exist; which one a file is in is the difference
  between the history and the delta that continues it.
  """
  @spec delta_files_in_identity(
          snapshot_path :: Path.t(),
          table :: String.t(),
          schema :: String.t() | nil
        ) ::
          [Path.t()]
  def delta_files_in_identity(snapshot_path, table, schema) do
    name = table_directory_name(table, schema)

    snapshot_path
    |> delta_files(table)
    |> Enum.filter(&(Path.basename(Path.dirname(&1)) == name))
  end
end
