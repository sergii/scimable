# frozen_string_literal: true

require_relative "../error"

module Scimable
  module Protocol
    # Transport-neutral, bounded wire validation failure.
    class WireError < Scimable::Error
      attr_reader :scim_type

      def initialize(message, scim_type:)
        @scim_type = scim_type
        super(message)
      end
    end
  end
end
