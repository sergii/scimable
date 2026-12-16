# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Internal mutation preparation, called against the locked scoped snapshot.
    # The existing member resolver and trusted profile hook can perform reads
    # or host work. This is not a pure or standalone public mutation API.
    module StorageMutationPlanning
      private

      def plan_mutation(r, keys, old, op, id, payload)
        proposed = if r.kind == :users
          user_change(old, op, id, payload)
        else
          group_change(keys, old, op, id, payload)
        end
        if r.kind == :users
          # PUT omission preserves assigned immutable fields. PATCH is checked by
          # the mount registry per operation, then again after trusted mapping.
          if op == :replace && old
            @immutable_profile_attributes.each do |name|
              key = UserData::ROOT.fetch(name)
              proposed[key] = old[key] if !payload.key?(key) && old.key?(key)
            end
          end
          proposed = map_user_profile(keys, op, id, proposed)
          if old
            @immutable_profile_attributes.each do |name|
              key = UserData::ROOT.fetch(name)
              next if old[key].nil? || proposed[key] == old[key]
              raise Protocol::WireError.new("Immutable profile attribute", scim_type: "mutability")
            end
          end
        end
        proposed
      end

      # Trusted profile mapping may only change explicitly mapped profile fields.
      # Identity, active state, references, and memberships are never hook outputs.
      def map_user_profile(keys, op, id, proposed)
        hook = @lifecycle[:users]&.map_write
        return proposed unless hook
        profile = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
        mapped = hook.call(scope: Scope.new(**keys), operation: op, resource_id: id.dup.freeze,
          profile: JSON.parse(JSON.generate(profile)))
        normalized = Protocol::UserProfileAttributes.canonical(mapped, Protocol::UserProfileAttributes::KEYS)
        normalized = normalized.to_h { |key, value| [key, Protocol::UserProfileAttributes.normalize(key, value)] }.compact
        native = UserData.from_wire(normalized)
        proposed.except(*Protocol::UserProfileAttributes::KEYS.map { |key| UserData::ROOT.fetch(key) }).merge(native)
      end

      def user_change(old, op, id, payload)
        row = case op
        when :create then payload.merge(id: id)
        when :replace
          replacement = UserData.apply_replacement(old, payload, allow_unassigned_active: @allow_unassigned_active)
          replacement[:extensions] = payload.fetch(:extensions, {}) if @users.extensions
          replacement
        when :patch
          if payload.key?(:mutation)
            mutation = payload.fetch(:mutation)
            raise InvalidRequest unless mutation.instance_of?(Protocol::Patch::Application::Prepared) && mutation.resource_type == "User"
            schemas = [Protocol::UserWire::USER]
            schemas << Protocol::EnterpriseUserAttributes::URN if old[:enterprise]
            doc = UserData.to_wire(old.except(:group_ids)).merge("schemas" => schemas,
              "groups" => old.fetch(:group_ids).map { |gid| { "value" => gid, "type" => "direct" } })
            extensions = old.fetch(:extensions, {})
            doc["schemas"].concat(extensions.keys)
            doc.merge!(extensions)
            result = mutation.apply(snapshot: doc).snapshot
            row = UserData.from_wire(result)
            row[:extensions] = @custom_extensions.normalize(result.slice(*@custom_extensions.ids)) if @users.extensions
            row
          else
            UserData.apply_patch(old, payload, allow_unassigned_active: @allow_unassigned_active)
          end
        end
        allowed = %i[id user_name active group_ids]
        allowed += [:external_id] if @users.external_id
        allowed += [:enterprise] if @users.enterprise
        allowed += [:extensions] if @users.extensions
        allowed += Protocol::UserProfileAttributes::KEYS.map { |key| UserData::ROOT.fetch(key) } if @users.profile_enabled?
        raise InvalidRequest unless (row.keys - allowed).empty? && row[:id] == id
        row
      end

      def group_change(keys, old, op, id, payload)
        scope = Scope.new(**keys)
        planner = GroupChanges.new(resolve_member: member_resolver(keys))
        if op == :patch && payload.key?(:mutation)
          mutation = payload.fetch(:mutation)
          raise InvalidRequest unless mutation.instance_of?(Protocol::Patch::Application::Prepared) && mutation.resource_type == "Group"
          doc = JSON.parse(JSON.generate(Protocol::GroupWire.resource(old))).except("meta")
          result = mutation.apply(snapshot: doc).snapshot
          payload = Protocol::GroupWire.replacement(result.except("id"))
          op = :replace
        end
        op == :patch ? planner.patch(scope: scope, original: old, payload: payload) :
          planner.replacement(scope: scope, id: id, payload: payload, current: old ? old.fetch(:member_ids) : [])
      end
    end

    private_constant :StorageMutationPlanning
  end
end
