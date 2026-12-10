# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGeneratorUpstreamRefreshTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO
  alias AshPostgres.MigrationGenerator

  @moduletag :migration
  @moduletag :tmp_dir

  defmodule Post do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "posts"

      custom_indexes do
        index ["title"]
      end
    end

    actions do
      defaults([:create, :read])
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:title, :string, public?: true)
    end
  end

  defmodule Comment do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "comments"
    end

    actions do
      defaults([:create, :read])
    end

    attributes do
      uuid_primary_key(:id)
    end

    relationships do
      belongs_to(:post, Post, public?: true)
    end
  end

  defmodule PostWithoutTitle do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "posts"
    end

    actions do
      defaults([:create, :read])
    end

    attributes do
      uuid_primary_key(:id)
    end
  end

  defmodule ManualCreate do
    use Ash.Resource.ManualCreate
    @impl Ash.Resource.ManualCreate
    @spec create(changeset :: Ash.Changeset.t(), opts :: keyword(), context :: map()) ::
            {:ok, struct()}
    def create(changeset, _opts, _context), do: {:ok, Ash.Changeset.apply_attributes(changeset)}
  end

  defmodule ManualPost do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "manual_posts"
      has_synthetic_create? true
    end

    actions do
      create :create do
        manual(ManualCreate)
      end
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:body, :string, allow_nil?: false, public?: true)
    end
  end

  defmodule ManualPostOther do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "manual_posts"
      has_synthetic_create? true
    end

    actions do
      create :create do
        manual(ManualCreate)
      end
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:reason, :string, allow_nil?: false, public?: true)
    end
  end

  defmodule Author do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "authors"
    end

    actions do
      defaults([:create, :read])
    end

    attributes do
      uuid_primary_key(:id)
    end
  end

  defmodule Book do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "books"

      references do
        reference :author, deferrable: :initially
      end
    end

    actions do
      defaults([:create, :read])
    end

    attributes do
      uuid_primary_key(:id)
    end

    relationships do
      belongs_to(:author, Author, public?: true)
    end
  end

  defmodule InitialDomain do
    use Ash.Domain

    resources do
      resource(Post)
      resource(Comment)
    end
  end

  defmodule PostDomain do
    use Ash.Domain

    resources do
      resource(Post)
    end
  end

  defmodule RemovedTitleDomain do
    use Ash.Domain

    resources do
      resource(PostWithoutTitle)
    end
  end

  defmodule ManualDomain do
    use Ash.Domain

    resources do
      resource(ManualPost)
      resource(ManualPostOther)
    end
  end

  defmodule ReferenceDomain do
    use Ash.Domain

    resources do
      resource(Author)
      resource(Book)
    end
  end

  defmodule Department do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "departments"
    end

    actions do
      defaults([:create, :read])
    end

    multitenancy do
      strategy(:attribute)
      attribute(:org_id)
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:org_id, :uuid, allow_nil?: false)
      attribute(:run_id, :uuid, allow_nil?: false)
    end

    identities do
      identity(:scope, [:run_id, :id])
    end
  end

  defmodule Member do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

    postgres do
      repo AshPostgres.TestRepo
      table "members"

      references do
        reference :department, match_tenant?: true, match_with: [scope_id: :run_id]
      end
    end

    actions do
      defaults([:create, :read])
    end

    multitenancy do
      strategy(:attribute)
      attribute(:tenant_id)
    end

    attributes do
      uuid_primary_key(:id)
      attribute(:tenant_id, :uuid, allow_nil?: false)
      attribute(:scope_id, :uuid, allow_nil?: false)
    end

    relationships do
      belongs_to(:department, Department, allow_nil?: false)
    end
  end

  defmodule CompositeDomain do
    use Ash.Domain

    resources do
      resource(Department)
      resource(Member)
    end
  end

  setup %{tmp_dir: tmp_dir} do
    %{
      snapshot_path: Path.join(tmp_dir, "snapshots"),
      migration_path: Path.join(tmp_dir, "migrations")
    }
  end

  @tag story: "US-APMG-127"
  test "upstream canonical snapshot hashing survives the fork's codec extraction", context do
    generate(InitialDomain, context)
    files = Path.wildcard("#{context.snapshot_path}/test_repo/{posts,comments}/*.json")
    assert [_, _] = files

    for file <- files do
      {hash, snapshot} =
        file |> File.read!() |> Jason.decode!(objects: :ordered_objects) |> Access.pop("hash")

      expected = :sha256 |> :crypto.hash(Jason.encode!(snapshot, pretty: true)) |> Base.encode16()
      assert hash == expected
    end
  end

  @tag story: "US-APMG-128"
  test "upstream rollback restores a removed column before its custom index", context do
    generate(PostDomain, context)
    send(self(), {:mix_shell_input, :yes?, true})
    generate(RemovedTitleDomain, context)
    assert [_initial, removal] = migrations(context)
    [up, down] = removal |> File.read!() |> String.split("def down", parts: 2)
    assert {drop_index, _} = :binary.match(up, "drop_if_exists index(:posts, [\"title\"]")
    assert {remove_column, _} = :binary.match(up, "remove :title")
    assert drop_index < remove_column
    assert {add_column, _} = :binary.match(down, "add :title, :text")
    assert {create_index, _} = :binary.match(down, "create index(:posts, [\"title\"]")
    assert add_column < create_index
  end

  @tag story: "US-APMG-129"
  test "upstream manual-create shared tables preserve nullable columns", context do
    generate(ManualDomain, context)
    contents = Enum.map_join(migrations(context), "\n", &File.read!/1)
    assert contents =~ ~r/add :body, :text(?:\s|$)/
    assert contents =~ ~r/add :reason, :text(?:\s|$)/
    refute contents =~ ~r/add :body, :text, null: false/
    refute contents =~ ~r/add :reason, :text, null: false/
  end

  @tag story: "US-APMG-130"
  test "upstream new deferrable references roll back without altering dropped constraints",
       context do
    generate(ReferenceDomain, context)
    assert [file] = migrations(context)
    [up, down] = file |> File.read!() |> String.split("def down", parts: 2)

    assert up =~
             ~S{ALTER TABLE books ALTER CONSTRAINT books_author_id_fkey DEFERRABLE INITIALLY DEFERRED}

    refute down =~ "ALTER CONSTRAINT"
  end

  @tag story: "US-APMG-132"
  test "canonical hashing occurs after composite reference normalization", context do
    generate(CompositeDomain, context)
    assert [file] = Path.wildcard("#{context.snapshot_path}/test_repo/members/*.json")

    {hash, snapshot} =
      file |> File.read!() |> Jason.decode!(objects: :ordered_objects) |> Access.pop("hash")

    expected = :sha256 |> :crypto.hash(Jason.encode!(snapshot, pretty: true)) |> Base.encode16()
    assert hash == expected
    contents = Enum.map_join(migrations(context), "\n", &File.read!/1)
    assert {unique_index, _} = :binary.match(contents, "create unique_index(:departments")
    assert {foreign_key, _} = :binary.match(contents, "references(:departments")
    assert unique_index < foreign_key
    assert contents =~ "tenant_id: :org_id"
    assert contents =~ "scope_id: :run_id"
  end

  defp generate(domain, context) do
    capture_io(fn ->
      MigrationGenerator.generate(domain,
        snapshot_path: context.snapshot_path,
        migration_path: context.migration_path,
        quiet: true,
        format: false,
        name: "migrate_resources_refresh_#{length(migrations(context))}",
        auto_name: true
      )
    end)
  end

  defp migrations(context) do
    Path.wildcard("#{context.migration_path}/**/*_migrate_resources*.exs")
    |> Enum.reject(&String.contains?(&1, "extensions"))
    |> Enum.sort()
  end
end
