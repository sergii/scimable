# frozen_string_literal: true

# Optional protocol helpers. No Rails, Scimitar or host models are loaded here.
require_relative "protocol/group_wire"
require_relative "protocol/user_profile_attributes"
require_relative "protocol/enterprise_user_attributes"

require_relative "protocol/user_wire"

require_relative "protocol/attribute_projection"

require_relative "protocol/search_request"

require_relative "protocol/built_in_schemas"
require_relative "protocol/schema_definition"
require_relative "protocol/value_validator"
require_relative "protocol/filter"
require_relative "protocol/filter_evaluator"
require_relative "protocol/patch"
require_relative "protocol/patch_application"
