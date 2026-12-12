# frozen_string_literal: true

require 'minitest/autorun'
require 'scimable/diagnostics'
require 'scimable/outbound'
require 'scimable/rack'
require 'open3'

class Batch5EcosystemTest < Minitest::Test
  S = Scimable

  def setup
    @scope = S::Scope.new(tenant_key: 'private-tenant', directory_key: 'private-directory')
  end

  def test_inspector_allowlisted_metadata
    envelope = { method: 'PATCH', path: '/Users/private-id', status: 412, scimType: 'mutability',
      headers: { Authorization: 'Bearer private-token' }, body: { userName: 'private-name' }, detail: 'private-detail' }
    report = S::Diagnostics.inspect_envelope(JSON.generate(envelope))
    assert_equal({ version: 1, method: 'PATCH', resource: 'Users', status: 412, scimType: 'mutability' }, report)
    refute_match(/private/, JSON.generate(report))
    report = S::Diagnostics.inspect_envelope(JSON.generate(method: 'private-method', path: '/private-path', status: 'private-status', scimType: 'private-type'))
    assert_equal({ version: 1, method: 'unknown', resource: 'unknown', status: nil, scimType: nil }, report)
    assert_raises(S::InvalidRequest) { S::Diagnostics.inspect_envelope('not JSON') }
    assert_raises(S::InvalidRequest) { S::Diagnostics.inspect_envelope(' ' * (128 * 1024 + 1)) }
  end

  def test_replay_requires_explicit_execution_and_canned_fixture
    calls = []
    app = ->(env) { calls << env; [400, {}, ['private response']] }
    dry = S::Diagnostics::Replay.call('invalid-user', app: app)
    refute dry[:executed]
    assert_empty calls
    actual = S::Diagnostics::Replay.call('invalid-user', app: app, execute: true)
    assert_equal 400, actual[:status]
    assert actual[:executed]
    assert_equal 1, calls.size
    refute calls.first.key?('HTTP_AUTHORIZATION')
    assert_equal false, JSON.parse(calls.first.fetch('rack.input').read).fetch('userName')
    refute_match(/private/, JSON.generate(actual))
    assert_raises(S::InvalidRequest) { S::Diagnostics::Replay.call('https://external.invalid', app: app, execute: true) }
    assert_raises(ArgumentError) { S::Diagnostics::Replay.call('invalid-user', execute: true) }
    assert_equal 1, calls.size
  end

  def command(**args)
    S::Outbound::Command.new(**{ scope: @scope, delivery_id: 'event-1', method: 'POST', path: '/Users', body: { userName: 'private-name' } }.merge(args))
  end

  def test_outbound_bounded_and_immutable
    data = { userName: 'private-name' }
    cmd = command(body: data)
    data[:userName] = 'changed'
    assert_equal 'private-name', JSON.parse(cmd.body)['userName']
    assert cmd.body.frozen?
    refute_match(/private/, cmd.inspect)
    %w[https://outside.invalid/Users /Users/../Groups /Users?x=y /Users/%2f].each do |path|
      assert_raises(S::InvalidRequest) { command(path: path) }
    end
    assert_raises(S::InvalidRequest) { command(body: { userName: 'a' * 131_072 }) }
    assert_raises(S::InvalidRequest) { command(method: 'DELETE', path: '/Users/a') }
    assert_raises(S::InvalidRequest) { command(if_match: '"tag"') }
    assert_raises(S::InvalidRequest) { command(method: 'PATCH', path: '/Users/a', if_match: "\r\nHeader") }
  end

  def test_outbound_dispatch_once_and_never_retry_ambiguous
    calls = []
    [201, 409, 412, 429, 503, 202, 'invalid', RuntimeError.new('private error')].zip([:accepted, :rejected, :rejected, :unknown, :unknown, :unknown, :unknown, :unknown]).each do |status, expected|
      dispatch = S::Outbound::Dispatcher.new(transport: ->(**args) { calls << args; raise status if status.is_a?(Exception); status })
      result = dispatch.call(command)
      assert_equal expected, result.outcome
      assert_equal 'event-1', calls.last.fetch(:delivery_id)
      assert_equal @scope, calls.last.fetch(:scope)
      refute_match(/private/, result.inspect)
    end
    assert_equal 8, calls.size
  end
end
