# frozen_string_literal: true

module Scimable
  module Protocol
    module Patch
      # Internal, pure preparation after strict parsing. This preserves the
      # mount's existing trusted Okta route-ID normalization; no persistence.
      module Preparation
        module_function

        def normalize(changeset, resource_type:, core:, echoed_group_id:)
          # Only the authenticated Okta Group HTTP seam supplies the trusted route ID.
          # Normalize the observed pathless replace shape after strict parser validation.
          if resource_type == "Group" && !echoed_group_id.nil?
            operations = changeset.operations.map do |operation|
              value = operation.value
              # Okta sends a non-authoritative display label alongside the member ID.
              # Keep membership resolution scoped to value and discard only the
              # observed, bounded label on an unfiltered add to the core members.
              path = operation.path
              if operation.verb == :add && path.instance_of?(Path) && !path.selector &&
                  path.resolution.schema_id == core && path.resolution.segments == ["members"] &&
                  value.is_a?(Array)
                members = value.map do |member|
                  next member unless member.is_a?(Hash) && member.keys.map(&:downcase).sort == %w[display value]

                  label = member.fetch(member.keys.find { |name| name.casecmp?("display") })
                  GroupWire.validate_display(label)
                  member.except(member.keys.find { |name| name.casecmp?("display") }).freeze
                end.freeze
                next Operation.new(operation.verb, path, members)
              end
              next operation unless operation.verb == :replace && operation.path.nil? &&
                value.is_a?(Hash) && value.keys.map(&:downcase).sort == %w[displayname id]

              key = value.keys.find { |name| name.casecmp?("id") }
              Patch.invalid!("mutability") unless value.fetch(key).is_a?(String) && value.fetch(key) == echoed_group_id
              Operation.new(operation.verb, operation.path, value.except(key).freeze)
            end.freeze
            changeset = ChangeSet.new(operations)
          end
          changeset
        end
      end

      private_constant :Preparation
    end
  end
end
