# SPDX-FileCopyrightText: 2019 ash_postgres contributors <https://github.com/ash-project/ash_postgres/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshPostgres.MigrationGenerator.TenantReferenceOrderTest do
  use ExUnit.Case, async: true
  alias AshPostgres.MigrationGenerator
  alias AshPostgres.MigrationGenerator.Operation
  alias AshPostgres.MigrationGenerator.OperationDeps

  @tag story: "US-APMG-131"
  test "implicit tenant matching waits for the unique index on the complete referenced key" do
    for {column, primary?, match_tenant?} <- [{:id, true, true}, {:external_id, false, false}] do
      attribute = %{
        source: :department_id,
        type: :uuid,
        primary_key?: false,
        default: "nil",
        references: %{
          table: "departments",
          schema: "public",
          destination_attribute: column,
          primary_key?: primary?,
          match_tenant?: match_tenant?,
          match_with: %{scope_id: :run_id},
          multitenancy: %{strategy: :attribute, attribute: :org_id}
        }
      }

      multitenancy = %{strategy: :attribute, attribute: :tenant_id}

      index = %Operation.AddUniqueIndex{
        table: "departments",
        schema: nil,
        identity: %{keys: [column, :run_id]},
        multitenancy: %{strategy: :attribute, attribute: :org_id}
      }

      consumers = [
        %Operation.AddAttribute{
          table: "members",
          attribute: attribute,
          multitenancy: multitenancy
        },
        %Operation.AlterAttribute{
          table: "members",
          old_attribute: %{source: :department_id},
          new_attribute: attribute,
          multitenancy: multitenancy
        }
      ]

      columns = Enum.sort([column, :org_id, :run_id])
      fact = {:unique_index_created, {"public", "departments", columns}}
      assert fact in OperationDeps.provides(index)

      for consumer <- consumers do
        assert fact in OperationDeps.requires(consumer)

        assert {:column_ready, {"public", "members", :tenant_id}} in OperationDeps.requires(
                 consumer
               )

        assert MigrationGenerator.toposort_operations([consumer, index]) == [index, consumer]
      end
    end
  end
end
