# frozen_string_literal: true

require_relative "../batch3/acceptance_test"
require "generators/scimable/install/install_generator"
require "generators/scimable/resource/resource_generator"
require "generators/scimable/doctor/doctor_generator"

module EmbeddedLab
  OPTIONS = { id: :provisioning_id, folded_label: :normalized_name,
    ownership: :directory_assignment, delete: :destroy_assignment }.freeze
  Mapping = Scimable::RailsIntegration::EmbeddedMapping

  class Assignment < ActiveRecord::Base
    self.table_name = "directory_assignments"
    include Scimable::Model
    scim_resource :user, **OPTIONS do |m|
      m.attribute :userName, maps_to: :email
      m.attribute :active, maps_to: :enabled
      m.attribute :externalId, maps_to: :provider_key
      m.attribute :name do |n|
        n.attribute :givenName, maps_to: :first_name
        n.attribute :familyName, maps_to: :last_name
      end
      m.attribute :emails, maps_to: :contacts
      m.attribute :title, maps_to: :job_title
    end
  end

  class Team < ActiveRecord::Base
    self.table_name = "directory_teams"
  end

  class Membership < ActiveRecord::Base
    self.table_name = "directory_team_memberships"
  end

  class Audit < ActiveRecord::Base
    self.table_name = "embedded_audit"
  end

  class Login < ActiveRecord::Base
    self.table_name = "shared_logins"
  end

  TABLES = %i[directory_team_memberships directory_teams directory_assignments embedded_audit shared_logins].freeze
  MODELS = [Membership, Team, Assignment, Audit, Login].freeze

  def self.user_mapping(model = Assignment)
    Mapping.define(:user, model: model, **OPTIONS) do |m|
      m.attribute :userName, maps_to: :email
      m.attribute :active, maps_to: :enabled
      m.attribute :externalId, maps_to: :provider_key
      m.attribute :name do |n|
        n.attribute :givenName, maps_to: :first_name
        n.attribute :familyName, maps_to: :last_name
      end
      m.attribute :emails, maps_to: :contacts
      m.attribute :title, maps_to: :job_title
    end
  end

  def self.group_mapping(model = Team)
    Mapping.define(:group, model: model, **OPTIONS) { |m| m.attribute :displayName, maps_to: :team_name }
  end

  ActiveRecord::Base.connection_pool.with_connection do |db|
    db.create_table :shared_logins do |t|
      t.string :email, null: false
    end
    { directory_assignments: :email, directory_teams: :team_name }.each do |table, name|
      db.create_table table do |t|
        t.string :tenant_key, null: false
        t.string :directory_key, null: false
        t.string :provisioning_id, null: false
        t.string :normalized_name, null: false
        t.string name, null: false
        if table == :directory_assignments
          t.boolean :enabled, null: false
          t.string :provider_key
          t.string :first_name
          t.string :last_name
          t.string :job_title
          t.json :contacts, null: false, default: []
          t.string :private_note, default: "host only"
          t.bigint :login_id
        end
      end
      db.add_index table, %i[tenant_key directory_key provisioning_id], unique: true
      db.add_index table, %i[tenant_key directory_key normalized_name], unique: table == :directory_assignments
      db.add_foreign_key table, :scim_directories, column: %i[tenant_key directory_key], primary_key: %i[tenant_key directory_key]
    end
    db.add_foreign_key :directory_assignments, :shared_logins, column: :login_id
    db.create_table :directory_team_memberships do |t|
      t.string :tenant_key, null: false
      t.string :directory_key, null: false
      t.string :user_id, null: false
      t.string :group_id, null: false
    end
    db.add_index :directory_team_memberships, %i[tenant_key directory_key group_id user_id], unique: true
    { user_id: :directory_assignments, group_id: :directory_teams }.each do |column, table|
      db.add_foreign_key :directory_team_memberships, table, column: [:tenant_key, :directory_key, column],
        primary_key: %i[tenant_key directory_key provisioning_id]
    end
    db.create_table :embedded_audit do |t|
      t.string :resource_id, null: false
    end
  end
  Minitest.after_run { ActiveRecord::Base.connection_pool.with_connection { |db| TABLES.each { |table| db.drop_table table } } }
end

class Batch5EmbeddedModeTest < Minitest::Test
  include Batch3Lab
  E = EmbeddedLab
  RI = Scimable::RailsIntegration

  def setup
    E::MODELS.each(&:delete_all)
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
    @deny_delete = false
    @deny_journal = false
    @config = config
    @app = @config.build(mount_path: ROOT)
  end

  def teardown
    E::MODELS.each(&:delete_all)
  end

  def options
    { authentication: AUTH, authorize_discovery: ->(**) { true },
      authorize: ->(principal:, operation:, **) { principal.actor_ref != "read-only" || %i[list fetch].include?(operation) },
      directory: CRMable::Directory, membership: E::Membership,
      deprovision_guard: ->(**) { !@deny_delete },
      mutation_journal: ->(resource_id:, response:, **) {
        id = resource_id || JSON.parse(response.last.join).fetch("id")
        E::Audit.create!(resource_id: id)
        !@deny_journal
      } }
  end

  def config(user_mapping: E::Assignment, **overrides)
    RI.configure(**options.merge(integration_mode: :embedded).merge(overrides)) do |c|
      c.embedded_resource user_mapping
      c.embedded_resource E.group_mapping
    end
  end

  def request(method, path, token: "a", body: nil, expected: 200, app: @app)
    response = Rack::MockRequest.new(->(env) { app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def create(name = "Ada@example.test", token: "a", expected: 201, **fields)
    request("POST", "/Users", token: token, expected: expected,
      body: { schemas: [USER], userName: name, active: true }.merge(fields))
  end

  def patch(path, *operations, token: "a", expected: 200)
    request("PATCH", path, token: token, expected: expected, body: { schemas: [PATCH], Operations: operations })
  end

  def test_modes_and_declarations_are_explicit_and_equivalent
    assert_equal :embedded, @config.integration_mode
    assert_instance_of RI::EmbeddedStorage, @config.storage
    assert_equal E.user_mapping.options, E::Assignment.scim_resource_mapping.options
    assert_equal E.user_mapping.attributes, E::Assignment.scim_resource_mapping.attributes
    assert E::Assignment.scim_resource_mapping.frozen?
    assert E::Assignment.scim_resource_mapping.attributes.frozen?
    assert_raises(ArgumentError) { config(integration_mode: :invalid) }
    assert_raises(ArgumentError) { config(deprovision_guard: nil) }
    assert_raises(ArgumentError) { config(integration_mode: :dedicated) }
    assert_raises(ArgumentError) { config(user_mapping: E::Login) }
    assert_raises(ArgumentError) do
      E::Mapping.define(:user, model: E::Assignment, **E::OPTIONS.merge(ownership: :shared_login)) { |m| m.attribute :userName, maps_to: :email }
    end
    assert_raises(ArgumentError) do
      E::Mapping.define(:user, model: E::Assignment, **E::OPTIONS) do |m|
        m.attribute :userName, maps_to: :email
        m.attribute :active, maps_to: :enabled
        m.attribute :password, maps_to: :private_note
      end
    end
    assert_raises(ArgumentError) do
      E::Mapping.define(:user, model: E::Assignment, **E::OPTIONS) do |m|
        m.attribute :userName, maps_to: :email
        m.attribute :active, maps_to: :enabled
        m.attribute :title, maps_to: :email
      end
    end
    detached = config(user_mapping: E.user_mapping).build(mount_path: ROOT)
    assert_equal request("GET", "/Schemas"), request("GET", "/Schemas", app: detached)
    dedicated = CRMable.configure(authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true })
    assert_equal :dedicated, dedicated.integration_mode
    assert_instance_of RI::Storage, (dedicated.build(mount_path: ROOT); dedicated.storage)
    assert_raises(ArgumentError) { RI.dedicated(users: CRMable::User, groups: CRMable::Group, **options, integration_mode: :embedded) }
  end

  def test_direct_columns_nested_profile_and_discovery
    doc = create(name: { givenName: "Ada", familyName: "Lovelace" }, title: "Engineer", externalId: "external-1",
      emails: [{ value: "ada@example.test", type: "work" }])
    path = "/Users/#{doc.fetch("id")}"
    record = E::Assignment.find_by!(provisioning_id: doc.fetch("id"))
    assert_equal "Ada@example.test", record.email
    assert_equal "ada@example.test", record.normalized_name
    assert_equal "Ada", record.first_name
    assert_equal "Engineer", record.job_title
    assert_equal "external-1", record.provider_key
    assert_equal "host only", record.private_note
    refute doc.key?("private_note")
    refute doc.key?("login_id")
    assert_equal doc, request("GET", path)
    schema = request("GET", "/Schemas/#{USER}")
    names = schema.fetch("attributes").map { |a| a.fetch("name") }
    assert_includes names, "title"
    refute_includes names, "locale"
    refute_includes names, "phoneNumbers"
    nested = schema.fetch("attributes").find { |a| a["name"] == "name" }
    assert_equal %w[familyName givenName], nested.fetch("subAttributes").map { |a| a.fetch("name") }.sort
    query = URI.encode_www_form(filter: 'name.givenName eq "ADA" and emails[type eq "work"]')
    assert_equal 1, request("GET", "/Users?#{query}").fetch("totalResults")
    doc = patch(path, { op: "replace", path: "name.givenName", value: "Grace" },
      { op: "replace", path: "emails[type eq \"work\"].value", value: "grace@example.test" })
    assert_equal "Grace", record.reload.first_name
    assert_equal "grace@example.test", record.contacts.first.fetch("value")
    assert_equal "Lovelace", doc.dig("name", "familyName")
    patch(path, { op: "replace", path: "name.middleName", value: "Not mapped" }, expected: 400)
    create("Other", expected: 400, locale: "en")
    create("Other", expected: 400, locale: nil)
    request("GET", "/Users?#{URI.encode_www_form(filter: 'locale eq "en"')}", expected: 400)
    assert_equal doc, request("GET", path)
    request("PUT", path, body: { schemas: [USER], userName: "New", active: false })
    record.reload
    assert_nil record.first_name
    assert_empty record.contacts
    refute record.enabled
    assert_equal "host only", record.private_note
  end

  def test_scope_membership_identity_and_transaction
    login = E::Login.create!(email: "Ada@example.test")
    owner = create
    foreign = create(token: "b")
    assert_equal 2, E::Assignment.count
    path = "/Users/#{owner.fetch("id")}"
    record = E::Assignment.find_by!(provisioning_id: owner.fetch("id"))
    assert_nil record.login_id
    record.update!(login_id: login.id)
    create("ADA@example.test", expected: 409)
    %w[b c].each do |token|
      request("GET", path, token: token, expected: 404)
      patch(path, { op: "replace", path: "active", value: false }, token: token, expected: 404)
      request("DELETE", path, token: token, expected: 404)
    end
    group = request("POST", "/Groups", expected: 201, body: { schemas: [GROUP], displayName: "Engineering" })
    gpath = "/Groups/#{group.fetch("id")}"
    patch(gpath, { op: "add", path: "members", value: [{ value: owner.fetch("id") }] })
    patch(gpath, { op: "add", path: "members", value: [{ value: owner.fetch("id") }] })
    assert_equal 1, E::Membership.count
    patch(gpath, { op: "replace", path: "displayName", value: "Wrong" },
      { op: "add", path: "members", value: [{ value: foreign.fetch("id") }] }, expected: 400)
    assert_equal "Engineering", E::Team.sole.team_name
    assert_equal 1, E::Membership.count
    journal_count = E::Audit.count
    @deny_journal = true
    patch(path, { op: "replace", path: "title", value: "Rollback" }, expected: 500)
    request("DELETE", path, expected: 500)
    assert_equal journal_count, E::Audit.count
    assert_equal 1, E::Membership.count
    assert_nil record.reload.job_title
    @deny_journal = false
    @deny_delete = true
    patch(path, { op: "replace", path: "active", value: false }, expected: 403)
    request("DELETE", gpath, expected: 403)
    request("DELETE", path, expected: 403)
    @deny_delete = false
    request("DELETE", path, expected: 204)
    assert E::Login.exists?(login.id)
    assert E::Assignment.exists?(provisioning_id: foreign.fetch("id"))
    assert_equal 0, E::Membership.count
    request("GET", path, expected: 404)
  end

  def test_mode_specific_generator_and_doctor
    Dir.mktmpdir do |dir|
      business = File.join(dir, "app/models/customer.rb")
      FileUtils.mkdir_p(File.dirname(business))
      File.write(business, "class Customer; end\n")
      install = Scimable::Generators::InstallGenerator
      install.start(["--mode=embedded"], destination_root: dir)
      first = Dir.glob("#{dir}/**/*", File::FNM_DOTMATCH).select { |file| File.file?(file) }.to_h { |file| [file, File.read(file)] }
      install.start(["--mode=embedded"], destination_root: dir)
      assert_equal first, Dir.glob("#{dir}/**/*", File::FNM_DOTMATCH).select { |file| File.file?(file) }.to_h { |file| [file, File.read(file)] }
      assert_equal "class Customer; end\n", File.read(business)
      assert_empty Dir.glob("#{dir}/db/migrate/*")
      assert_empty Dir.glob("#{dir}/app/models/scim/*")
      assert_raises(Thor::Error) { install.new([], { mode: "dedicated" }, { destination_root: dir }).install_files }
      Scimable::Generators::ResourceGenerator.start(["users", "Customer", "--mode=embedded"], destination_root: dir)
      assert_includes File.read(File.join(dir, "config/scimable/users.rb")), "EmbeddedMapping.define"
    end
    previous = Rails.application.config.x.scimable
    Rails.application.config.x.scimable = @config
    doctor = Scimable::Generators::DoctorGenerator
    assert_raises(Thor::Error) { doctor.new([], { mode: "dedicated" }).check_configuration }
    doctor.new([], { mode: "embedded" }).check_configuration
  ensure
    Rails.application.config.x.scimable = previous if defined?(previous)
  end
end
