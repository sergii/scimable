# frozen_string_literal: true

require_relative "list_query"

module Scimable
  # Experimental dispatch contract. All three collaborators are trusted host code.
  # The adapter must enforce scope in every lookup and write.
  class Provisioning
    OPERATIONS = %i[list fetch create replace patch remove].freeze
    IDENTIFIED_OPERATIONS = %i[fetch replace patch remove].freeze
    MUTATIONS_WITH_PAYLOAD = %i[create replace patch].freeze

    NO_RESOLVER = Object.new.freeze
    private_constant :NO_RESOLVER

    def initialize(resolve_scope: NO_RESOLVER, authorize:, adapter:)
      unless (resolve_scope.equal?(NO_RESOLVER) || resolve_scope.respond_to?(:call)) && [authorize, adapter].all? { |value| value.respond_to?(:call) }
        raise ArgumentError, "Callable provisioning collaborators are required"
      end

      @resolve_scope = resolve_scope
      @authorize = authorize
      @adapter = adapter
    end

    def call(credential:, operation:, resource_id: nil, payload: nil, query: nil)
      scope = authenticate(credential)
      dispatch(scope, nil, operation, resource_id, payload, query)
    end

    # Trusted host entry point for an already authenticated principal.
    def call_authenticated(principal:, operation:, resource_id: nil, payload: nil, query: nil, &before_dispatch)
      raise Unauthorized unless principal.instance_of?(AuthenticatedPrincipal)
      dispatch(principal.scope, principal, operation, resource_id, payload, query, &before_dispatch)
    end

    private

    def dispatch(scope, principal, operation, resource_id, payload, query, &before_dispatch)
      validate_request(operation, resource_id, payload, query)

      arguments = {
        scope: scope,
        operation: operation,
        resource_id: resource_id,
        payload: payload,
        query: query
      }

      policy_arguments = principal ? arguments.merge(principal: principal) : arguments
      unless @authorize.call(**policy_arguments).equal?(true)
        raise Forbidden, "Provisioning operation denied"
      end

      before_dispatch&.call
      @adapter.call(**arguments)
    end

    def authenticate(credential)
      if @resolve_scope.equal?(NO_RESOLVER) || credential.nil? || (credential.is_a?(String) && credential.empty?)
        raise Unauthorized, "Provisioning authentication required"
      end

      scope = @resolve_scope.call(credential)
      unless scope.instance_of?(Scope)
        raise Unauthorized, "Provisioning authentication required"
      end

      scope
    end

    def validate_request(operation, resource_id, payload, query)
      unless OPERATIONS.include?(operation)
        raise InvalidRequest, "Unsupported provisioning operation"
      end

      if IDENTIFIED_OPERATIONS.include?(operation)
        unless resource_id.is_a?(String) && resource_id.valid_encoding? && !resource_id.strip.empty?
          raise InvalidRequest, "Resource identifier required"
        end
      elsif !resource_id.nil?
        raise InvalidRequest, "Unexpected resource identifier"
      end

      if MUTATIONS_WITH_PAYLOAD.include?(operation)
        unless payload.is_a?(Hash)
          raise InvalidRequest, "Provisioning payload required"
        end
      elsif !payload.nil?
        raise InvalidRequest, "Unexpected provisioning payload"
      end

      if !query.nil? && (operation != :list || !(query.is_a?(Hash) || query.instance_of?(ListQuery) || query.instance_of?(FilterListQuery)))
        raise InvalidRequest, "Unexpected provisioning query"
      end
    end
  end
end
