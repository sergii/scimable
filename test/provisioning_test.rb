# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class ProvisioningTest < Minitest::Test
  parallelize_me!

  # Synthetic storage only. Not an example of production persistence.
  class Adapter
    attr_reader :calls

    def initialize
      @calls = []
      @records = {}
    end

    def call(scope:, operation:, resource_id:, payload:, query:)
      @calls << [scope, operation, resource_id, payload, query]
      records = (@records[[scope.tenant_key, scope.directory_key]] ||= {})
      case operation
      when :list then records.values.map(&:dup)
      when :fetch then records[resource_id]&.dup
      when :create
        id = payload.fetch(:id)
        raise ArgumentError, "Duplicate synthetic identifier" if records.key?(id)

        records[id] = payload.dup
        records[id].dup
      when :replace, :patch
        return unless records.key?(resource_id)

        records[resource_id] = records.fetch(resource_id).merge(payload)
        records[resource_id].dup
      when :remove
        records.delete(resource_id)
      end
    end
  end

  def setup
    @adapter = Adapter.new
    @credentials = {
      "a-one" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "a-two" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "b-one" => Scimable::Scope.new(tenant_key: "b", directory_key: "one")
    }
    @authorizations = []
    @allow = true
    @gateway = Scimable::Provisioning.new(
      resolve_scope: ->(credential) { @credentials[credential] },
      authorize: ->(**arguments) { @authorizations << arguments; @allow },
      adapter: @adapter
    )
  end

  def request(credential, operation, **arguments)
    @gateway.call(credential: credential, operation: operation, **arguments)
  end

  def seed
    @credentials.each_key do |credential|
      request(credential, :create, payload: { id: "shared", marker: credential })
    end
  end

  def test_rejects_unknown_credentials_before_dispatch
    [nil, "", "unknown", @credentials["a-one"]].each do |credential|
      assert_raises(Scimable::Unauthorized) { request(credential, :list) }
    end
    assert_empty @authorizations
    assert_empty @adapter.calls
  end

  def test_rejects_non_scope_resolver_result
    gateway = Scimable::Provisioning.new(
      resolve_scope: ->(_) { true },
      authorize: ->(**) { flunk "Unexpected authorization" },
      adapter: @adapter
    )
    assert_raises(Scimable::Unauthorized) { gateway.call(credential: "x", operation: :list) }
    assert_empty @adapter.calls
  end

  def test_requires_explicit_authorization_for_every_operation
    %i[list fetch create replace patch remove].each do |operation|
      arguments = {}
      arguments[:resource_id] = "shared" if %i[fetch replace patch remove].include?(operation)
      arguments[:payload] = {} if %i[create replace patch].include?(operation)
      [false, nil, "true"].each do |decision|
        @allow = decision
        assert_raises(Scimable::Forbidden) { request("a-one", operation, **arguments) }
      end
    end
    assert_equal 18, @authorizations.length
    assert_empty @adapter.calls
  end

  def test_validates_shape_before_dispatch
    [
      [:unknown, {}],
      [:fetch, {}],
      [:fetch, { resource_id: "" }],
      [:list, { resource_id: "shared" }],
      [:create, {}],
      [:create, { payload: [] }],
      [:remove, { resource_id: "shared", payload: {} }],
      [:patch, { resource_id: "shared", payload: {}, query: {} }],
      [:list, { query: [] }]
    ].each do |operation, arguments|
      assert_raises(Scimable::InvalidRequest) { request("a-one", operation, **arguments) }
    end
    assert_empty @authorizations
    assert_empty @adapter.calls
  end

  def test_isolates_synthetic_tenants_and_directories
    seed
    @credentials.each_key do |credential|
      assert_equal [credential], request(credential, :list).map { |row| row.fetch(:marker) }
      assert_equal credential, request(credential, :fetch, resource_id: "shared")[:marker]
    end

    request("a-one", :patch, resource_id: "shared", payload: { marker: "changed" })
    request("a-one", :replace, resource_id: "shared", payload: { marker: "replaced" })
    assert_equal "replaced", request("a-one", :fetch, resource_id: "shared")[:marker]
    request("a-one", :remove, resource_id: "shared")
    assert_nil request("a-one", :fetch, resource_id: "shared")
    assert_equal "a-two", request("a-two", :fetch, resource_id: "shared")[:marker]
    assert_equal "b-one", request("b-one", :fetch, resource_id: "shared")[:marker]
  end

  def test_untrusted_payload_and_query_do_not_select_scope
    seed
    request("a-one", :patch, resource_id: "shared", payload: { tenant_key: "b", directory_key: "two" })
    assert_equal "a-one", request("a-one", :list, query: { tenant_key: "b" }).first[:marker]
    assert_equal "b-one", request("b-one", :fetch, resource_id: "shared")[:marker]
    assert_equal "a", @adapter.calls[-2][0].tenant_key
  end

  def test_resolver_failure_never_calls_adapter
    gateway = Scimable::Provisioning.new(
      resolve_scope: ->(_) { raise IOError, "Synthetic resolver failure" },
      authorize: ->(**) { flunk "Unexpected authorization" },
      adapter: @adapter
    )
    assert_raises(IOError) { gateway.call(credential: "x", operation: :list) }
    assert_empty @adapter.calls
  end
end
