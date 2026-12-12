# frozen_string_literal: true

require_relative '../batch3/acceptance_test'
require 'scimable/enterprise'

# Uses the disposable database and actual Batch 3 Rack/ActiveRecord stack.
class EnterpriseRailsGuardTest < Minitest::Test
  include Batch3Lab
  E = Scimable::Enterprise

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |scope| CRMable::Directory.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key) }
    @guard = E::DeprovisionGuard.new(budget: E::Budget.new(limit: 1, window: 60))
    ActiveRecord::Base.connection_pool.with_connection do |db|
      raise 'Use disposable database' if db.table_exists?(:batch4_audit)
      db.create_table(:batch4_audit) { |t| t.string :event_id, null: false; t.text :event, null: false }
      db.create_table(:batch4_outbox) { |t| t.string :event_id, null: false; t.text :event, null: false }
      db.add_index(:batch4_audit, :event_id, unique: true)
      db.add_index(:batch4_outbox, :event_id, unique: true)
    end
    writer = ->(table, event) do
      ActiveRecord::Base.connection_pool.with_connection do |db|
        raise 'Not in mutation transaction' unless db.transaction_open?
        db.execute("INSERT INTO #{table} (event_id,event) VALUES (#{db.quote(event.event_id)}, #{db.quote(JSON.generate(event.to_h))})")
      end
      true
    end
    journal = E::MutationJournal.new(key: 'z'*32, audit: ->(e) { writer.call('batch4_audit',e) }, outbox: ->(e) { !@fail_outbox && writer.call('batch4_outbox',e) })
    config = Scimable::RailsIntegration.configure(authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: CRMable::Membership, deprovision_guard: @guard, mutation_journal: journal) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end
    app = config.build(mount_path: ROOT)
    @request = Rack::MockRequest.new(->(env) { app.call(env.merge('SCRIPT_NAME'=>ROOT)) })
  end

  def teardown
    ActiveRecord::Base.connection_pool.with_connection do |db|
      %i[batch4_outbox batch4_audit].each { |table| db.drop_table(table, if_exists: true) }
    end
  end

  def request(verb, path, token: 'a', data: nil, status: 200)
    response = @request.request(verb, path, 'HTTP_AUTHORIZATION'=>"Bearer #{token}", 'CONTENT_TYPE'=>'application/scim+json', input: data ? JSON.generate(data) : '')
    assert_equal status, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def create(name, token: 'a', status: 201)
    request('POST','/Users',token:token,data:{schemas:[USER],userName:name},status:status)
  end

  def deactivate(id, token: 'a', status: 200)
    request('PATCH',"/Users/#{id}",token:token,data:{schemas:[PATCH],Operations:[{op:'replace',path:'active',value:false}]},status:status)
  end

  def count(table)
    ActiveRecord::Base.connection_pool.with_connection { |db| db.select_value("SELECT count(*) FROM #{table}").to_i }
  end

  def test_collision_guard_and_journal_commit_boundary
    first = create('First').fetch('id')
    second = create('Second').fetch('id')
    sibling = create('First',token:'b').fetch('id')
    create('FIRST',status:409)
    assert_equal 3,count('scim_users')
    assert_equal 3,count('batch4_audit')
    refute deactivate(first).fetch('active')
    refute deactivate(first).fetch('active') # No second deprovision attempt.
    deactivate(second,status:403)
    request('DELETE',"/Users/#{second}",status:403)
    assert request('GET',"/Users/#{second}").fetch('active')
    refute deactivate(sibling,token:'b').fetch('active')
    assert_equal 6,count('batch4_audit')
    assert_equal 6,count('batch4_outbox')
    @fail_outbox = true
    create('Rollback',status:500)
    assert_equal 3,count('scim_users')
    assert_equal 6,count('batch4_audit')
    assert_equal 6,count('batch4_outbox')
  end
end
