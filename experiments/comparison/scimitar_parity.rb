# frozen_string_literal: true

# Only loaded in the native Scimitar parity process. Use documented schema
# extension, mapping and resource APIs, not Scimable code or response rewrites.
class ComparisonEnterpriseSchema < Scimitar::Schema::Base
  def self.id = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User"
  def self.scim_attributes
    %w[department employeeNumber].map { |name| Scimitar::Schema::Attribute.new(name: name, type: "string") }
  end
  def initialize(_options = {})
    super(name: "EnterpriseUser", description: "Parity enterprise fields", id: self.class.id,
      scim_attributes: self.class.scim_attributes)
  end
end

class ComparisonBadgeSchema < Scimitar::Schema::Base
  def self.id = "urn:example:scim:schemas:extension:badge:2.0:User"
  def self.scim_attributes = [Scimitar::Schema::Attribute.new(name: "badgeCode", type: "string")]
  def initialize(_options = {})
    super(name: "BadgeUser", description: "Parity custom field", id: self.class.id,
      scim_attributes: self.class.scim_attributes)
  end
end

Scimitar::Resources::User.extend_schema(ComparisonEnterpriseSchema)
Scimitar::Resources::User.extend_schema(ComparisonBadgeSchema)

class ComparisonDeviceSchema < Scimitar::Schema::Base
  def self.id = "urn:example:scim:schemas:core:2.0:Device"
  def self.scim_attributes
    [Scimitar::Schema::Attribute.new(name: "displayName", type: "string", required: true)]
  end
  def initialize(_options = {})
    super(name: "Device", description: "Parity custom resource", id: self.class.id,
      scim_attributes: self.class.scim_attributes)
  end
end

class ComparisonDeviceResource < Scimitar::Resources::Base
  set_schema ComparisonDeviceSchema
  def self.endpoint = "/Devices"
  def self.resource_type_id = "Device"
end

ActiveRecord::Schema.define do
  create_table :comparison_devices do |t|
    t.string :scope_key, null: false
    t.string :display_name, null: false
    t.timestamps
  end
end

class ComparisonDevice < ActiveRecord::Base
  before_validation { self.scope_key ||= ComparisonScope.current }
  validates :scope_key, :display_name, presence: true
  def self.scim_resource_type = ComparisonDeviceResource
  def self.scim_attributes_map = { id: :id, displayName: :display_name }
  def self.scim_mutable_attributes = nil
  def self.scim_queryable_attributes = { "displayName" => { column: :display_name } }
  include Scimitar::Resources::Mixin
end

class ComparisonDevicesController < Scimitar::ActiveRecordBackedResourcesController
  protected
  def storage_class = ComparisonDevice
  def storage_scope = ComparisonDevice.where(scope_key: ComparisonScope.current)
end
