# frozen_string_literal: true

require "scimable"

module Identity
  # Host-side example, not a Scimable runtime adapter. The host owns OAuth
  # application registration and the token-to-directory binding.
  class DoorkeeperCredentialVerifier
    REQUIRED_SCOPES = ["scim".freeze].freeze

    def initialize(access_tokens:, resolve_principal:)
      unless access_tokens.respond_to?(:by_token) && resolve_principal.respond_to?(:call)
        raise ArgumentError, "Token model and directory binding resolver required"
      end

      @access_tokens = access_tokens
      @resolve_principal = resolve_principal
    end

    def call(credential)
      token = @access_tokens.by_token(credential)
      return unless token && token.acceptable?(REQUIRED_SCOPES).equal?(true)
      # This example supports dedicated machine identities only. A nil owner
      # is necessary here, but does not itself prove a client_credentials grant.
      return unless token.resource_owner_id.nil? && token.application_id

      principal = @resolve_principal.call(token)
      principal if principal.instance_of?(Scimable::AuthenticatedPrincipal)
    end
  end
end
