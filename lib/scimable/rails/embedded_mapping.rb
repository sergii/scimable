# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # One immutable mapping declaration for both PORO and model-based syntax.
    # Ownership is a host assertion about the actual row, not an identity lookup.
    class EmbeddedMapping
      attr_reader :kind, :model, :attributes, :options

      def self.define(kind, model:, id:, folded_label:, ownership:, delete:, document_filter_limit: 100, &block)
        raise ArgumentError, "Expected explicit mapping block" unless block
        builder = Builder.new
        block.call(builder)
        new(kind: kind, model: model, id: id, folded_label: folded_label, ownership: ownership,
          delete: delete, document_filter_limit: document_filter_limit, attributes: builder.attributes)
      end

      def initialize(kind:, model:, id:, folded_label:, ownership:, delete:, document_filter_limit:, attributes:)
        unless %i[user group].include?(kind) && ownership == :directory_assignment && delete == :destroy_assignment &&
            model.is_a?(Class) && model < ::ActiveRecord::Base &&
            document_filter_limit.instance_of?(Integer) && document_filter_limit.between?(1, 500)
          raise ArgumentError, "Embedded mapping requires a directory-owned assignment and explicit delete policy"
        end
        @kind, @model = kind, model
        core = kind == :user ? %w[userName active externalId] : %w[displayName]
        profile = Protocol::UserProfileAttributes
        supported = core + (kind == :user ? profile::STRINGS + profile::COLLECTIONS + profile::NAME_FIELDS.map { |n| "name.#{n}" } : [])
        @attributes = attributes.to_h do |path, column|
          canonical = supported.find { |name| name.casecmp?(path) }
          raise ArgumentError, "Unsupported embedded attribute: #{path}" unless canonical
          [canonical.freeze, column]
        end.freeze
        required = kind == :user ? %w[userName active] : %w[displayName]
        columns = [id, folded_label] + @attributes.values
        unless @attributes.size == attributes.size && (required - @attributes.keys).empty? &&
            columns.uniq.size == columns.size && columns.all? { |v| v.is_a?(Symbol) && /\A[a-z_][a-z0-9_]*\z/.match?(v.to_s) } &&
            (columns & %i[tenant_key directory_key]).empty? && !@attributes.values.include?(:id)
          raise ArgumentError, "Invalid or overlapping embedded mapping"
        end
        @options = { id: id, label: @attributes.fetch(required.first), folded_label: folded_label,
          active: @attributes["active"], external_id: @attributes["externalId"],
          profile_columns: @attributes.except(*core).freeze,
          document_filter_limit: @attributes.except(*core).empty? ? nil : document_filter_limit }.freeze
        freeze
      end

      class Builder
        attr_reader :attributes

        def initialize(prefix: nil, attributes: {})
          @prefix, @attributes = prefix, attributes
        end

        def attribute(name, maps_to: nil, &block)
          raise ArgumentError, "Invalid attribute name" unless (name.is_a?(String) || name.is_a?(Symbol)) &&
            /\A[A-Za-z][A-Za-z0-9]*\z/.match?(name.to_s)
          path = [@prefix, name.to_s].compact.join(".")
          if block
            raise ArgumentError, "Only name has nested mapping" unless !@prefix && name.to_s.casecmp?("name") && maps_to.nil?
            block.call(self.class.new(prefix: "name", attributes: @attributes))
          else
            raise ArgumentError, "Duplicate or invalid attribute" if !maps_to.is_a?(Symbol) || @attributes.keys.any? { |key| key.casecmp?(path) }
            @attributes[path] = maps_to
          end
          self
        end
      end
    end
  end

  # Opt-in declaration only: no callbacks, routes, credentials or global registry.
  module Model
    def self.included(base)
      base.extend(ClassMethods)
    end

    module ClassMethods
      def scim_resource(kind, **options, &block)
        raise ArgumentError, "Resource already declared" if instance_variable_defined?(:@scim_resource_mapping)
        @scim_resource_mapping = RailsIntegration::EmbeddedMapping.define(kind, model: self, **options, &block)
      end

      def scim_resource_mapping
        @scim_resource_mapping || raise(ArgumentError, "Explicit SCIM resource declaration required")
      end
    end
  end
end
