# frozen_string_literal: true

require_relative "schema_registry"
require_relative "user_wire"

module Scimable
  module Protocol
    # Built-in discovery descriptors retain the existing bounded wire contract.
    class BuiltInSchemas
      CORE = "urn:ietf:params:scim:schemas:core:2.0"

      def self.registry(users:, groups:)
        new(users: users, groups: groups).registry
      end

      def initialize(users:, groups:)
        @users = users
        @groups = groups
      end

      def registry
        SchemaRegistry.new(schemas: schemas.values, resource_types: resource_types.values,
          external_id_resources: { "User" => @users, "Group" => @groups }.select { |_, options| options && options.fetch(:external_ids) }.keys)
      end

      private

      def resource_types
        result = {}
        result["User"] = resource_type("User", Protocol::UserWire::USER) if @users
        result["Group"] = resource_type("Group", Protocol::GroupWire::GROUP) if @groups
        result
      end

      def resource_type(name, urn)
        extensions = []
        if name == "User"
          extensions << { schema: Protocol::EnterpriseUserAttributes::URN, required: false } if @users.fetch(:enterprise_attributes)
          extensions.concat(@users.fetch(:custom_extensions, []).map { |schema| { schema: schema.fetch(:id), required: false } })
        end
        { schemas: ["#{CORE}:ResourceType"], id: name, name: name, endpoint: "/#{name}s", schema: urn, schemaExtensions: extensions }
      end

      def schemas
        result = {}
        if @users
          urn = Protocol::UserWire::USER
          result[urn] = schema("User", urn, user_attributes, @users)
          if @users.fetch(:enterprise_attributes)
            extension = Protocol::EnterpriseUserAttributes::URN
            result[extension] = { schemas: ["#{CORE}:Schema"], id: extension, name: "EnterpriseUser",
              description: "Optional bounded enterprise attributes", attributes: enterprise_attributes }
          end
          @users.fetch(:custom_extensions, []).each do |descriptor|
            result[descriptor.fetch(:id)] = descriptor
          end
        end
        if @groups
          urn = Protocol::GroupWire::GROUP
          result[urn] = schema("Group", urn, group_attributes, @groups)
        end
        result
      end

      def schema(name, urn, attributes, options)
        # Common attributes are implicit per RFC 7643 section 3.1, not schema-specific fields.
        description = "Bounded #{name} schema; common externalId attribute #{options.fetch(:external_ids) ? 'enabled' : 'disabled'}"
        { schemas: ["#{CORE}:Schema"], id: urn, name: name, description: description,
          attributes: attributes }
      end

      def attribute(name, type: "string", multi: false, **options)
        { name: name, type: type, multiValued: multi, required: false, mutability: "readWrite",
          returned: "default", uniqueness: "none" }.merge(type == "string" ? { caseExact: false } : {}).merge(options)
      end

      def user_attributes
        attrs = [attribute("userName", required: true, uniqueness: "server"), attribute("active", type: "boolean")]
        if @users[:groups_path]
          attrs << attribute("groups", type: "complex", multi: true, mutability: "readOnly",
            description: "Direct group memberships", subAttributes: [
              attribute("value", caseExact: true, mutability: "readOnly"),
              attribute("$ref", type: "reference", referenceTypes: ["Group"], mutability: "readOnly"),
              attribute("type", canonicalValues: ["direct"], mutability: "readOnly")])
        end
        return attrs unless @users.fetch(:profile_attributes)

        profile = Protocol::UserProfileAttributes
        attrs += profile::STRINGS.map do |name|
          attribute(name, mutability: @users.fetch(:immutable_profile_attributes, []).include?(name) ? "immutable" : "readWrite")
        end
        attrs << attribute("name", type: "complex", subAttributes: profile::NAME_FIELDS.map { |name| attribute(name) })
        profile::COLLECTIONS.each do |name|
          attrs << attribute(name, type: "complex", multi: true, subAttributes: [attribute("value", required: true),
            attribute("type"), attribute("primary", type: "boolean")])
        end
        if (mapped = @users[:mapped_profile_paths])
          attrs = attrs.filter_map do |descriptor|
            name = descriptor.fetch(:name)
            if name == "name"
              children = descriptor.fetch(:subAttributes).select { |child| mapped.include?("name.#{child.fetch(:name)}") }
              descriptor.merge(subAttributes: children) unless children.empty?
            elsif !profile::KEYS.include?(name) || mapped.include?(name)
              descriptor
            end
          end
        end
        attrs
      end

      def enterprise_attributes
        Protocol::EnterpriseUserAttributes::STRINGS.map { |name| attribute(name) } +
          [attribute("manager", type: "complex", subAttributes: [attribute("value", caseExact: true),
            attribute("$ref", type: "reference", referenceTypes: ["User"])])]
      end

      def group_attributes
        [attribute("displayName", required: true), attribute("members", type: "complex", multi: true,
          description: "Direct user references only", subAttributes: [attribute("value", required: true, caseExact: true, mutability: "immutable")])]
      end

    end
  end
end
