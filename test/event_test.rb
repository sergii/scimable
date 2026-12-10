# frozen_string_literal: true

require "minitest/autorun"
require "scimable"
require "time"

class EventTest < Minitest::Test
  parallelize_me!

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "directory-a")
  end

  def event(type: "scimable.group.updated", **overrides)
    operation = case type.split(".").last
    when "created" then :create
    when "deleted" then :remove
    when "rejected" then nil
    else :patch
    end
    attributes = { type: type, operation: operation, scope: @scope, event_id: "event-1",
      correlation_id: "request-1", actor_ref: "directory-client-1",
      resource_ref: "opaque-resource-1", occurred_at: Time.utc(2026, 12, 9) }
    Scimable::Event.new(**attributes.merge(overrides))
  end

  def test_mutation_vocabulary_has_fixed_committed_outcome
    %w[user.created user.updated user.activated user.deactivated user.deleted group.created group.updated group.deleted group.member_added group.member_removed].each do |suffix|
      value = event(type: "scimable.#{suffix}")
      assert_equal :committed, value.outcome
      assert_equal suffix.split(".").first.to_sym, value.resource_type
    end
  end

  def test_failure_and_denial_are_not_committed
    %w[attempted failed].each do |suffix|
      value = event(type: "scimable.provisioning.#{suffix}", operation: :patch, resource_type: :group)
      assert_equal suffix.to_sym, value.outcome
      assert_equal :patch, value.operation
    end
    assert_equal :rejected, event(type: "scimable.authorization.denied", operation: :remove, resource_type: :user).outcome
  end

  def test_unknown_authentication_has_no_invented_scope_or_actor
    value = event(type: "scimable.authentication.rejected", scope: nil, actor_ref: nil, resource_ref: nil)
    assert_nil value.scope
    assert_nil value.actor_ref
    assert_nil value.resource_type
    assert_equal :rejected, value.outcome
    assert_raises(Scimable::InvalidRequest) { event(type: value.type) }
  end

  def test_required_scoped_identifiers
    %i[scope actor_ref resource_ref event_id correlation_id].each do |attribute|
      assert_raises(Scimable::InvalidRequest) { event(**{ attribute => nil }) }
    end
    assert_raises(Scimable::InvalidRequest) { event(scope: { tenant_key: "tenant-a" }) }
  end

  def test_rejects_unsupported_types_and_conflicting_attributes
    assert_raises(Scimable::InvalidRequest) { event(type: "scimable.token.issued") }
    assert_raises(Scimable::InvalidRequest) { event(resource_type: :user) }
    assert_raises(Scimable::InvalidRequest) { event(operation: :remove) }
    assert_raises(Scimable::InvalidRequest) { event(operation: nil) }
    assert_raises(Scimable::InvalidRequest) { event(type: "scimable.provisioning.failed", operation: :arbitrary, resource_type: :user) }
    assert_raises(Scimable::InvalidRequest) { event(type: "scimable.provisioning.failed", operation: :patch) }
  end

  def test_untrusted_freeform_data_is_not_an_event_attribute
    %i[payload credential exception details email].each do |key|
      assert_raises(ArgumentError) { event(**{ key => "private fixture" }) }
    end
    ["", "person@example.invalid", "Bearer secret", "line\nbreak", "x" * 129, "\xff".b].each do |bad|
      assert_raises(Scimable::InvalidRequest) { event(actor_ref: bad) }
    end
  end

  def test_event_is_immutable_without_freezing_caller_values
    actor = +"client-1"
    type = +"scimable.user.created"
    timestamp = Time.new(2026, 12, 9, 12, 0, 0, "+02:00")
    value = event(type: type, actor_ref: actor, occurred_at: timestamp)
    actor.replace("client-2")
    type.replace("different")
    assert_equal "client-1", value.actor_ref
    assert_equal "scimable.user.created", value.type
    assert_equal 7200, timestamp.utc_offset
    assert_equal 0, value.occurred_at.utc_offset
    assert value.frozen?
    assert value.actor_ref.frozen?
    assert value.occurred_at.frozen?
    assert value.type.frozen?
  end

  def test_serialization_is_explicit_and_contains_no_credential_or_raw_payload
    value = event
    data = value.to_h
    assert_equal %i[version type outcome event_id correlation_id actor_ref scope resource_type operation resource_ref occurred_at].sort, data.keys.sort
    assert_equal 1, data[:version]
    assert_equal({ tenant_key: "tenant-a", directory_key: "directory-a" }, data[:scope])
    assert_equal "2026-12-09T00:00:00.000000Z", data[:occurred_at]
    data[:scope][:tenant_key] = "changed"
    assert_equal "tenant-a", value.to_h[:scope][:tenant_key]
  end

  def test_failed_create_can_have_no_resource_id
    value = event(type: "scimable.provisioning.failed", operation: :create, resource_type: :user, resource_ref: nil)
    assert_nil value.resource_ref
    assert_equal :failed, value.outcome
  end

  def test_rejects_non_time_timestamp
    assert_raises(Scimable::InvalidRequest) { event(occurred_at: "2026-12-09") }
  end
end
