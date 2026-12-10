# frozen_string_literal: true

module Scimable
  # Host-attested identity for one authenticated directory. Never stores credentials.
  class AuthenticatedPrincipal
    ACTOR_REFERENCE = /\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/

    attr_reader :scope, :actor_ref

    def initialize(scope:, actor_ref:)
      unless scope.instance_of?(Scope) && actor_ref.is_a?(String) &&
          actor_ref.ascii_only? && ACTOR_REFERENCE.match?(actor_ref)
        raise InvalidRequest, "Invalid authenticated principal"
      end

      @scope = scope
      @actor_ref = actor_ref.dup.freeze
      freeze
    end
  end

  # Verifies the shape of a SCIM bearer credential, then delegates actual
  # authentication to trusted host code. No token issuance, caching or storage.
  class Authentication
    BEARER_TOKEN = /\A[A-Za-z0-9._~+\/-]+=*\z/

    def initialize(verify:)
      raise ArgumentError, "Callable credential verifier required" unless verify.respond_to?(:call)

      @verify = verify
    end

    def call(credential)
      reject! unless credential.is_a?(String) && credential.ascii_only? && BEARER_TOKEN.match?(credential)

      principal = @verify.call(credential)
      reject! unless principal.instance_of?(AuthenticatedPrincipal)

      principal
    end

    # Compatibility bridge for the existing scope-only provisioning dispatcher.
    # Authentication does not replace the separate authorization collaborator.
    def resolve_scope(credential)
      call(credential).scope
    end

    private

    def reject!
      raise Unauthorized, "Provisioning authentication required"
    end
  end
end
