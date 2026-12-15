# frozen_string_literal: true

require_relative "custom_extensions"

module Scimable
  module Protocol
    # Executable core schema with bounded read-write attributes.
    class CustomResource
      attr_reader :definition, :schema, :registry

      def initialize(name:, endpoint:, schema:)
        @normalizer = CustomExtensions.new([schema], allow_required: true)
        @schema = @normalizer.schemas.fetch(0)
        @definition = ResourceTypeDefinition.define(id: name, schema: @schema.fetch(:id), endpoint: endpoint)
        if %w[user group schema resourcetype serviceproviderconfig bulk].include?(name.downcase) ||
            %w[/users /groups /schemas /resourcetypes /serviceproviderconfig /bulk].include?(endpoint.downcase)
          raise ArgumentError, "Reserved resource type or endpoint"
        end
        @registry = SchemaRegistry.new(schemas: [@schema], resource_types: [@definition])
        freeze
      end

      def name = definition.fetch(:id)
      def endpoint = definition.fetch(:endpoint)
      def urn = schema.fetch(:id)

      def fields(body, expected_id: nil)
        allowed = schema.fetch(:attributes).map { |d| d.fetch(:name) }
        normalized = UserProfileAttributes.canonical(body, allowed + %w[schemas id])
        membership = normalized.delete("schemas")
        invalid! unless membership.is_a?(Array) && membership.size == 1 &&
          membership.first.is_a?(String) && membership.first.casecmp?(urn)
        if normalized.key?("id")
          invalid!("mutability") unless expected_id && normalized.delete("id") == expected_id
        end
        @normalizer.normalize({ urn => normalized }).fetch(urn, {})
      end

      def document(id, fields)
        @normalizer.normalize({ urn => fields }).fetch(urn, {}).merge("id" => id, "schemas" => [urn])
      end

      private

      def invalid!(type = "invalidValue")
        raise WireError.new("Invalid custom resource", scim_type: type)
      end
    end
  end
end
