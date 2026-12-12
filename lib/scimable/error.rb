# frozen_string_literal: true

module Scimable
  class Error < StandardError; end
  class InvalidScope < Error; end
  class InvalidRequest < Error; end
  class Unauthorized < Error; end
  class Forbidden < Error; end
  class Conflict < Error; end
  class RateLimited < Error; end
  class PreconditionFailed < Error; end
  class NotFound < Error; end
end
