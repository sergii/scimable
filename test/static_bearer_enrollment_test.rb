# frozen_string_literal: true

require "minitest/autorun"
require "scimable/enterprise"

class StaticBearerEnrollmentTest < Minitest::Test
  E = Scimable::Enterprise
  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "tenant", directory_key: "two")
    @now = 1_000
    @rows = {}
    @profiles = E::DirectoryProfiles.new([[@scope, :okta], [@other, :strict_rfc]])
    @verifier = E::OpaqueCredentials.new(key: "k" * 32, profiles: @profiles,
      lookup: ->(fingerprint) { @rows[fingerprint]&.fetch(:record) }, clock: -> { @now })
    @enrollment = E::StaticBearerEnrollment.new(verifier: @verifier, clock: -> { @now },
      authorize: ->(operator_ref:, **) { operator_ref == "operator" },
      persist: ->(**row) {
        next false unless row[:client_id] == "client" && row[:scope].equal?(@scope)
        @rows[row.fetch(:fingerprint)] = row
        true
      },
      revoke: ->(scope:, client_id:, credential_id:, revoked_at:, **) {
        found = @rows.values.find { |row| row[:scope].equal?(scope) && row[:client_id] == client_id && row[:credential_id] == credential_id }
        next false unless found
        record = found.fetch(:record)
        found[:record] = E::OpaqueCredentials::Record.new(**record.to_h.merge(revoked_at: record.revoked_at || revoked_at))
        true
      })
  end

  def issue(**overrides)
    @enrollment.issue(**{ scope: @scope, client_id: "client", actor_ref: "provisioner",
      operator_ref: "operator", expires_at: @now + 60 }.merge(overrides))
  end

  def revoke(id, **overrides)
    @enrollment.revoke(**{ scope: @scope, client_id: "client", credential_id: id,
      operator_ref: "operator" }.merge(overrides))
  end

  def test_generated_secret_once_fingerprinted_and_revocable
    issued = issue
    assert_raises(Scimable::InvalidRequest) { issued.to_json }
    assert_raises(Scimable::InvalidRequest) { Marshal.dump(issued) }
    assert_raises(Scimable::InvalidRequest) { issued.dup }
    token = issued.take_token!
    assert_equal 43, token.bytesize
    refute_includes issued.inspect, token
    refute_includes @rows.inspect, token
    assert_raises(Scimable::InvalidRequest) { issued.take_token! }
    row = @rows.fetch(@verifier.fingerprint(token))
    assert_equal :static_bearer, row.fetch(:purpose)
    assert_equal issued.credential_id, row.fetch(:credential_id)
    assert_equal "provisioner", @verifier.call(token).actor_ref
    assert_equal :okta, @verifier.call(token).compatibility_profile
    assert_raises(Scimable::NotFound) { revoke(issued.credential_id, scope: @other) }
    assert_raises(Scimable::NotFound) { revoke(issued.credential_id, client_id: "other") }
    assert_equal "provisioner", @verifier.call(token).actor_ref
    assert revoke(issued.credential_id)
    assert_raises(Scimable::Unauthorized) { @verifier.call(token) }
  end

  def test_explicit_overlap_and_expiry
    first, second = issue, issue
    a, b = first.take_token!, second.take_token!
    refute_equal a, b
    refute_equal first.credential_id, second.credential_id
    assert @verifier.call(a)
    assert @verifier.call(b)
    assert revoke(first.credential_id)
    assert_raises(Scimable::Unauthorized) { @verifier.call(a) }
    assert @verifier.call(b)
    @now += 60
    assert_raises(Scimable::Unauthorized) { @verifier.call(b) }
  end

  def test_invalid_or_denied_enrollment_does_not_persist
    assert_raises(Scimable::Forbidden) { issue(operator_ref: "unknown") }
    assert_raises(Scimable::InvalidRequest) { issue(expires_at: @now) }
    assert_raises(Scimable::InvalidRequest) { issue(expires_at: @now + E::StaticBearerEnrollment::MAX_LIFETIME + 1) }
    assert_raises(Scimable::InvalidRequest) { issue(client_id: "bad id") }
    assert_raises(Scimable::Conflict) { issue(scope: @other) }
    assert_empty @rows
    assert_raises(Scimable::InvalidRequest) { revoke("bad") }
  end

  def test_operator_cannot_revoke_without_authorization
    issued = issue
    token = issued.take_token!
    assert_raises(Scimable::Forbidden) { revoke(issued.credential_id, operator_ref: "unknown") }
    assert @verifier.call(token)
  end
end
