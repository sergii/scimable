# frozen_string_literal: true

# Runnable, credential-free-to-deploy example. Tokens must be supplied by the
# test or host; no default token, IdP integration or automatic account linking.
require "rails"
require "active_record/railtie"
require "scimable/rails/engine"

module CRMable
  class Directory < ActiveRecord::Base
    self.table_name = "scim_directories"
  end
  class User < ActiveRecord::Base
    self.table_name = "scim_users"
  end
  class Group < ActiveRecord::Base
    self.table_name = "scim_groups"
  end
  class Membership < ActiveRecord::Base
    self.table_name = "scim_memberships"
  end

  class Application < ::Rails::Application
    config.load_defaults 8.1
    config.eager_load = false
    config.secret_key_base = SecureRandom.hex(64)
    config.hosts.clear
    config.logger = Logger.new(IO::NULL)
    config.active_record.maintain_test_schema = false
    config.active_record.schema_format = :sql
  end

  def self.configure(authentication:, authorize:, authorize_discovery:)
    Scimable::RailsIntegration.configure(authentication: authentication, authorize: authorize,
      authorize_discovery: authorize_discovery, directory: Directory, membership: Membership) do |c|
      c.resource :users, model: User, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: Group, label: :display_name, folded_label: :name_key
    end
  end
end
