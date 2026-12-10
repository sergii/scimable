# frozen_string_literal: true

require "time"

module Scimable
  # A versioned, immutable event description, not a storage or delivery mechanism.
  # Only trusted host code may supply opaque references and attest to a commit.
  class Event
    VERSION = 1
    TYPES = {
      "scimable.user.created" => [:user, [:create]],
      "scimable.user.updated" => [:user, %i[replace patch]],
      "scimable.user.activated" => [:user, %i[replace patch]],
      "scimable.user.deactivated" => [:user, %i[replace patch]],
      "scimable.user.deleted" => [:user, [:remove]],
      "scimable.group.created" => [:group, [:create]],
      "scimable.group.updated" => [:group, %i[replace patch]],
      "scimable.group.deleted" => [:group, [:remove]],
      "scimable.group.member_added" => [:group, %i[create replace patch]],
      "scimable.group.member_removed" => [:group, %i[replace patch remove]]
    }.transform_values { |resource, operations| [resource, operations.freeze].freeze }.freeze
    NON_COMMITTED = {
      "scimable.provisioning.attempted" => :attempted,
      "scimable.provisioning.failed" => :failed,
      "scimable.authorization.denied" => :rejected
    }.freeze
    AUTHENTICATION_REJECTED = "scimable.authentication.rejected"
    RESOURCE_TYPES = %i[user group].freeze
    OPERATIONS = %i[list fetch create replace patch remove].freeze
    REFERENCE_PATTERN = /\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/

    attr_reader :type, :outcome, :scope, :event_id, :correlation_id, :actor_ref,
      :resource_type, :operation, :resource_ref, :occurred_at

    def initialize(type:, event_id:, correlation_id:, occurred_at:, scope: nil,
      actor_ref: nil, resource_ref: nil, resource_type: nil, operation: nil)
      invalid! unless type.is_a?(String) && type.ascii_only?
      @type = type.dup.freeze
      @event_id = reference(event_id)
      @correlation_id = reference(correlation_id)
      invalid! unless occurred_at.instance_of?(Time)
      @occurred_at = occurred_at.getutc.freeze
      @operation = operation
      @scope = scope

      if @type == AUTHENTICATION_REJECTED
        invalid! unless [scope, actor_ref, resource_ref, resource_type, operation].all?(&:nil?)
        @outcome = :rejected
      else
        invalid! unless scope.instance_of?(Scope)
        @actor_ref = reference(actor_ref)
        if (definition = TYPES[@type])
          expected_resource, allowed_operations = definition
          invalid! unless resource_type.nil? || resource_type.equal?(expected_resource)
          invalid! unless allowed_operations.include?(operation)
          @resource_type = expected_resource
          @resource_ref = reference(resource_ref)
          @outcome = :committed
        elsif (outcome = NON_COMMITTED[@type])
          invalid! unless RESOURCE_TYPES.include?(resource_type) && OPERATIONS.include?(operation)
          @resource_type = resource_type
          @resource_ref = reference(resource_ref) unless resource_ref.nil?
          @outcome = outcome
        else
          invalid!
        end
      end
      freeze
    end

    # The host must classify all identifiers as safe before serialization.
    # The format checks cannot establish whether an opaque string is a secret.
    def to_h
      {
        version: VERSION, type: type, outcome: outcome, event_id: event_id,
        correlation_id: correlation_id, actor_ref: actor_ref,
        scope: scope && { tenant_key: scope.tenant_key, directory_key: scope.directory_key },
        resource_type: resource_type, operation: operation, resource_ref: resource_ref,
        occurred_at: occurred_at.iso8601(6)
      }
    end

    private

    def reference(value)
      invalid! unless value.is_a?(String) && value.ascii_only? && REFERENCE_PATTERN.match?(value)
      value.dup.freeze
    end

    def invalid!
      raise InvalidRequest, "Invalid provisioning event attributes"
    end
  end
end
