# frozen_string_literal: true

require_relative "rack"

module Scimable
  # Compatibility entry point. The endpoints implement the Rack protocol.
  Rails = Rack
end
