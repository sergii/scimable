# frozen_string_literal: true

# Disposable independent-checker host. This is deliberately not packaged.
module GenericProbeHost
  def generic_transaction(scope:, **)
    @lock.synchronize do
      before = @state.deep_dup
      begin
        yield
      rescue Exception
        @state = before
        raise
      end
    end
  end

  def generic_users(**args)
    generic_dispatch(:users, **args)
  end

  def generic_groups(**args)
    generic_dispatch(:groups, **args)
  end

  private

  def generic_dispatch(kind, scope:, operation:, resource_id:, payload:, query:)
    @lock.synchronize do
      key = [scope.tenant_key, scope.directory_key]
      staged = (@state[key] || { users: {}, groups: {} }).deep_dup
      rows = staged.fetch(kind)
      type = kind == :users ? "User" : "Group"
      case operation
      when :list
        raise Scimable::InvalidRequest unless query.instance_of?(Scimable::FilterListQuery) && query.resource_type == type
        warn "GENERIC_FILTER #{type}"
        matched = rows.values.select do |row|
          query.plan.match?(generic_document(kind, row, staged, projected: true))
        end.sort_by { |row| row.fetch(kind == :users ? "id" : :id) }
        page = matched.slice(query.start_index - 1, query.count) || []
        return Scimable::ListResult.new(rows: page.map { |row| native_snapshot(kind, row, staged) }, total_results: matched.size)
      when :patch
        mutation = payload.fetch(:mutation)
        raise Scimable::InvalidRequest unless mutation.instance_of?(Scimable::Protocol::Patch::Application::Prepared) && mutation.resource_type == type
        warn "GENERIC_PATCH #{type}"
        old = rows.fetch(resource_id) { raise Scimable::NotFound }
        result = mutation.apply(snapshot: generic_document(kind, old, staged, projected: false)).snapshot
        if kind == :users
          unless result.key?("active") || ENV["SCIMABLE_TEST_OPTIONAL_ACTIVE"] == "1"
            Scimable::Protocol::GroupWire.fail_wire("Host requires lifecycle assignment", "mutability")
          end
          updated = Scimable::Protocol::UserWire.replacement(result.except("id"), external_ids: true,
            profile_attributes: true, enterprise_attributes: true, default_active: false,
            reference_root: "/identity/scim/Users",
            allow_unassigned_active: ENV["SCIMABLE_TEST_OPTIONAL_ACTIVE"] == "1").merge("id" => resource_id)
          raise Scimable::Conflict if rows.any? { |other, row| other != resource_id && row.fetch("userName").casecmp?(updated.fetch("userName")) }
          manager = updated.dig(UnifiedMountHost::ENTERPRISE, "manager", "value")
          raise Scimable::InvalidRequest if manager && (manager == resource_id || !rows.key?(manager))
        else
          changes = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) { staged.fetch(:users).key?(member_id) })
          normalized = Scimable::Protocol::GroupWire.replacement(result.except("id"), external_ids: true)
          updated = changes.replacement(scope: scope, id: resource_id, payload: normalized.except(:external_id),
            current: old.fetch(:member_ids)).merge(external_id: validate_external_id(normalized[:external_id]))
        end
        rows[resource_id] = updated
        @state[key] = staged.deep_dup
        native_snapshot(kind, updated, staged)
      else
        raise Scimable::InvalidRequest
      end
    end
  end

  def native_snapshot(kind, row, staged)
    value = snapshot(kind, row, staged)
    kind == :users ? Scimable::UserData.from_wire(value) : value
  end

  def generic_document(kind, row, staged, projected:)
    if kind == :groups
      document = Scimable::Protocol::GroupWire.resource(row, collection_path: "/identity/scim/Groups")
      document = JSON.parse(JSON.generate(document))
      return projected ? document : document.except("meta")
    end
    document = row.deep_dup
    extension = UnifiedMountHost::ENTERPRISE
    document["schemas"] = [Scimable::Protocol::UserWire::USER]
    document["schemas"] << extension if document.key?(extension)
    if projected
      id = row.fetch("id")
      document["meta"] = { "resourceType" => "User", "location" => "/identity/scim/Users/#{id}" }
      document["groups"] = snapshot(kind, row, staged).fetch("group_ids").map do |group_id|
        { "value" => group_id, "$ref" => "/identity/scim/Groups/#{group_id}", "type" => "direct" }
      end
      manager = document.dig(extension, "manager")
      manager["$ref"] = "/identity/scim/Users/#{manager.fetch('value')}" if manager
    end
    document
  end
end
