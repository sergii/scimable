# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class ProvisioningBoundariesTest < Minitest::Test
  def setup
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @calls = []
    @callbacks = {
      resolve_scope: ->(credential) { @calls << [:resolve, credential]; @scope },
      authorize: ->(**arguments) { @calls << [:authorize, arguments]; true },
      adapter: ->(**arguments) { @calls << [:adapter, arguments]; :result }
    }
    @gateway = Scimable::Provisioning.new(**@callbacks)
  end

  def test_all_three_collaborators_must_be_callable
    @callbacks.each_key do |key|
      [nil, true, Object.new].each do |bad|
        assert_raises(ArgumentError) { Scimable::Provisioning.new(**@callbacks.merge(key => bad)) }
      end
    end
  end

  def test_missing_credentials_do_not_reach_resolver_even_if_it_would_accept
    [nil, ""].each do |credential|
      assert_raises(Scimable::Unauthorized) { @gateway.call(credential: credential, operation: :list) }
      assert_empty @calls
    end
  end

  def test_each_operation_forwards_the_exact_validated_arguments
    %i[list fetch create replace patch remove].each do |operation|
      @calls.clear
      id = %i[fetch replace patch remove].include?(operation) ? "shared" : nil
      payload = %i[create replace patch].include?(operation) ? { marker: operation } : nil
      query = operation == :list ? { count: 5 } : nil
      expected = { scope: @scope, operation: operation, resource_id: id, payload: payload, query: query }
      assert_equal :result, @gateway.call(credential: "opaque", **expected.except(:scope))
      assert_equal [[:resolve, "opaque"], [:authorize, expected], [:adapter, expected]], @calls
    end
  end

  def test_invalid_shape_stops_before_authorize_and_dispatch
    [{ operation: :fetch, resource_id: " \t" },
     { operation: :fetch, resource_id: "\xFF".b.force_encoding("UTF-8") },
     { operation: :create, payload: "bad" },
     { operation: :list, query: false },
     { operation: :replace, resource_id: "u", payload: {}, query: {} }].each do |arguments|
      @calls.clear
      assert_raises(Scimable::InvalidRequest) { @gateway.call(credential: "opaque", **arguments) }
      assert_equal [[:resolve, "opaque"]], @calls
    end
  end
end
