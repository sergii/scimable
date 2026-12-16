# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Internal built-in resource write seam. Storage owns the authenticated
    # transaction, directory lock, dispatch and after-write hook. No independent
    # transaction or externally callable write API is introduced here.
    module StorageWrites
      private

      def write(r, keys, op, id, payload)
        record = op == :create ? nil : find(r, keys, id)
        old = snapshot(r, keys, record).except(:timestamps) if record
        id ||= SecureRandom.uuid
        proposed = plan_mutation(r, keys, old, op, id, payload)
        attrs = write_attributes(r, keys, old, id, proposed)
        changed = !record || attrs.any? { |key, value| record.public_send(key) != value }
        changed ||= r.kind == :groups && old.fetch(:member_ids).sort != proposed.fetch(:member_ids).sort
        attrs.merge!(timestamp_changes(r.kind, record, changed: changed))
        if record
          record.update!(attrs)
        else
          record = r.model.unscoped.create!(keys.merge(attrs).merge(r.id => id))
        end
        sync_members(keys, id, proposed.fetch(:member_ids)) if r.kind == :groups
        snapshot(r, keys, find(r, keys, id))
      end

      def write_attributes(r, keys, old, id, proposed)
        name = proposed.fetch(label(r))
        raise InvalidRequest unless name.is_a?(String) && name.valid_encoding? && !name.strip.empty? && name.bytesize <= 1024 && !name.match?(/[[:cntrl:]]/)
        attrs = { r.label => name, r.folded_label => fold(name) }
        if r.kind == :users
          active = proposed[:active]
          unless active.equal?(true) || active.equal?(false) || (@allow_unassigned_active && active.nil?)
            raise Protocol::WireError.new("Active assignment required by storage", scim_type: "mutability")
          end
          # Unassignment removes access just like explicit deactivation. The host
          # must grant access only for active == true; never default nil to true.
          guard_deprovision(keys, :deactivate) if old && old[:active].equal?(true) && !active.equal?(true)
          attrs[r.active] = active
          attrs[r.external_id] = UserData::WIRE.attribute("externalId", proposed[:external_id]) if r.external_id
          if r.profile
            wire = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
            attrs[r.profile] = wire.to_h { |key, value| [key, Protocol::UserProfileAttributes.normalize(key, value)] }.compact
          end
          unless r.profile_columns.empty?
            wire = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
            attrs.merge!(mapped_profile_changes(r, wire))
          end
          attrs.merge!(enterprise_columns(r, keys, id, proposed)) if r.enterprise
          attrs[r.extensions] = @custom_extensions.normalize(proposed.fetch(:extensions, {})) if r.extensions
        end
        attrs
      end

      def sync_members(keys, group_id, ids)
        rows = relation(@membership, keys).where(group_id: group_id)
        previous = rows.pluck(:user_id)
        rows.where(user_id: previous - ids).delete_all
        (ids - previous).each do |id|
          raise InvalidRequest, "Group membership limit exceeded" if relation(@membership, keys).where(user_id: id).count >= Storage::MAX_MEMBERS
          @membership.unscoped.create!(keys.merge(group_id: group_id, user_id: id))
        end
      end
    end

    private_constant :StorageWrites
  end
end
