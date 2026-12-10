# frozen_string_literal: true

require "scimable"

module Scimable
  module Testing
    # Opt-in Minitest contract for the experimental normalized group adapter.
    # Run only against disposable host fixtures. No database setup is implied.
    module GroupAdapterContract
      def test_scimable_contract_scoped_group_reads
        primary, tenant, directory = contract_scopes
        rows = [primary, tenant, directory].map { |scope| contract_create(scope) }
        [primary, tenant, directory].zip(rows).each do |scope, own|
          assert_equal [own], contract_call(scope, :list)
          assert_equal own, contract_call(scope, :fetch, id: own.fetch(:id))
          (rows - [own]).each do |other|
            assert_raises(contract_fixture.fetch(:not_found)) do
              contract_call(scope, :fetch, id: other.fetch(:id))
            end
          end
        end
      end

      def test_scimable_contract_scope_is_a_value_not_object_identity
        primary = contract_scopes.first
        row = contract_create(primary)
        equivalent = Scope.new(tenant_key: primary.tenant_key, directory_key: primary.directory_key)
        assert_equal row, contract_call(equivalent, :fetch, id: row.fetch(:id))
        assert_equal [row], contract_call(equivalent, :list)
      end

      def test_scimable_contract_rejects_missing_scope
        primary = contract_scopes.first
        own = contract_create(primary)
        id = own.fetch(:id)
        { list: {}, fetch: { id: id }, create: { payload: { display_name: "New" } },
          replace: { id: id, payload: { display_name: "Changed" } },
          patch: { id: id, payload: { display_name: "Changed" } }, remove: { id: id } }.each do |operation, args|
          assert_raises(InvalidScope) { contract_call(nil, operation, **args) }
        end
        assert_equal [own], contract_call(primary, :list)
      end

      def test_scimable_contract_cross_scope_writes_are_rejected
        primary, tenant, directory = contract_scopes
        own = contract_create(primary)
        [tenant, directory].each do |scope|
          other = contract_create(scope)
          %i[replace patch remove].each do |operation|
            payload = operation == :remove ? nil : { display_name: "Changed" }
            assert_raises(contract_fixture.fetch(:not_found)) do
              contract_call(scope, operation, id: own.fetch(:id), payload: payload)
            end
          end
          assert_equal [other], contract_call(scope, :list)
        end
        assert_equal [own], contract_call(primary, :list)
        assert_equal own, contract_call(primary, :fetch, id: own.fetch(:id))
      end

      def test_scimable_contract_member_references_are_scoped
        primary, tenant, directory = contract_scopes
        members = contract_fixture.fetch(:members)
        own = contract_create(primary)
        [[tenant, :foreign], [directory, :sibling]].each do |scope, key|
          id = members.fetch(key)
          assert_equal [id], contract_create(scope, members: [id]).fetch(:member_ids)
          assert_raises(InvalidRequest) { contract_create(primary, members: [id]) }
          assert_raises(InvalidRequest) do
            contract_call(primary, :patch, id: own.fetch(:id), payload: { add: [id] })
          end
          assert_raises(InvalidRequest) do
            contract_call(primary, :replace, id: own.fetch(:id), payload: { display_name: "Changed", member_ids: [id] })
          end
          assert_equal own, contract_call(primary, :fetch, id: own.fetch(:id))
        end
        assert_equal [own], contract_call(primary, :list)
      end

      def test_scimable_contract_batch_rejection_leaves_state_unchanged
        primary = contract_scopes.first
        own = contract_create(primary)
        members = contract_fixture.fetch(:members)
        before = contract_call(primary, :fetch, id: own.fetch(:id))
        # Keep a detached comparison so an adapter returning mutable state cannot hide a write.
        expected = { id: before.fetch(:id).dup, display_name: before.fetch(:display_name).dup,
                     member_ids: before.fetch(:member_ids).map(&:dup) }
        assert_raises(InvalidRequest) do
          contract_call(primary, :patch, id: own.fetch(:id), payload: { operations: [
            { display_name: "Changed" }, { add: [members.fetch(:local)] }, { add: [members.fetch(:missing)] }
          ] })
        end
        assert_equal expected, contract_call(primary, :fetch, id: own.fetch(:id))
        assert_equal [expected], contract_call(primary, :list)
      end

      def test_scimable_contract_replace_patch_and_delete
        primary = contract_scopes.first
        own = contract_create(primary)
        id = own.fetch(:id)
        local = contract_fixture.fetch(:members).fetch(:local)
        shared = contract_fixture.fetch(:members).fetch(:shared)
        updated = contract_call(primary, :replace, id: id, payload: { display_name: "Renamed", member_ids: [] })
        assert_equal({ id: id, display_name: "Renamed", member_ids: [] }, updated)
        payload = { add: [local, local], remove: [shared] }
        patched = contract_call(primary, :patch, id: id, payload: payload)
        assert_equal({ id: id, display_name: "Renamed", member_ids: [local] }, patched)
        assert_equal patched, contract_call(primary, :patch, id: id, payload: payload)
        assert_equal patched, contract_call(primary, :fetch, id: id)
        assert_equal true, contract_call(primary, :remove, id: id)
        assert_raises(contract_fixture.fetch(:not_found)) { contract_call(primary, :fetch, id: id) }
        assert_empty contract_call(primary, :list)
        # Deleting a group must not delete its users or retire their identifiers.
        assert_equal [local], contract_create(primary, members: [local]).fetch(:member_ids)
      end

      def test_scimable_contract_detached_snapshots
        primary = contract_scopes.first
        members = contract_fixture.fetch(:members)
        name = String.new("Original")
        member = members.fetch(:shared).dup
        own = contract_create(primary, members: [member], name: name)
        id = own.fetch(:id).dup
        name.replace("Changed")
        member.replace("Changed")
        [[own, :display_name], [own, :id]].each do |row, key|
          begin
            row.fetch(key).replace("Changed")
          rescue FrozenError
            # Immutable snapshots are also valid.
          end
        end
        begin
          own.fetch(:member_ids).clear
        rescue FrozenError
        end
        assert_equal({ id: id, display_name: "Original", member_ids: [members.fetch(:shared)] },
                     contract_call(primary, :fetch, id: id))
      end

      private

      def contract_fixture
        @scimable_group_contract_fixture ||= scimable_group_contract_fixture
      end

      def contract_scopes
        scopes = contract_fixture.fetch(:scopes)
        primary, tenant, directory = scopes.values_at(:primary, :foreign_tenant, :sibling_directory)
        assert [primary, tenant, directory].all? { |scope| scope.instance_of?(Scope) }, "Provide three valid scopes"
        refute_equal primary.tenant_key, tenant.tenant_key
        assert_equal primary.directory_key, tenant.directory_key
        assert_equal primary.tenant_key, directory.tenant_key
        refute_equal primary.directory_key, directory.directory_key
        members = contract_fixture.fetch(:members).values_at(:shared, :local, :foreign, :sibling, :missing)
        assert members.all? { |id| id.is_a?(String) && !id.empty? }, "Provide five member identifiers"
        assert_equal members.size, members.uniq.size
        [primary, tenant, directory]
      end

      def contract_create(scope, members: [contract_fixture.fetch(:members).fetch(:shared)], name: "Team")
        contract_call(scope, :create, payload: { display_name: name, member_ids: members })
      end

      def contract_call(scope, operation, id: nil, payload: nil)
        contract_fixture.fetch(:adapter).call(scope: scope, operation: operation, resource_id: id,
          payload: payload, query: nil)
      end
    end
  end
end
