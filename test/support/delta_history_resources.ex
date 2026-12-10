# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.Test.DeltaHistory do
  @moduledoc false
  # Resources for the delta-chain stories (US-APMG-133, US-APMG-134). None of them touches a
  # database: the generator reads them and writes under a case-owned path.
  #
  # Every version is an immutable module, so one chain can be built step by step through the
  # real generator. The fixtures under test/fixtures/delta_history/at-the-pin were written by the
  # generator as it stood at 4aaffb5c6306, from these same modules.

  # The five shapes of the consumer chain that exposed the digest defect, each under a name of
  # this fork's own: an attribute-tenant table with a scoped identity (workflow_executions); a
  # self-referencing tenant-matching composite reference with all-tenant custom indexes
  # (workflow_execution_steps); two composite references into one table (workflow_phase_edges); a
  # tenant column inside the unique key (env_environments); and a plain attribute-tenant table
  # (workflow_checkout_grants).
  defmodule Shapes do
    @moduledoc false

    defmodule Run do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "digest_runs"
        repo AshPostgres.TestRepo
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
        attribute(:name, :string, public?: true)
      end

      identities do
        identity(:scoped_id, [:id])
      end
    end

    defmodule Step do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "digest_steps"
        repo AshPostgres.TestRepo

        references do
          reference :run, match_tenant?: true

          reference :parent_step,
            match_tenant?: true,
            match_with: [run_id: :run_id]
        end

        custom_indexes do
          index [:run_id, :parent_step_id, :id], all_tenants?: true
          index [:run_id, :id], all_tenants?: true
        end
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
        attribute(:key, :string, allow_nil?: false, public?: true)
      end

      identities do
        identity(:unique_key, [:run_id, :key])
        identity(:scoped_id, [:run_id, :id])
      end

      relationships do
        belongs_to(:run, Run, allow_nil?: false, public?: true)
        belongs_to(:parent_step, __MODULE__, allow_nil?: true, public?: true)
      end
    end

    defmodule Edge do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "digest_edges"
        repo AshPostgres.TestRepo

        references do
          reference :run, match_tenant?: true

          reference :source_step,
            match_tenant?: true,
            match_with: [run_id: :run_id]

          reference :target_step,
            match_tenant?: true,
            match_with: [run_id: :run_id]
        end

        custom_indexes do
          index [:run_id, :source_step_id, :source_phase], all_tenants?: true
          index [:run_id, :target_step_id, :target_phase], all_tenants?: true
        end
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
        attribute(:source_phase, :string, allow_nil?: false, public?: true)
        attribute(:target_phase, :string, allow_nil?: false, public?: true)
      end

      identities do
        identity(
          :unique_edge,
          [:run_id, :source_step_id, :source_phase, :target_step_id, :target_phase]
        )
      end

      relationships do
        belongs_to(:run, Run, allow_nil?: false, public?: true)
        belongs_to(:source_step, Step, allow_nil?: false, public?: true)
        belongs_to(:target_step, Step, allow_nil?: false, public?: true)
      end
    end

    defmodule Environment do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "digest_environments"
        repo AshPostgres.TestRepo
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
        attribute(:scope_key, :string, allow_nil?: false, public?: true)
        attribute(:state, :string, public?: true)
      end

      identities do
        identity(:scope_identity, [:tenant_id, :scope_key])
      end
    end

    defmodule Grant do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "digest_grants"
        repo AshPostgres.TestRepo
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
        attribute(:subject, :string, allow_nil?: false, public?: true)
        create_timestamp(:minted_at)
      end
    end

    defmodule Domain do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(Run)
        resource(Step)
        resource(Edge)
        resource(Environment)
        resource(Grant)
      end
    end
  end

  # A chain built through four versions. history_runs changes in each step after the first and
  # is the full chain; history_tags never changes; history_notes changes once.
  defmodule Chain do
    @moduledoc false

    defmodule RunsV1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_runs"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
      end
    end

    defmodule RunsV2 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_runs"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:body, :string, public?: true)
      end
    end

    defmodule RunsV3 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_runs"
        repo AshPostgres.TestRepo

        custom_indexes do
          index [:body]
        end
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, allow_nil?: false, public?: true)
        attribute(:body, :string, public?: true)
      end

      identities do
        identity(:unique_title, [:title])
      end
    end

    defmodule RunsV4 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_runs"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, allow_nil?: false, public?: true)
        attribute(:archived, :boolean, public?: true)
      end

      identities do
        identity(:unique_title, [:title])
      end
    end

    defmodule RunsV5 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_runs"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, allow_nil?: false, public?: true)
        attribute(:archived, :boolean, public?: true)
        attribute(:note, :string, public?: true)
      end

      identities do
        identity(:unique_title, [:title])
      end
    end

    defmodule TagsV1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_tags"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:name, :string, public?: true)
      end
    end

    defmodule TagsV5 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_tags"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:name, :string, public?: true)
        attribute(:color, :string, public?: true)
      end
    end

    defmodule NotesV1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_notes"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:text, :string, public?: true)
      end
    end

    defmodule NotesV3 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_notes"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:text, :string, allow_nil?: false, public?: true)
      end
    end

    defmodule NotesV5 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_notes"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:text, :string, allow_nil?: false, public?: true)
        attribute(:author, :string, public?: true)
      end
    end

    defmodule DomainV1 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(RunsV1)
        resource(TagsV1)
        resource(NotesV1)
      end
    end

    defmodule DomainV2 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(RunsV2)
        resource(TagsV1)
        resource(NotesV1)
      end
    end

    defmodule DomainV3 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(RunsV3)
        resource(TagsV1)
        resource(NotesV3)
      end
    end

    defmodule DomainV4 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(RunsV4)
        resource(TagsV1)
        resource(NotesV3)
      end
    end

    defmodule DomainV5 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(RunsV5)
        resource(TagsV5)
        resource(NotesV5)
      end
    end

    # Only history_tags survives: history_runs and history_notes become orphans, and the drop
    # prompt for each is answered "no".
    defmodule TagsOnlyDomain do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(TagsV1)
      end
    end
  end

  # A table renamed, with one more attribute so that the delta carries more than the rename.
  defmodule Rename do
    @moduledoc false

    defmodule OldV1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_rename_old"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:body, :string, public?: true)
      end
    end

    defmodule NewV2 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_rename_new"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:body, :string, public?: true)
        attribute(:subject, :string, public?: true)
      end
    end

    defmodule DomainV1 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(OldV1)
      end
    end

    defmodule DomainV2 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(NewV2)
      end
    end
  end

  # A table moved into a schema, with one more attribute.
  defmodule Move do
    @moduledoc false

    defmodule V1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_move_messages"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:body, :string, public?: true)
      end
    end

    defmodule V2 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_move_messages"
        schema "digest_moved"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:body, :string, public?: true)
        attribute(:read_at, :utc_datetime, public?: true)
      end
    end

    defmodule DomainV1 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(V1)
      end
    end

    defmodule DomainV2 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(V2)
      end
    end
  end

  # Two branches off one table. history_branches starts as Base; branch A
  # advances twice (A1, A2); branch B advances once (B1); Merged is what a merge
  # of the two holds; Next is a real change made after that merge. ClashText and
  # ClashCount are two branches that add the same attribute incompatibly.
  defmodule Branches do
    @moduledoc false

    defmodule Base do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
      end
    end

    defmodule A1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:body, :string, public?: true)
      end
    end

    defmodule A2 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:body, :string, public?: true)
        attribute(:archived, :boolean, public?: true)
      end
    end

    defmodule B1 do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:tags, :string, public?: true)
      end
    end

    defmodule Merged do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:body, :string, public?: true)
        attribute(:archived, :boolean, public?: true)
        attribute(:tags, :string, public?: true)
      end
    end

    defmodule Next do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:body, :string, public?: true)
        attribute(:archived, :boolean, public?: true)
        attribute(:tags, :string, public?: true)
        attribute(:note, :string, public?: true)
      end
    end

    defmodule ClashText do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:note, :string, public?: true)
      end
    end

    defmodule ClashCount do
      @moduledoc false

      use Ash.Resource, domain: nil, data_layer: AshPostgres.DataLayer

      postgres do
        table "history_branches"
        repo AshPostgres.TestRepo
      end

      actions do
        defaults([:create, :read])
      end

      attributes do
        uuid_primary_key(:id)
        attribute(:title, :string, public?: true)
        attribute(:note, :integer, public?: true)
      end
    end

    defmodule BaseDomain do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(Base)
      end
    end

    defmodule DomainA1 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(A1)
      end
    end

    defmodule DomainA2 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(A2)
      end
    end

    defmodule DomainB1 do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(B1)
      end
    end

    defmodule DomainMerged do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(Merged)
      end
    end

    defmodule DomainNext do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(Next)
      end
    end

    defmodule DomainClashText do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(ClashText)
      end
    end

    defmodule DomainClashCount do
      @moduledoc false

      use Ash.Domain

      resources do
        resource(ClashCount)
      end
    end
  end
end
