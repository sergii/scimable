# frozen_string_literal: true

require "minitest/autorun"
require "scimable/rack/capabilities"

class CapabilitiesTest < Minitest::Test
  Capabilities = Scimable::Rack::Capabilities

  def test_mounted_resource_types_and_enabled_equality_fields
    [nil, false, true].product([nil, false, true]).each do |users, groups|
      next if users.nil? && groups.nil?

      options = ->(value) { value.nil? ? nil : { external_ids: value } }
      capabilities = Capabilities.new(users: options.call(users), groups: options.call(groups))
      expected = {}
      expected["User"] = ["userName"] + (users ? ["externalId"] : []) unless users.nil?
      expected["Group"] = ["displayName"] + (groups ? ["externalId"] : []) unless groups.nil?
      assert_equal expected, capabilities.equality_filter_attributes
      assert_equal expected.keys, capabilities.resource_types
      assert capabilities.service_provider_features.values.all? { |feature| feature.fetch(:supported).equal?(false) }
      assert_equal 0, capabilities.service_provider_features.dig(:filter, :maxResults)
    end
  end

  def test_host_options_do_not_enable_unimplemented_general_capabilities
    capabilities = Capabilities.new(users: { external_ids: true, profile_attributes: true,
      enterprise_attributes: true, groups_path: "/scim/Groups", filter: true, patch: true }, groups: { external_ids: true })
    assert_equal({ supported: false }, capabilities.service_provider_features.fetch(:patch))
    assert_equal({ supported: false, maxResults: 0 }, capabilities.service_provider_features.fetch(:filter))
    assert_equal({ supported: false, maxOperations: 0, maxPayloadSize: 0 }, capabilities.service_provider_features.fetch(:bulk))
    %i[changePassword sort etag].each do |name|
      assert_equal({ supported: false }, capabilities.service_provider_features.fetch(name))
    end
  end

  def test_immutable_mount_metadata_and_detached_wire_documents
    options = { external_ids: true }
    capabilities = Capabilities.new(users: options, groups: nil)
    options[:external_ids] = false
    assert capabilities.frozen?
    assert_equal ["userName", "externalId"], capabilities.equality_filter_attributes.fetch("User")
    assert_raises(FrozenError) { capabilities.resource_types.clear }
    assert_raises(FrozenError) { capabilities.equality_filter_attributes.fetch("User").clear }
    assert_raises(FrozenError) { capabilities.equality_filter_attributes.fetch("User").first.replace("other") }
    document = capabilities.service_provider_features
    document.fetch(:patch)[:supported] = true
    assert_equal false, capabilities.service_provider_features.dig(:patch, :supported)
  end

  def test_no_resources_is_rejected
    assert_raises(ArgumentError) { Capabilities.new(users: nil, groups: nil) }
  end
end
