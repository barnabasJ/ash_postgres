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
      defaults [:create, :read]
    end
    attributes do
      uuid_primary_key :id
      attribute :title, :string, public?: true
    end
  end

  defmodule Comment do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer
    postgres do
      repo AshPostgres.TestRepo
      table "comments"
    end
    actions do
      defaults [:create, :read]
    end
    attributes do
      uuid_primary_key :id
    end
    relationships do
      belongs_to :post, Post, public?: true
    end
  end

  defmodule PostWithoutTitle do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer
    postgres do
      repo AshPostgres.TestRepo
      table "posts"
    end
    actions do
      defaults [:create, :read]
    end
    attributes do
      uuid_primary_key :id
    end
  end

  defmodule ManualCreate do
    use Ash.Resource.ManualCreate
    @impl Ash.Resource.ManualCreate
    @spec create(changeset :: Ash.Changeset.t(), opts :: keyword(), context :: map()) :: {:ok, struct()}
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
        manual ManualCreate
      end
    end
    attributes do
      uuid_primary_key :id
      attribute :body, :string, allow_nil?: false, public?: true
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
        manual ManualCreate
      end
    end
    attributes do
      uuid_primary_key :id
      attribute :reason, :string, allow_nil?: false, public?: true
    end
  end

  defmodule Author do
    use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer
    postgres do
      repo AshPostgres.TestRepo
      table "authors"
    end
    actions do
      defaults [:create, :read]
    end
    attributes do
      uuid_primary_key :id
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
      defaults [:create, :read]
    end
    attributes do
      uuid_primary_key :id
    end
    relationships do
      belongs_to :author, Author, public?: true
    end
  end

  setup %{tmp_dir: tmp_dir} do
    %{snapshot_path: Path.join(tmp_dir, "snapshots"), migration_path: Path.join(tmp_dir, "migrations")}
  end

  test "upstream canonical snapshot hashing survives the fork's codec extraction", context do
    generate([Post, Comment], context)
    files = Path.wildcard("#{context.snapshot_path}/test_repo/{posts,comments}/*.json")
    assert [_, _] = files
    for file <- files do
      {hash, snapshot} = file |> File.read!() |> Jason.decode!(objects: :ordered_objects) |> Access.pop("hash")
      assert hash == :sha256 |> :crypto.hash(Jason.encode!(snapshot, pretty: true)) |> Base.encode16()
    end
  end

  test "upstream rollback restores a removed column before its custom index", context do
    generate([Post], context)
    send(self(), {:mix_shell_input, :yes?, true})
    generate([PostWithoutTitle], context)
    assert [_initial, removal] = migrations(context)
    [up, down] = removal |> File.read!() |> String.split("def down", parts: 2)
    assert {drop_index, _} = :binary.match(up, "drop_if_exists index(:posts, [\"title\"]")
    assert {remove_column, _} = :binary.match(up, "remove :title")
    assert drop_index < remove_column
    assert {add_column, _} = :binary.match(down, "add :title, :text")
    assert {create_index, _} = :binary.match(down, "create index(:posts, [\"title\"]")
    assert add_column < create_index
  end

  test "upstream manual-create shared tables preserve nullable columns", context do
    generate([ManualPost, ManualPostOther], context)
    contents = Enum.map_join(migrations(context), "\n", &File.read!/1)
    assert contents =~ ~r/add :body, :text(?:\s|$)/
    assert contents =~ ~r/add :reason, :text(?:\s|$)/
    refute contents =~ ~r/add :body, :text, null: false/
    refute contents =~ ~r/add :reason, :text, null: false/
  end

  test "upstream new deferrable references roll back without altering dropped constraints", context do
    generate([Author, Book], context)
    assert [file] = migrations(context)
    [up, down] = file |> File.read!() |> String.split("def down", parts: 2)
    assert up =~ ~S{ALTER TABLE books ALTER CONSTRAINT books_author_id_fkey DEFERRABLE INITIALLY DEFERRED}
    refute down =~ "ALTER CONSTRAINT"
  end

  defp generate(resources, context) do
    capture_io(fn ->
      MigrationGenerator.generate(resources, snapshot_path: context.snapshot_path,
        migration_path: context.migration_path, quiet: true, format: false, auto_name: true)
    end)
  end

  defp migrations(context) do
    Path.wildcard("#{context.migration_path}/**/*_migrate_resources*.exs")
    |> Enum.reject(&String.contains?(&1, "extensions"))
    |> Enum.sort()
  end
end
