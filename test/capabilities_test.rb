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

  def test_mixed_resource_flags_and_detached_diagnostics
    users = { external_ids: true, generic_filter_adapter: true, generic_patch_adapter: true,
      versioned: true, sorting: true, cursor_timeout: 30 }
    groups = { external_ids: false, cursor_timeout: 10 }
    caps = Capabilities.new(users: users, groups: groups, bulk_enabled: true)
    status = caps.feature_status
    assert_equal %w[User Group], status.dig(:patch, :enabled_resources)
    assert_equal ["User"], status.dig(:patch, :generic_adapter_resources)
    assert_equal ["User"], status.dig(:filter, :generic_adapter_resources)
    assert_equal({ "User" => :generic_adapter_bounded, "Group" => :native_bounded }, status.dig(:filter, :resource_contracts))
    assert_equal({ "User" => :generic_adapter_bounded, "Group" => :native_bounded }, status.dig(:patch, :resource_contracts))
    assert_equal %w[GET POST], status.dig(:root_search, :methods)
    assert_equal :required_boolean, status.dig(:active_assignment, :contract)
    refute status.dig(:root_search, :advertised)
    refute status.dig(:active_assignment, :advertised)
    status[:filter][:resource_contracts].clear
    status[:root_search][:filters].clear
    assert_equal 2, caps.feature_status.dig(:filter, :resource_contracts).size
    assert_equal 2, caps.feature_status.dig(:root_search, :filters).size
    assert_equal ["User"], status.dig(:etag, :enabled_resources)
    assert_equal ["User"], status.dig(:sort, :enabled_resources)
    assert_equal({ "User" => 30, "Group" => 10 }, status.dig(:cursor, :resource_timeouts))
    assert_equal 10, caps.service_provider_features.dig(:pagination, :cursorTimeout)
    %i[patch filter etag sort bulk change_password].each { |name| refute status.dig(name, :advertised) }
    assert status.dig(:bulk, :enabled)
    assert status.dig(:cursor, :advertised)
    assert status.values.all? { |item| item.fetch(:verification) == :not_attested }
    status[:patch][:enabled_resources].clear
    status[:filter][:equality_attributes]["User"].clear
    status[:cursor][:resource_timeouts].clear
    assert_equal %w[User Group], caps.feature_status.dig(:patch, :enabled_resources)
    assert_equal %w[userName externalId], caps.feature_status.dig(:filter, :equality_attributes, "User")
    assert_equal({ "User" => 30, "Group" => 10 }, caps.feature_status.dig(:cursor, :resource_timeouts))
  end

  def test_single_and_mixed_cursor_mounts
    users = { external_ids: false, versioned: true, sorting: true, cursor_timeout: 30 }
    groups = { external_ids: false }
    single = Capabilities.new(users: users, groups: nil)
    %i[etag sort cursor].each { |name| assert single.feature_status.dig(name, :advertised) }
    mixed = Capabilities.new(users: users, groups: groups)
    %i[etag sort cursor].each { |name| refute mixed.feature_status.dig(name, :advertised) }
    assert_equal ["User"], mixed.feature_status.dig(:cursor, :enabled_resources)
    refute mixed.service_provider_features.key?(:pagination)
    refute mixed.feature_status.dig(:bulk, :enabled)
    assert_raises(ArgumentError) { Capabilities.new(users: users, groups: nil, bulk_enabled: "true") }
  end

  def test_optional_lifecycle_and_custom_mount_diagnostics
    caps = Capabilities.new(users: { external_ids: false, allow_unassigned_active: true },
      groups: nil, custom: { "Device" => { generic_filter_adapter: true, generic_patch_adapter: true } })
    assert_equal :optional_boolean, caps.feature_status.dig(:active_assignment, :contract)
    assert_equal ["User"], caps.feature_status.dig(:active_assignment, :enabled_resources)
    assert_equal({ "User" => :native_bounded, "Device" => :generic_adapter_bounded }, caps.feature_status.dig(:filter, :resource_contracts))
    assert_equal %w[User Device], caps.feature_status.dig(:root_search, :enabled_resources)
    refute caps.service_provider_features.dig(:filter, :supported)
    refute caps.service_provider_features.dig(:patch, :supported)
    groups = Capabilities.new(users: nil, groups: { external_ids: false })
    assert_equal :not_mounted, groups.feature_status.dig(:active_assignment, :contract)
    assert_empty groups.feature_status.dig(:active_assignment, :enabled_resources)
  end

  def test_no_resources_is_rejected
    assert_raises(ArgumentError) { Capabilities.new(users: nil, groups: nil) }
  end
end
