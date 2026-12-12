# frozen_string_literal: true

require_relative '../batch3/acceptance_test'
require 'scimable/rails/replay_ledger'

class Batch5ClosureTest < Minitest::Test
  include Batch3Lab
  S = Scimable
  P = S::Protocol
  EXT = P::EnterpriseUserAttributes::URN
  BULK = S::Rack::BulkEndpoint::REQUEST
  KEY = 'closure-key-00001'
  class CycleUser < ActiveRecord::Base
    self.table_name = 'batch5_cycle_users'
  end
  class Journal < ActiveRecord::Base
    self.table_name = 'batch5_cycle_journal'
  end
  class Ledger < ActiveRecord::Base
    self.table_name = 'batch5_replay_ledger'
  end

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |scope| CRMable::Directory.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key) }
    ActiveRecord::Base.connection_pool.with_connection do |db|
      db.create_table(CycleUser.table_name) do |t|
        t.string :tenant_key, null: false
        t.string :directory_key, null: false
        t.string :scim_id, null: false
        t.string :user_name, null: false
        t.boolean :active, null: false
        t.string :manager_id
        t.string :department
      end
      db.add_index CycleUser.table_name, %i[tenant_key directory_key scim_id], unique: true
      db.add_index CycleUser.table_name, %i[tenant_key directory_key user_name], unique: true
      db.add_foreign_key CycleUser.table_name, CycleUser.table_name, column: %i[tenant_key directory_key manager_id], primary_key: %i[tenant_key directory_key scim_id]
      db.create_table(Journal.table_name) { |t| t.string :operation, null: false }
      db.create_table(Ledger.table_name) do |t|
        %i[tenant_key directory_key replay_key fingerprint].each { |column| t.string column, null: false }
        t.text :receipt, null: false
      end
      db.add_index Ledger.table_name, %i[tenant_key directory_key replay_key], unique: true
    end
    [CycleUser, Journal, Ledger].each(&:reset_column_information)
    @owner = CONFIG.storage.method(:transaction)
    @authorized = true
    @replay_allowed = true
    @errors = []
    @ledger = S::RailsIntegration::ReplayLedger.new(model: Ledger, connection_pool: CRMable::Directory.connection_pool)
    @cycle_app = S::Rack::Application.new(authentication: AUTH, authorize_discovery: ->(**) { true },
      authorize_bulk: ->(**) { true }, cycle_unit_of_work: @owner,
      users: { adapter: method(:cycle_adapter), unit_of_work: @owner, enterprise_attributes: true, versioned: true,
        authorize: ->(operation:, payload:, **) { (@authorized || operation != :patch) && !(@deny_manager_create && operation == :create && payload.dig(:enterprise, :manager)) }, mutation_journal: ->(operation:, **) {
          Journal.create!(operation: operation.to_s)
          !(@fail_journal && operation == :patch)
        } }, on_error: ->(e, _) { @errors << e })
    policy = ->(principal:, operation:, **) { principal.actor_ref != 'read-only' || %i[list fetch].include?(operation) }
    journal = ->(operation:, **) { Journal.create!(operation: operation.to_s); !@fail_replay_journal }
    @replay_app = S::Rack::Application.new(authentication: AUTH, authorize_discovery: ->(**) { true },
      users: CONFIG.storage.endpoint(:users, authorize: policy).merge(groups_path: ROOT + '/Groups', versioned: true, mutation_journal: journal),
      groups: CONFIG.storage.endpoint(:groups, authorize: policy).merge(versioned: true, mutation_journal: journal))
    @service = replay_service
  end

  def teardown
    ActiveRecord::Base.connection_pool.with_connection do |db|
      [Ledger, Journal, CycleUser].each { |m| db.drop_table(m.table_name, if_exists: true) }
    end
  end

  def scope_keys(scope) = { tenant_key: scope.tenant_key, directory_key: scope.directory_key }

  def snapshot(row)
    result = { id: row.scim_id, user_name: row.user_name, active: row.active }
    enterprise = {}
    enterprise[:manager] = { value: row.manager_id } if row.manager_id
    enterprise[:department] = row.department if row.department
    result[:enterprise] = enterprise unless enterprise.empty?
    result
  end

  def cycle_adapter(scope:, operation:, resource_id:, payload:, **)
    rows = CycleUser.unscoped.where(scope_keys(scope))
    case operation
    when :create
      id = SecureRandom.uuid
      row = rows.create!(scim_id: id, user_name: payload.fetch(:user_name), active: payload.fetch(:active),
        manager_id: payload.dig(:enterprise, :manager, :value), department: payload.dig(:enterprise, :department))
      snapshot(row)
    when :patch
      row = rows.find_by!(scim_id: resource_id)
      updated = S::UserData.apply_patch(snapshot(row), payload)
      row.update!(manager_id: updated.dig(:enterprise, :manager, :value), department: updated.dig(:enterprise, :department))
      snapshot(row)
    when :fetch
      snapshot(rows.find_by!(scim_id: resource_id))
    else raise S::InvalidRequest
    end
  rescue ActiveRecord::RecordNotUnique
    raise S::Conflict
  rescue ActiveRecord::RecordNotFound
    raise S::NotFound
  end

  def post(name, ref, department: 'Research')
    { method: 'POST', path: '/Users', bulkId: name, data: { schemas: [USER, EXT], userName: name,
      EXT => { manager: { value: 'bulkId:' + ref }, department: department } } }
  end

  def bulk(operations, token: 'a', limit: nil)
    data = { schemas: [BULK], Operations: operations }
    data[:failOnErrors] = limit if limit
    response = Rack::MockRequest.new(->(env) { @cycle_app.call(env.merge('SCRIPT_NAME' => ROOT)) }).post('/Bulk',
      'HTTP_AUTHORIZATION' => "Bearer #{token}", 'CONTENT_TYPE' => 'application/scim+json', input: JSON.generate(data))
    assert_equal 200, response.status, "#{response.body} #{@errors.map(&:message)}"
    JSON.parse(response.body).fetch('Operations')
  end

  def test_two_phase_cycles_and_downstream_reference
    result = bulk([post('downstream', 'b'), post('a', 'b'), post('b', 'c'), post('c', 'a')])
    assert_equal %w[201 201 201 201], result.map { |r| r['status'] }
    rows = CycleUser.all.index_by(&:user_name)
    %w[a b c downstream].zip(%w[b c a b]).each do |source, target|
      assert_equal rows.fetch(target).scim_id, rows.fetch(source).manager_id
      assert_equal 'Research', rows.fetch(source).department
    end
    result.each do |entry|
      id = entry.fetch('location').split('/').last
      fetched = Rack::MockRequest.new(->(env) { @cycle_app.call(env.merge('SCRIPT_NAME' => ROOT)) }).get('/Users/' + id, 'HTTP_AUTHORIZATION' => 'Bearer a')
      assert_equal 200, fetched.status
      assert_equal fetched['etag'], entry['version']
    end
    assert_equal 7, Journal.count
    other = bulk([post('a','b'),post('b','a')], token: 'b')
    assert_equal %w[201 201], other.map { |r| r['status'] }
    assert_equal 6, CycleUser.count
    assert_raises(ActiveRecord::InvalidForeignKey) { rows.fetch('a').update!(manager_id: other.first['location'].split('/').last) }
  end

  def test_cycle_policy_failure_and_journal_failure_roll_back
    @authorized = false
    assert_equal %w[409 409], bulk([post('a','b'),post('b','a')]).map { |r| r['status'] }
    assert_equal 0, CycleUser.count
    assert_equal 0, Journal.count
    @authorized = true
    @fail_journal = true
    assert_equal %w[409 409], bulk([post('a','b'),post('b','a')], limit: 1).map { |r| r['status'] }
    assert_equal 0, CycleUser.count
    assert_equal 0, Journal.count
    @fail_journal = false
    assert_equal %w[201 201], bulk([post('a','b'),post('b','a')]).map { |r| r['status'] }
  end

  def test_complete_create_policy_and_duplicate_manager_keys
    @deny_manager_create = true
    assert_equal %w[409 409], bulk([post('a','b'),post('b','a')]).map { |r| r['status'] }
    assert_equal 0, CycleUser.count
    assert_equal 0, Journal.count
    @deny_manager_create = false
    malformed = post('a','b')
    malformed[:data][EXT]['Manager'] = { 'value' => 'duplicate' }
    assert_equal %w[409 409], bulk([malformed,post('b','a')]).map { |r| r['status'] }
    assert_equal 0, CycleUser.count
    assert_equal 0, Journal.count
  end

  def test_self_cycle_and_failure_isolated_from_other_component
    assert_equal ['201'], bulk([post('self','self')]).map { |r| r['status'] }
    self_row = CycleUser.sole
    assert_equal self_row.scim_id, self_row.manager_id
    @authorized = false
    independent = { method: 'POST', path: '/Users', data: { schemas: [USER], userName: 'independent' } }
    result = bulk([post('a','b'),post('b','a'),independent])
    assert_equal %w[409 409 201], result.map { |r| r['status'] }
    assert_equal %w[independent self], CycleUser.order(:user_name).pluck(:user_name)
  end

  def replay_service(ledger: @ledger, key: 'z' * 32)
    @replay_app.production_replay(unit_of_work: @owner, ledger: ledger, key: key, root: ROOT,
      authorize: ->(principal:, **) { @replay_allowed && principal.actor_ref != 'read-only' })
  end

  def envelope(method: 'POST', path: '/Users', body: { schemas: [USER], userName: 'private-replay-name' }, **extra)
    doc = { method: method, path: path }.merge(extra)
    doc[:body] = JSON.generate(body) if body
    JSON.generate(doc)
  end

  def record(raw = envelope, token: 'a', key: KEY, service: @service)
    service.record(raw: raw, credential: token, request_id: key)
  end

  def replay(raw = envelope, token: 'a', key: KEY, service: @service, execute: true)
    service.replay(raw: raw, credential: token, request_id: key, execute: execute)
  end

  def test_production_replay_original_receipt_and_restart
    assert_equal :dry_run, replay(execute: false).state
    assert_equal :unknown, replay.state
    assert_equal 0, CRMable::User.count
    original = record
    assert_equal :recorded, original.state
    assert_equal 201, original.status
    restarted = replay_service
    assert_equal original.response, replay(service: restarted).response
    assert_equal original.response, record(service: restarted).response
    assert_equal 1, CRMable::User.count
    assert_equal 1, Ledger.count
    assert_equal 1, Journal.count
    refute_match(/private-replay-name/, Ledger.sole.receipt)
    refute_match(/private-replay-name/, original.inspect)
    assert_raises(S::Conflict) { replay(envelope(body: { schemas: [USER], userName: 'different' })) }
    assert_equal :unknown, replay(token: 'b').state
    assert_raises(S::Forbidden) { replay(token: 'read-only') }
    assert_raises(S::Unauthorized) { replay(token: 'invalid') }
    @replay_allowed = false
    assert_raises(S::Forbidden) { replay }
    assert_equal 1, CRMable::User.count
  end

  def test_replay_write_failure_rolls_back_and_stale_receipt_never_dispatches
    broken = Object.new
    ledger = @ledger
    broken.define_singleton_method(:lookup) { |**args| ledger.lookup(**args) }
    broken.define_singleton_method(:insert!) { |**args| ledger.insert!(**args); false }
    assert_raises(TypeError) { record(service: replay_service(ledger: broken)) }
    assert_equal 0, CRMable::User.count
    assert_equal 0, Ledger.count
    assert_equal 0, Journal.count
    @fail_replay_journal = true
    assert_equal :rejected, record.state
    assert_equal 0, CRMable::User.count
    assert_equal 0, Ledger.count
    assert_equal 0, Journal.count
    @fail_replay_journal = false
    assert_equal :unknown, replay.state
    result = record
    assert_equal 201, result.status
    Ledger.sole.update!(receipt: 'bad')
    assert_raises(TypeError) { replay }
    assert_raises(TypeError) { record }
    assert_equal 1, CRMable::User.count
  end

  def test_replay_conditional_failure_is_not_enrolled
    initial = record
    id = JSON.parse(initial.response.last.first).fetch('id')
    stale = envelope(method: 'PATCH', path: '/Users/' + id, body: { schemas: [PATCH], Operations: [{ op: 'replace', path: 'active', value: false }] }, ifMatch: '"' + '0' * 64 + '"')
    failed = record(stale, key: 'closure-key-00004')
    assert_equal :rejected, failed.state
    assert_equal 412, failed.status
    assert_equal :unknown, replay(stale, key: 'closure-key-00004').state
    assert_equal 1, Ledger.count
    assert CRMable::User.sole.active
  end

  def test_replay_patch_and_delete_return_original_receipts
    initial = record
    id = JSON.parse(initial.response.last.first).fetch('id')
    put = envelope(method: 'PUT', path: '/Users/' + id, body: { schemas: [USER], userName: 'Renamed' }, ifMatch: initial.response[1].fetch('etag'))
    replaced = record(put, key: 'closure-key-00005')
    assert_equal 200, replaced.status
    update = envelope(method: 'PATCH', path: '/Users/' + id, body: { schemas: [PATCH], Operations: [{ op: 'replace', path: 'active', value: false }] }, ifMatch: replaced.response[1].fetch('etag'))
    changed = record(update, key: 'closure-key-00002')
    assert_equal 200, changed.status
    removal = envelope(method: 'DELETE', path: '/Users/' + id, body: nil, ifMatch: changed.response[1].fetch('etag'))
    removed = record(removal, key: 'closure-key-00003')
    assert_equal 204, removed.status
    assert_equal removed.response, replay(removal, key: 'closure-key-00003').response
    assert_equal changed.response, replay(update, key: 'closure-key-00002').response
    assert_equal 0, CRMable::User.count
    assert_equal replaced.response, replay(put, key: 'closure-key-00005').response
    assert_equal 4, Ledger.count
    assert_equal 4, Journal.count
  end

  def test_group_membership_replay_and_wrong_mount_rejected
    initial = record
    id = JSON.parse(initial.response.last.first).fetch('id')
    group_request = envelope(path: '/Groups', body: { schemas: [GROUP], displayName: 'Team', members: [{ value: id }] })
    created = record(group_request, key: 'closure-key-00006')
    assert_equal 201, created.status
    assert_equal created.response, replay(group_request, key: 'closure-key-00006').response
    assert_equal 1, CRMable::Group.count
    assert_equal 1, CRMable::Membership.count
    assert_equal 2, Ledger.count
    assert_equal 2, Journal.count
    assert_raises(ArgumentError) do
      @replay_app.production_replay(root: '/wrong', unit_of_work: @owner, ledger: @ledger, key: 'z' * 32, authorize: ->(**) { true })
    end
  end

  def test_concurrent_original_enrollment
    if ActiveRecord::Base.connection_pool.with_connection { |db| db.adapter_name } == 'PostgreSQL'
      gate = Queue.new
      workers = 2.times.map { Thread.new { gate.pop; record } }
      2.times { gate << true }
      results = workers.map(&:value)
      assert_equal %i[recorded replayed], results.map(&:state).sort
      assert_equal results[0].response, results[1].response
    else
      assert_equal :recorded, record.state
      assert_equal :replayed, record.state
    end
    assert_equal 1, CRMable::User.count
    assert_equal 1, Ledger.count
  end

  def test_replay_rejects_arbitrary_destinations_and_unenrolled_originals
    %w[https://outside.invalid/Users /Users/../Groups /Bulk /Users?filter=x].each do |path|
      assert_raises(S::InvalidRequest) { replay(envelope(path: path)) }
    end
    assert_equal :unknown, replay.state
    assert_equal 0, CRMable::User.count
  end
end
