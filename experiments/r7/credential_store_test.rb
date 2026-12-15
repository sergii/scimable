# frozen_string_literal: true

require "minitest/autorun"
require "active_record"
require "tmpdir"
require "timeout"
require "scimable/rails/credential_schema"
require "scimable/rails/schema"
require "scimable/rails/credential_store"

module CredentialLab
  DB = Dir.mktmpdir("scimable-credential-lab-")
  URL = ENV.fetch("SCIMABLE_CREDENTIAL_DATABASE_URL", "sqlite3:#{DB}/credentials.sqlite3")
  ActiveRecord::Base.establish_connection(URL)
  ActiveRecord::Migration.verbose = false
  class BaseMigration < ActiveRecord::Migration[8.1]
    def up
      Scimable::RailsIntegration::Schema.install(self)
      Scimable::RailsIntegration::CredentialSchema.install(self)
    end
    def down
      %i[scim_credential_events scim_client_credentials scim_provisioning_clients scim_memberships scim_groups scim_users scim_directories].each { |table| drop_table(table) }
    end
  end
  ActiveRecord::Base.connection_pool.with_connection do |db|
    abort "Use an empty disposable database" unless (db.tables & %w[scim_directories scim_provisioning_clients scim_client_credentials scim_credential_events]).empty?
  end
  BaseMigration.new.migrate(:up)
  class Directory < ActiveRecord::Base
    self.table_name = "scim_directories"
  end
  class Client < ActiveRecord::Base
    self.table_name = "scim_provisioning_clients"
  end
  class Credential < ActiveRecord::Base
    self.table_name = "scim_client_credentials"
  end
  class Event < ActiveRecord::Base
    self.table_name = "scim_credential_events"
    class_attribute :reject_write, default: false
    before_create { raise ActiveRecord::Rollback if self.class.reject_write }
  end
  Minitest.after_run do
    BaseMigration.new.migrate(:down)
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.remove_entry(DB)
  end
end

class CredentialStoreTest < Minitest::Test
  include CredentialLab
  def setup
    [Event, Credential, Client, Directory].each(&:delete_all)
    Event.reject_write = false
    @a = Scimable::Scope.new(tenant_key: "tenant", directory_key: "one")
    @b = Scimable::Scope.new(tenant_key: "tenant", directory_key: "two")
    [@a, @b].each_with_index do |scope, i|
      Directory.create!(**keys(scope))
      Client.create!(**keys(scope), client_id: "client-#{i}", actor_ref: "actor-#{i}")
    end
    @now = 1000
    @store = Scimable::RailsIntegration::CredentialStore.new(directory: Directory, client: Client,
      credential: Credential, event: Event, key: "a" * 32, key_version: "v1",
      profiles: Scimable::Enterprise::DirectoryProfiles.new([[@a, :okta], [@b, :strict_rfc]]),
      authorize: ->(operator_ref:, **) { operator_ref == "operator" }, clock: -> { @now })
  end
  def keys(s) = { tenant_key: s.tenant_key, directory_key: s.directory_key }
  def issue(**opts)
    @store.enrollment.issue(**{ scope: @a, client_id: "client-0", actor_ref: "actor-0",
      operator_ref: "operator", expires_at: @now + 60 }.merge(opts))
  end
  def revoke(id, **opts)
    @store.enrollment.revoke(**{ scope: @a, client_id: "client-0", credential_id: id,
      operator_ref: "operator" }.merge(opts))
  end
  def test_scope_revocation_overlap_and_current_lookup
    a, b = issue, issue
    first, second = a.take_token!, b.take_token!
    assert_equal "actor-0", @store.verifier.call(first).actor_ref
    assert_equal 2, Credential.count
    assert_equal 2, Event.count
    refute_includes Credential.first.attributes.values, first
    assert_raises(Scimable::NotFound) { revoke(a.credential_id, scope: @b) }
    assert_raises(Scimable::NotFound) { revoke(a.credential_id, scope: @b, client_id: "client-1") }
    ActiveRecord::Base.cache do
      assert @store.verifier.call(first)
      assert revoke(a.credential_id)
      assert_raises(Scimable::Unauthorized) { @store.verifier.call(first) }
    end
    assert revoke(a.credential_id)
    assert_equal 3, Event.count
    assert @store.verifier.call(second)
    Client.find_by!(client_id: "client-0").update!(disabled_at: @now)
    assert_raises(Scimable::Unauthorized) { @store.verifier.call(second) }
    assert_raises(Scimable::Conflict) { issue }
  end
  def test_unknown_client_wrong_actor_and_nested_transaction_fail_closed
    assert_raises(Scimable::Conflict) { issue(scope: @b) }
    assert_raises(Scimable::Conflict) { issue(actor_ref: "foreign") }
    assert_raises(Scimable::Forbidden) { issue(operator_ref: "untrusted") }
    ActiveRecord::Base.transaction do
      assert_raises(Scimable::Forbidden) { issue }
    end
    assert_equal 0, Credential.count
    assert_equal 0, Event.count
  end
  def test_scoped_fk_rejects_foreign_client
    assert_raises(ActiveRecord::InvalidForeignKey) do
      Credential.create!(**keys(@b), client_id: "client-0", credential_id: "x" * 32,
        purpose: "static_bearer", key_version: "v1", fingerprint: "a" * 64, not_before: @now, expires_at: @now + 60)
    end
  end
  def test_unconfigured_directory_cannot_issue
    scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "unconfigured")
    Directory.create!(**keys(scope))
    Client.create!(**keys(scope), client_id: "client-unconfigured", actor_ref: "actor-u")
    assert_raises(Scimable::Conflict) { issue(scope: scope, client_id: "client-unconfigured", actor_ref: "actor-u") }
    assert_equal 0, Credential.count
    assert_equal 0, Event.count
  end

  def parallel(count, &work)
    ready, start = Queue.new, Queue.new
    # Release the main thread's leased connection before starting the workers.
    ActiveRecord::Base.connection_pool.release_connection
    threads = count.times.map do |index|
      Thread.new do
        ready << true
        start.pop
        ActiveRecord::Base.connection_pool.with_connection { work.call(index) }
      end
    end
    Timeout.timeout(20) do
      count.times { ready.pop }
      count.times { start << true }
      threads.map(&:value)
    end
  ensure
    threads&.each { |thread| thread.kill if thread.alive? }
    threads&.each(&:join)
  end

  def test_parallel_enrollment_and_idempotent_revocation
    issued = parallel(4) { issue }
    tokens = issued.map(&:take_token!)
    assert_equal 4, tokens.uniq.size
    assert_equal 4, Credential.count
    assert_equal 4, Event.where(operation: "create").count
    tokens.each { |token| assert @store.verifier.call(token) }
    first = issued.first
    assert_equal [true] * 4, parallel(4) { revoke(first.credential_id) }
    assert_equal 1, Event.where(operation: "revoke", credential_id: first.credential_id).count
    assert_raises(Scimable::Unauthorized) { @store.verifier.call(tokens.first) }
    tokens.drop(1).each { |token| assert @store.verifier.call(token) }
  end

  def test_audit_failure_rolls_back_issuance_and_revocation
    Event.reject_write = true
    assert_raises(Scimable::Conflict) { issue }
    assert_equal 0, Credential.count
    assert_equal 0, Event.count
    Event.reject_write = false
    result = issue
    token = result.take_token!
    Event.reject_write = true
    assert_raises(Scimable::Conflict) { revoke(result.credential_id) }
    assert_nil Credential.first.revoked_at
    assert @store.verifier.call(token)
    assert_equal 1, Event.count
  ensure
    Event.reject_write = false
  end
end
