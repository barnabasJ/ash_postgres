# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.Reducer do
  @moduledoc false

  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.Operation.Codec

  defmodule ConflictError do
    @moduledoc false
    defexception [:message, :file, :op_index, :op_type, :reason]

    @impl true
    def exception(attrs) do
      file = Keyword.get(attrs, :file)
      op_index = Keyword.get(attrs, :op_index)
      op_type = Keyword.get(attrs, :op_type)
      reason = Keyword.get(attrs, :reason)

      message =
        "Delta reduction failed in #{file || "<unknown>"} " <>
          "at op index #{op_index || "?"} (#{op_type || "?"}): #{reason}"

      %__MODULE__{
        message: message,
        file: file,
        op_index: op_index,
        op_type: op_type,
        reason: reason
      }
    end
  end

  defmodule LegacyFormatError do
    @moduledoc false
    defexception [:message, :file]

    @impl true
    def exception(attrs) do
      file = Keyword.get(attrs, :file)

      message =
        "Found legacy full-state snapshot at #{file || "<unknown>"}. " <>
          "Run `mix ash_postgres.migrate_snapshots` to convert legacy snapshots to the delta format."

      %__MODULE__{message: message, file: file}
    end
  end

  @doc """
  Load and reduce all delta snapshot files under the directory implied by
  the given snapshot. Returns the reduced existing-state map, or `nil` if
  no deltas exist (signaling a fresh table).

  Raises `LegacyFormatError` if any file in the directory is not a v2 delta.
  Raises `ConflictError` if any operation fails to apply cleanly.
  """
  def load_reduced_state(snapshot, opts) do
    case load_chain(snapshot, opts) do
      nil -> nil
      {state, _stored_last_link} -> state
    end
  end

  @doc """
  The delta chain of a table as it lies on disk, read by the production load
  path: `{state, stored_last_link}`.

  `state` is what the delta files replay to — the state `load_reduced_state/2`
  returns. `stored_last_link` is the `resulting_hash` the chain ends on as it is
  WRITTEN: the last file's own value, or the last non-nil one before it. It is
  what the next delta's `previous_hash` is written from, whatever form the files
  wrote their hashes in.

  The chain is read as the graph it is, not as a line. A delta's
  `previous_hash` must be the `resulting_hash` of a file before it in the
  chain — its parent. A delta that continues the file before it and a delta
  that continues an earlier file beside a sibling both do; the sibling deltas
  of two branches off one parent are applied in file order, and merge.

  Returns `nil` when the table has no delta files.
  """
  @spec load_chain(snapshot :: map(), opts :: struct()) ::
          {state :: map(), stored_last_link :: String.t() | nil} | nil
  def load_chain(snapshot, opts) do
    case list_delta_files(snapshot_directory(snapshot, opts), opts) do
      [] ->
        nil

      files ->
        {state, stored_last_link, _links} =
          Enum.reduce(files, {empty_state(snapshot), nil, MapSet.new()}, &apply_file/2)

        {state, stored_last_link}
    end
  end

  @doc """
  The canonical digest of a materialized state: the state as the production load
  and normalization path materializes it — this module's replay, then the codec's
  `sanitize_snapshot/1` — hashed by `Codec.full_state_hash/1`. It covers every
  key the reduced state carries, `drop_table_opted_out` and `empty?` among them,
  and no `hash`.
  """
  @spec canonical_hash(state :: map()) :: String.t()
  def canonical_hash(state) do
    state |> Codec.sanitize_snapshot() |> Codec.full_state_hash()
  end

  @doc """
  The delta to persist for `operations` appended to `chain` — `load_chain/2`'s
  `{state, stored_last_link}`, or `nil` for a table without deltas. ONE seam for
  every writer of a delta, so that a written `resulting_hash` IS the digest of
  what replay yields.

    * `previous_hash` is the chain's stored last link: the value the chain check
      in `apply_file/2` compares it to, whatever form the last file wrote it in.
    * `resulting_hash` is `canonical_hash/1` of the state the WHOLE chain
      materializes to — the files as they lie, then these operations decoded by
      `Codec.decode_delta/1` from their own encoding and applied by `apply_op/2`,
      the reader's exact path once the file is on disk. The operations in memory
      are not what a reader decodes: the generator's attributes carry `:order`,
      which the codec does not persist, so hashing them would hash a state no
      reader can materialize.

  `meta` accepts `:migration` and `:generated_at`.
  """
  @spec encode_appended_delta(
          chain :: {state :: map(), stored_last_link :: String.t() | nil} | nil,
          snapshot :: map(),
          operations :: [struct()],
          meta :: map() | keyword()
        ) :: String.t()
  def encode_appended_delta(chain, snapshot, operations, meta \\ %{}) do
    {state, stored_last_link} = chain || {empty_state(snapshot), nil}
    meta = meta |> Map.new() |> Map.put(:previous_hash, stored_last_link)

    written_as =
      operations
      |> Codec.encode_delta(meta)
      |> Codec.decode_delta()
      |> Map.fetch!(:operations)

    resulting_hash =
      written_as
      |> apply_operations(state, "the delta being written for table #{inspect(snapshot.table)}")
      |> canonical_hash()

    Codec.encode_delta(operations, Map.put(meta, :resulting_hash, resulting_hash))
  end

  @doc "The empty starting-state for a given snapshot (path + multitenancy context)."
  def empty_state(snapshot) do
    %{
      attributes: [],
      identities: [],
      schema: snapshot.schema,
      custom_indexes: [],
      custom_statements: [],
      check_constraints: [],
      table: snapshot.table,
      repo: snapshot.repo,
      base_filter: nil,
      temporal: nil,
      has_create_action: true,
      drop_table_opted_out: false,
      create_table_options: nil,
      empty?: true,
      multitenancy: %{attribute: nil, strategy: nil, global: nil}
    }
  end

  # =================================================================
  # Internals
  # =================================================================

  defp snapshot_directory(snapshot, opts) do
    folder = AshPostgres.MigrationGenerator.get_snapshot_folder(snapshot, opts)
    AshPostgres.MigrationGenerator.get_snapshot_path(snapshot, folder)
  end

  defp list_delta_files(directory, opts) do
    # One syscall — if the directory doesn't exist or isn't readable, we treat
    # it the same as "no deltas".
    case File.ls(directory) do
      {:ok, names} ->
        names
        |> Enum.filter(&AshPostgres.MigrationGenerator.snapshot_filename?(&1, opts.dev))
        |> Enum.sort()
        |> Enum.map(&Path.join(directory, &1))

      {:error, _} ->
        []
    end
  end

  # `{state, stored_last_link, links}`: the replayed state, the chain's stored
  # last link (the last file's written resulting_hash, or the last non-nil one
  # before it), and every resulting_hash a file of the chain has written so far.
  #
  # Trust boundary: the caller of `load_chain/2` or `load_reduced_state/2`
  # chooses the snapshot directory (via `--snapshot-path`, the repo's
  # `:snapshots_path`, or the `priv/resource_snapshots` default, plus the
  # resource's `postgres` table and schema) and is trusted to choose it.
  # `list_delta_files/2` appends only basenames that `File.ls/1` returned and
  # `snapshot_filename?/2` matched (14 digits, optional `_dev`, `.json`: no
  # separator, no `..`), so this deliberately reads entries of the
  # caller-selected directory on the caller's filesystem.
  # sobelow_skip ["Traversal.FileModule"]
  defp apply_file(file_path, {state, stored_last_link, links}) do
    contents = File.read!(file_path)

    if !Codec.delta?(contents) do
      raise LegacyFormatError, file: file_path
    end

    delta = Codec.decode_delta(contents)

    # Validate previous_hash against the chain as the graph it is. A delta's
    # link must be the written resulting_hash of a file BEFORE it in this chain:
    # that is what makes the file its parent. The delta after a file and a
    # sibling delta beside it both satisfy it — two branches off one parent
    # merge, in file order — and a link no earlier file wrote does not.
    #
    # It is enforced only where the chain holds a link to hold it to: initial
    # deltas set previous_hash: null, and a chain whose files wrote no hashes
    # reduces as it always did. The link is always a WRITTEN resulting_hash,
    # never a digest recomputed here: a chain whose older files carry hashes in
    # an older form still holds by its stored links, and no file is re-hashed
    # to make it hold.
    if delta.previous_hash != nil and MapSet.size(links) > 0 and
         not MapSet.member?(links, delta.previous_hash) do
      raise ConflictError,
        file: file_path,
        op_index: 0,
        op_type: "<delta>",
        reason:
          "previous_hash #{inspect(delta.previous_hash)} does not match a resulting_hash " <>
            "written by any delta before it in this chain (the one before it ends on " <>
            "#{inspect(stored_last_link)}) — the delta chain has diverged"
    end

    links =
      if is_binary(delta.resulting_hash), do: MapSet.put(links, delta.resulting_hash), else: links

    {apply_operations(delta.operations, state, file_path),
     delta.resulting_hash || stored_last_link, links}
  end

  # The one replay both sides share: the reader over a file's operations, the writer over the
  # operations it is about to persist. `source` names the delta in a conflict's message.
  defp apply_operations(operations, state, source) do
    operations
    |> Enum.with_index()
    |> Enum.reduce(state, fn {op, idx}, acc ->
      try do
        apply_op(acc, op)
      rescue
        err in [ConflictError] ->
          reraise err, __STACKTRACE__

        err ->
          reraise ConflictError.exception(
                    file: source,
                    op_index: idx,
                    op_type: op_type_string(op),
                    reason: Exception.message(err)
                  ),
                  __STACKTRACE__
      catch
        :throw, {:reducer_error, reason} ->
          raise ConflictError,
            file: source,
            op_index: idx,
            op_type: op_type_string(op),
            reason: reason
      end
    end)
  end

  defp op_type_string(%mod{}), do: mod |> Module.split() |> List.last() |> Macro.underscore()

  # =================================================================
  # apply_op — per-operation state mutation + fail-loud invariants
  # =================================================================

  @doc false
  def apply_op(state, op)

  def apply_op(state, %Operation.CreateTable{} = op) do
    # Deltas are persisted in migration-emission order, which places CreateTable
    # AFTER the AddAttribute ops that populate the table. Applying it is
    # therefore a metadata refresh — it sets the table, schema, multitenancy,
    # scalar fields (create_table_options / base_filter / has_create_action),
    # and repo context but does not require the state to be empty.
    #
    # Setting state.table from op.table is important for the rename chain:
    # a subsequent RenameTable op compares state.table to op.old_table, so
    # state.table must start from the delta's original table name (which may
    # differ from the current resource's table).
    %{
      state
      | table: op.table,
        schema: op.schema,
        multitenancy: op.multitenancy,
        create_table_options: op.create_table_options,
        base_filter: op.base_filter,
        temporal: op.temporal,
        has_create_action: op.has_create_action,
        empty?: false
    }
    |> maybe_put(:repo, op.repo)
  end

  def apply_op(state, %Operation.DropTable{}) do
    # Reset to a fresh empty state but preserve identity (table/schema/repo)
    # so subsequent deltas in the same file can rebuild on top.
    empty_state(%{table: state.table, schema: state.schema, repo: state.repo})
  end

  def apply_op(state, %Operation.RenameTable{} = op) do
    if state.table != op.old_table do
      throw_conflict(
        "RenameTable expected old_table=#{inspect(op.old_table)} but current state table=#{inspect(state.table)}"
      )
    end

    %{state | table: op.table}
  end

  def apply_op(state, %Operation.MoveTableSchema{} = op) do
    if state.schema != op.old_schema do
      throw_conflict(
        "MoveTableSchema expected old_schema=#{inspect(op.old_schema)} but current state schema=#{inspect(state.schema)}"
      )
    end

    %{state | schema: op.new_schema}
  end

  def apply_op(state, %Operation.AddAttribute{attribute: attr}),
    do:
      add_to_coll(state, :attributes, attr, &(&1.source == attr.source), fn ->
        "AddAttribute: attribute #{inspect(attr.source)} already exists"
      end)

  def apply_op(state, %Operation.RemoveAttribute{attribute: attr}),
    do:
      remove_from_coll(state, :attributes, &(&1.source == attr.source), fn ->
        "RemoveAttribute: attribute #{inspect(attr.source)} not present"
      end)

  def apply_op(state, %Operation.AlterAttribute{old_attribute: old_attr, new_attribute: new_attr}) do
    # An AlterAttribute is applied here as a FULL replace. When the foreign key
    # is UNCHANGED the generator strips `:references` from BOTH old and new
    # (they serialize as `nil`), so `old == new`; when the FK actually changes
    # it carries the real (differing) references. Using the new attribute
    # verbatim in the unchanged case would drop the column's existing FK from
    # the reduced state — making `ash.codegen` perpetually re-emit drop/add-FK
    # ops. So when this op does not change references, carry the existing FK
    # forward; otherwise honor the new references (including removal to `nil`).
    new_attr =
      if Map.get(old_attr, :references) == Map.get(new_attr, :references) do
        case Enum.find(Map.fetch!(state, :attributes), &(&1.source == old_attr.source)) do
          nil -> new_attr
          existing -> Map.put(new_attr, :references, Map.get(existing, :references))
        end
      else
        new_attr
      end

    replace_in_coll(state, :attributes, &(&1.source == old_attr.source), new_attr, fn ->
      "AlterAttribute: attribute #{inspect(old_attr.source)} not present"
    end)
  end

  def apply_op(state, %Operation.RenameAttribute{
        old_attribute: old_attr,
        new_attribute: new_attr
      }) do
    # Preserve the check order from the pre-refactor version: missing source
    # is reported before existing destination. Callers and error-matching tests
    # rely on the "source not present" message for the common misuse case of
    # applying a rename against a mutated state.
    case Enum.find_index(state.attributes, &(&1.source == old_attr.source)) do
      nil ->
        throw_conflict("RenameAttribute: source #{inspect(old_attr.source)} not present")

      idx ->
        if old_attr.source != new_attr.source and
             Enum.any?(state.attributes, &(&1.source == new_attr.source)) do
          throw_conflict(
            "RenameAttribute: destination #{inspect(new_attr.source)} already exists"
          )
        end

        %{state | attributes: List.replace_at(state.attributes, idx, new_attr)}
    end
  end

  def apply_op(state, %Operation.AddUniqueIndex{identity: identity}),
    do:
      add_to_coll(state, :identities, identity, &(&1.name == identity.name), fn ->
        "AddUniqueIndex: identity #{inspect(identity.name)} already present"
      end)

  def apply_op(state, %Operation.RemoveUniqueIndex{identity: identity}),
    do:
      remove_from_coll(state, :identities, &(&1.name == identity.name), fn ->
        "RemoveUniqueIndex: identity #{inspect(identity.name)} not present"
      end)

  def apply_op(state, %Operation.RenameUniqueIndex{
        old_identity: old_id,
        new_identity: new_id
      }),
      do:
        replace_in_coll(state, :identities, &(&1.name == old_id.name), new_id, fn ->
          "RenameUniqueIndex: identity #{inspect(old_id.name)} not present"
        end)

  def apply_op(state, %Operation.AddCustomIndex{index: index}),
    do:
      add_to_coll(state, :custom_indexes, index, &same_custom_index?(&1, index), fn ->
        "AddCustomIndex: index already present"
      end)

  def apply_op(state, %Operation.RemoveCustomIndex{index: index}),
    do:
      remove_from_coll(state, :custom_indexes, &same_custom_index?(&1, index), fn ->
        "RemoveCustomIndex: index not present"
      end)

  def apply_op(state, %Operation.AddCustomStatement{statement: stmt}),
    do:
      add_to_coll(state, :custom_statements, stmt, &(&1.name == stmt.name), fn ->
        "AddCustomStatement: statement #{inspect(stmt.name)} already present"
      end)

  def apply_op(state, %Operation.RemoveCustomStatement{statement: stmt}),
    do:
      remove_from_coll(state, :custom_statements, &(&1.name == stmt.name), fn ->
        "RemoveCustomStatement: statement #{inspect(stmt.name)} not present"
      end)

  def apply_op(state, %Operation.AddCheckConstraint{constraint: c}),
    do:
      add_to_coll(state, :check_constraints, c, &(&1.name == c.name), fn ->
        "AddCheckConstraint: constraint #{inspect(c.name)} already present"
      end)

  def apply_op(state, %Operation.RemoveCheckConstraint{constraint: c}),
    do:
      remove_from_coll(state, :check_constraints, &(&1.name == c.name), fn ->
        "RemoveCheckConstraint: constraint #{inspect(c.name)} not present"
      end)

  def apply_op(state, %Operation.OptOutDropTable{}),
    do: %{state | drop_table_opted_out: true}

  # Temporal primary keys are emitted separately from their attributes.
  def apply_op(state, %Operation.AddPrimaryKey{
        temporal: %{strategy: :context} = temporal,
        keys: keys
      }) do
    attributes =
      Enum.map(state.attributes, fn attribute ->
        %{attribute | primary_key?: attribute.source in keys}
      end)

    %{state | temporal: temporal, attributes: attributes}
  end

  def apply_op(state, %Operation.AddPrimaryKey{}), do: state

  def apply_op(_state, %Operation.AddTemporalForeignKey{attribute: nil}) do
    throw_conflict("AddTemporalForeignKey requires the original logical attribute metadata")
  end

  def apply_op(state, %Operation.AddTemporalForeignKey{attribute: attribute}) do
    replace_in_coll(state, :attributes, &(&1.source == attribute.source), attribute, fn ->
      "AddTemporalForeignKey: attribute #{inspect(attribute.source)} not present"
    end)
  end

  # These renderer operations have their logical state captured by paired attributes.
  def apply_op(state, %Operation.SerialSequenceTransition{}), do: state
  def apply_op(state, %Operation.AddPrimaryKeyDown{}), do: state
  def apply_op(state, %Operation.RemovePrimaryKey{}), do: state
  def apply_op(state, %Operation.RemovePrimaryKeyDown{}), do: state
  def apply_op(state, %Operation.DropForeignKey{}), do: state
  def apply_op(state, %Operation.AlterDeferrability{}), do: state
  def apply_op(state, %Operation.AddReferenceIndex{}), do: state
  def apply_op(state, %Operation.RemoveReferenceIndex{}), do: state

  # =================================================================
  # Collection helpers — `error_msg_fn` is a thunk so we only build the
  # (inspect-heavy) message when the invariant actually fails.
  # =================================================================

  defp add_to_coll(state, key, value, match_fn, error_msg_fn) do
    if Enum.any?(Map.fetch!(state, key), match_fn) do
      throw_conflict(error_msg_fn.())
    end

    state
    |> Map.update!(key, &(&1 ++ [value]))
    |> Map.put(:empty?, false)
  end

  defp remove_from_coll(state, key, match_fn, error_msg_fn) do
    if !Enum.any?(Map.fetch!(state, key), match_fn) do
      throw_conflict(error_msg_fn.())
    end

    Map.update!(state, key, &Enum.reject(&1, match_fn))
  end

  defp replace_in_coll(state, key, match_fn, new_value, error_msg_fn) do
    case Enum.find_index(Map.fetch!(state, key), match_fn) do
      nil ->
        throw_conflict(error_msg_fn.())

      idx ->
        Map.update!(state, key, &List.replace_at(&1, idx, new_value))
    end
  end

  defp same_custom_index?(a, b) do
    Map.get(a, :name) == Map.get(b, :name) and Map.get(a, :fields) == Map.get(b, :fields)
  end

  defp throw_conflict(reason), do: throw({:reducer_error, reason})

  defp maybe_put(state, _key, nil), do: state
  defp maybe_put(state, key, value), do: Map.put(state, key, value)
end
