# frozen_string_literal: true

module Scimable
  # Opaque, immutable identifiers for an already authenticated provisioning scope.
  # This value object does not authenticate requests or authorize operations.
  class Scope
    attr_reader :tenant_key, :directory_key

    def initialize(tenant_key:, directory_key:)
      @tenant_key = validate_key(tenant_key)
      @directory_key = validate_key(directory_key)
      freeze
    end

    private

    def validate_key(value)
      unless value.is_a?(String) && value.valid_encoding? && !value.strip.empty?
        raise InvalidScope, "A non-empty provisioning scope key is required"
      end

      value.dup.freeze
    end
  end
end
