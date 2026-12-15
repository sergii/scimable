# frozen_string_literal: true

require_relative "resource_endpoint"
require_relative "../user_data"
require_relative "../protocol/custom_extensions"

module Scimable
  module Rack
    # Host snapshots use native symbol keys; only enabled attributes are exposed.
    class UsersEndpoint < ResourceEndpoint
      Wire = Protocol::UserWire

      def initialize(authentication:, authorize:, adapter:, on_error: nil, unit_of_work: nil, external_ids: false, profile_attributes: false, enterprise_attributes: false, groups_path: nil, allow_unassigned_active: false, filter_adapter: nil, patch_adapter: nil, mutation_journal: nil, versioned: false, sorting: false, cursor_codec: nil, ignore_okta_create_password: false, custom_extensions: [], mapped_profile_paths: nil, immutable_profile_attributes: [])
        unless [external_ids, profile_attributes, enterprise_attributes, allow_unassigned_active, ignore_okta_create_password].all? { |value| value.equal?(true) || value.equal?(false) }
          raise ArgumentError, "Invalid Users endpoint configuration"
        end
        unless groups_path.nil? || (groups_path.is_a?(String) && groups_path.ascii_only? &&
            groups_path.bytesize <= 2048 && /\A(?:\/[A-Za-z0-9_-][A-Za-z0-9_.~-]*)+\z/.match?(groups_path))
          raise ArgumentError, "Invalid Groups collection path"
        end
        super(authentication: authentication, authorize: authorize, adapter: adapter, on_error: on_error, unit_of_work: unit_of_work, filter_adapter: filter_adapter, patch_adapter: patch_adapter, mutation_journal: mutation_journal, versioned: versioned, sorting: sorting, cursor_codec: cursor_codec)
        if mapped_profile_paths
          profile = Protocol::UserProfileAttributes
          supported = profile::STRINGS + profile::COLLECTIONS + profile::NAME_FIELDS.map { |name| "name.#{name}" }
          unless profile_attributes && mapped_profile_paths.is_a?(Array) && mapped_profile_paths.any? &&
              mapped_profile_paths.uniq == mapped_profile_paths && (mapped_profile_paths - supported).empty?
            raise ArgumentError, "Invalid mapped profile paths"
          end
        end
        @mapped_profile_paths = mapped_profile_paths&.map { |path| path.dup.freeze }&.freeze
        unless immutable_profile_attributes.is_a?(Array) && immutable_profile_attributes.uniq == immutable_profile_attributes &&
            (immutable_profile_attributes - Protocol::UserProfileAttributes::STRINGS).empty? &&
            (immutable_profile_attributes.empty? || (profile_attributes && patch_adapter && unit_of_work &&
              (!mapped_profile_paths || (immutable_profile_attributes - mapped_profile_paths).empty?)))
          raise ArgumentError, "Immutable profile attributes require mapped transactional storage and generic PATCH"
        end
        @immutable_profile_attributes = immutable_profile_attributes.map { |name| name.dup.freeze }.freeze
        @custom_extensions = Protocol::CustomExtensions.new(custom_extensions)
        raise ArgumentError, "Custom extensions require a generic PATCH adapter" unless @custom_extensions.empty? || patch_adapter
        @ignore_okta_create_password = ignore_okta_create_password
        @groups_path = groups_path&.dup&.freeze
        @options = { external_ids: external_ids, profile_attributes: profile_attributes, enterprise_attributes: enterprise_attributes, allow_unassigned_active: allow_unassigned_active }.freeze
        configure_protocol("User", discovery_options)
      end

      def discovery_options
        @options.merge(immutable_profile_attributes: @immutable_profile_attributes, mapped_profile_paths: @mapped_profile_paths, custom_extensions: @custom_extensions.schemas, groups_path: @groups_path, generic_filter_adapter: !@filter_gateway.nil?, generic_patch_adapter: !@patch_gateway.nil?, versioned: @versioned, sorting: @sorting, cursor_timeout: @cursor_codec&.ttl).freeze
      end

      # Explicit cycle strategy must re-check the complete resolved create
      # payload, not only the temporary first-phase representation.
      def authorize_cycle_create!(principal:, data:, collection:, shared_transaction:)
        shared_transaction.validate!(@unit_of_work, principal)
        body = @groups_path ? without_read_only_groups(data) : data
        body = without_okta_create_password(body, principal)
        body, extensions = @custom_extensions.split(body)
        payload = UserData.from_wire(Wire.replacement(body, reference_root: collection, **@options))
        payload[:extensions] = extensions unless @custom_extensions.empty?
        raise Forbidden unless @authorize.call(scope: principal.scope, principal: principal, operation: :create,
          resource_id: nil, payload: payload, query: nil).equal?(true)
      end

      private

      def resource_type = :user

      def dispatch_operation(operation, id, query, collection, dispatch, env, principal, shared_transaction: nil)
        projection = projection_for(query)
        query = query.except(*Protocol::AttributeProjection::PARAMETERS) unless %i[list remove].include?(operation)
        case operation
        when :list
          resource_list_response(query, collection, dispatch, principal, projection)
        when :fetch
          Protocol::GroupWire.keys(query, [])
          version_response(200, resource(dispatch.call, collection, expected_id: id), projection, env)
        when :create, :replace, :patch
          Protocol::GroupWire.keys(query, [])
          if operation == :patch && @patch_engine
            return generic_patch_response(id, collection, projection, env, principal, shared_transaction: shared_transaction)
          end
          body = read_body(env)
          body = without_read_only_groups(body) if @groups_path && operation != :patch
          body = without_okta_create_password(body, principal) if operation == :create
          body = without_okta_echoed_meta(body, principal) if operation == :replace
          reject_group_patch(body) if @groups_path && operation == :patch
          body, extensions = @custom_extensions.split(body) unless operation == :patch
          validate_mapped_profile!(body) if @mapped_profile_paths && operation != :patch
          if operation == :replace && !@immutable_profile_attributes.empty?
            explicit = Protocol::UserProfileAttributes.canonical(body, @immutable_profile_attributes, strict: false)
            if explicit.any? { |name, value| Protocol::UserProfileAttributes.normalize(name, value).nil? }
              Wire.fail_wire("Immutable profile attribute cannot be explicitly cleared", "mutability")
            end
          end
          payload = if operation == :patch
            Wire.patch(body, expected_id: id, reference_root: collection, **@options,
              accept_string_active: %i[legacy entra_id].include?(principal.compatibility_profile))
          else
            Wire.replacement(body, expected_id: id, reference_root: collection, **@options)
          end
          native_payload = operation == :patch ? UserData.patch_from_wire(payload) : UserData.from_wire(payload)
          native_payload[:extensions] = extensions unless @custom_extensions.empty? || operation == :patch
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            document = resource(dispatch.call(payload: native_payload), collection, expected_id: id)
            headers = operation == :create ? { "location" => document.fetch("meta").fetch("location") } : {}
            version_response(operation == :create ? 201 : 200, document, projection, env, headers)
          end
        when :remove
          Protocol::GroupWire.keys(query, [])
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            dispatch.call
            [204, { "cache-control" => "no-store" }, []]
          end
        end
      end

      def validate_mapped_profile!(body)
        profile = Protocol::UserProfileAttributes
        fields = profile.canonical(body, profile::KEYS, strict: false)
        paths = fields.flat_map do |name, value|
          if name == "name"
            unless value.nil?
              next profile.canonical(value, profile::NAME_FIELDS).keys.map { |child| "name.#{child}" }
            end
            next @mapped_profile_paths.grep(/\Aname\./).empty? ? ["name"] : []
          end
          [name]
        end
        Wire.fail_wire("Unmapped profile attribute", "invalidValue") unless (paths - @mapped_profile_paths).empty?
      end

      def projection_for(query)
        Protocol::AttributeProjection.new(query, core_schema: Wire::USER,
          extensions: (@options.fetch(:enterprise_attributes) ? [Protocol::EnterpriseUserAttributes::URN] : []) + @custom_extensions.ids)
      end

      def parse_list_query(query, sort: nil, cursor: nil)
        start, count, filter = Wire.list_query(query, external_ids: @options.fetch(:external_ids))
        attribute, value = filter if filter
        ListQuery.new(start_index: start, count: count, attribute: attribute && { "userName" => :user_name, "externalId" => :external_id }.fetch(attribute), value: value, sort: sort, cursor: cursor)
      end

      def filter_value(row, attribute)
        row[{ user_name: "userName", external_id: "externalId" }.fetch(attribute)]
      end

      # RFC 7644 ignores read-only attributes in replacement documents.
      def without_read_only_groups(body)
        return body unless body.is_a?(Hash)
        keys = body.keys.select { |key| key.casecmp?("groups") }
        Wire.fail_wire("Duplicate groups attribute", "invalidValue") if keys.size > 1
        body.except(*keys)
      end

      # Explicit create-only compatibility for an authenticated Okta directory.
      # Never forward the unused password to policy, storage or the response.
      def without_okta_create_password(body, principal)
        return body unless @ignore_okta_create_password && principal.compatibility_profile == :okta && body.is_a?(Hash)
        keys = body.keys.select { |key| key.casecmp?("password") }
        return body if keys.empty?
        Wire.fail_wire("Invalid password attribute", "invalidValue") unless keys.one?
        value = body.fetch(keys.first)
        unless value.is_a?(String) && value.valid_encoding? && value.bytesize.between?(1, 1024)
          Wire.fail_wire("Invalid password attribute", "invalidValue")
        end
        body.except(*keys)
      end

      # A real Okta PUT echoes the server's read-only metadata. Keep the
      # strict profile unchanged and never use client metadata as a selector.
      def without_okta_echoed_meta(body, principal)
        return body unless principal.compatibility_profile == :okta && body.is_a?(Hash)
        keys = body.keys.select { |key| key.casecmp?("meta") }
        return body if keys.empty?
        Wire.fail_wire("Duplicate meta attribute", "invalidValue") unless keys.one?
        meta = Protocol::UserProfileAttributes.canonical(body.fetch(keys.first), %w[resourceType location])
        unless meta.all? { |_, value| value.is_a?(String) && value.valid_encoding? && value.bytesize.between?(1, 2048) && !value.match?(/[[:cntrl:]]/) }
          Wire.fail_wire("Invalid metadata", "invalidValue")
        end
        body.except(*keys)
      end

      def reject_group_patch(body)
        return unless body.is_a?(Hash) && body["Operations"].is_a?(Array)
        body["Operations"].each do |op|
          next unless op.is_a?(Hash)
          path = op["path"]
          value = op["value"]
          if (path.is_a?(String) && /\Agroups(?:\z|[.\[])/i.match?(path)) ||
              (!op.key?("path") && value.is_a?(Hash) && value.keys.any? { |key| key.casecmp?("groups") })
            Wire.fail_wire("Groups is read-only", "mutability")
          end
        end
      end

      def group_projection(row)
        ids = row["group_ids"]
        unless ids.is_a?(Array) && ids.all? { |id| id.is_a?(String) && id.ascii_only? && ID.match?(id) } && ids.uniq.size == ids.size
          raise TypeError, "Invalid adapter group projection"
        end
        ids.map { |id| { "value" => id, "$ref" => "#{@groups_path}/#{id}", "type" => "direct" } }
      end

      def resource(row, collection, expected_id: nil)
        timestamps = timestamp_metadata(row).transform_keys(&:to_s)
        extensions = @custom_extensions.normalize(row.fetch(:extensions, {}))
        row = UserData.to_wire(row)
        unless row.is_a?(Hash) && row["id"].is_a?(String) && row["id"].ascii_only? && ID.match?(row["id"]) &&
            (!expected_id || expected_id == row["id"]) && row.key?("userName") && (row.key?("active") ? (row["active"].equal?(true) || row["active"].equal?(false)) : @options.fetch(:allow_unassigned_active))
          raise TypeError, "Invalid adapter snapshot"
        end
        id = row.fetch("id")
        allowed = Wire.fields(**@options.except(:allow_unassigned_active))
        extension = Protocol::EnterpriseUserAttributes::URN
        schemas = [Wire::USER]
        schemas << extension if @options.fetch(:enterprise_attributes) && row.key?(extension)
        document = Wire.replacement(row.slice(*allowed).merge("schemas" => schemas), default_active: false, **@options)
        schemas = [Wire::USER]
        if document.key?(extension)
          schemas << extension
          manager = document.dig(extension, "manager")
          manager["$ref"] = "#{collection}/#{manager.fetch("value")}" if manager
        end
        document.merge!(extensions)
        schemas.concat(extensions.keys)
        document["groups"] = group_projection(row) if @groups_path
        document.merge("schemas" => schemas, "id" => id, "meta" => { "resourceType" => "User", "location" => "#{collection}/#{id}" }.merge(timestamps))
      rescue Protocol::WireError
        raise TypeError, "Invalid adapter snapshot"
      end
    end
  end
end
