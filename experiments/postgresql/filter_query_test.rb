# frozen_string_literal: true

require "minitest/autorun"
require_relative "filter_query"

class PostgreSQLFilterQueryTest < Minitest::Test
  P = Scimable::Protocol
  F = P::Filter

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @transaction = PostgresReferenceTransaction.new(connection_factory: -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) })
    @registry = P::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: false,
      enterprise_attributes: false, groups_path: nil }, groups: { external_ids: false })
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @scopes = [@scope, Scimable::Scope.new(tenant_key: "a", directory_key: "two"), Scimable::Scope.new(tenant_key: "b", directory_key: "one")]
    @users = %w[Alpha Straße Émile 100%_literal O'Reilly].each_with_index.map { |name, i| { "id" => "u#{i}", "userName" => name, "active" => i.even? } }
    @groups = [ { "id" => "g0", "displayName" => "Alpha", "members" => [{ "value" => "u0" }, { "value" => "u1" }] },
      { "id" => "g1", "displayName" => "Straße", "members" => [{ "value" => "u2" }] }, { "id" => "g2", "displayName" => "Empty", "members" => [] } ]
    @scopes.each_with_index do |scope, i|
      keys = [scope.tenant_key, scope.directory_key]
      @users.each do |row|
        name = i.zero? ? row.fetch("userName") : "Foreign #{i} #{row.fetch('userName')}"
        @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,$3,$4,$5,$6)", keys + [row.fetch("id"), name, name.downcase(:fold), row.fetch("active")])
      end
      @groups.each do |row|
        name = i.zero? ? row.fetch("displayName") : "Foreign #{i} #{row.fetch('displayName')}"
        @admin.exec_params("INSERT INTO scim_lab.groups VALUES ($1,$2,$3,$4,$5)", keys + [row.fetch("id"), name, name.downcase(:fold)])
        members = i.zero? ? row.fetch("members") : [{ "value" => "u4" }]
        members.each do |member|
          @admin.exec_params("INSERT INTO scim_lab.memberships VALUES ($1,$2,$3,$4)", keys + [row.fetch("id"), member.fetch("value")])
        end
      end
    end
  end

  def teardown
    @admin&.close
  end

  def query(type)
    PostgresReferenceFilterQuery.new(transaction: @transaction, resource_type: type)
  end

  def assert_differential(type, filters, rows)
    compiler = F::Compiler.new(registry: @registry, resource_type: type)
    storage = query(type)
    filters.each do |filter|
      reference = compiler.compile(filter)
      expected = rows.select { |row| reference.match?(row) }.map { |row| row.fetch("id") }.sort
      page = storage.page(scope: @scope, filter: filter)
      assert_equal expected, page.ids, filter
      assert_equal expected.size, page.total_results, filter
      [1, 2, expected.size + 1].uniq.each do |start|
        page = storage.page(scope: @scope, filter: filter, start_index: start, count: 1)
        assert_equal expected.slice(start - 1, 1) || [], page.ids, filter
        assert_equal expected.size, page.total_results, filter
      end
      page = storage.page(scope: @scope, filter: filter, count: 0)
      assert_empty page.ids
      assert_equal expected.size, page.total_results, filter
    end
  end

  def test_users_differential
    filters = %w[eq ne co sw ew gt ge lt le].product(["STRASSE", "", "%_", "é", "O'Reilly"]).map { |op, value| "userName #{op} #{JSON.generate(value)}" }
    filters += ['id pr', 'id eq "u0"', 'ID EQ "U0"', 'userName pr', 'active pr', 'active eq false', 'active ne true', 'active eq null', 'active ne null',
      'userName eq null', 'not(userName eq "Straße")', 'active eq true and (userName sw "a" or userName co "é")',
      'userName eq "x\" OR TRUE --"']
    assert_differential("User", filters, @users)
  end

  def test_groups_and_correlated_value_paths_differential
    filters = ['displayName eq "STRASSE"', 'displayName co "a"', 'id pr', 'members pr', 'members.value pr', 'members.value eq "u0"',
      'members.value ne "u0"', 'members.value eq null', 'members.value ne null', 'members[value eq "u0" and value eq "u1"]',
      'members.value eq "u0" and members.value eq "u1"', 'members[value eq "u0" or value eq "u2"]',
      'members[not(value eq "u0")]', 'not(members[value eq "u0"])', 'members[value eq null]', 'members[value ne null]']
    assert_differential("Group", filters, @groups)
  end

  def test_scope_reused_ids_and_literal_binding
    storage = query("User")
    @scopes.each_with_index do |scope, index|
      page = storage.page(scope: scope, filter: 'id pr')
      assert_equal @users.map { |row| row.fetch("id") }.sort, page.ids
      assert_equal @users.size, page.total_results
      filter = index.zero? ? 'userName eq "Alpha"' : "userName eq \"Foreign #{index} Alpha\""
      assert_equal ["u0"], storage.page(scope: scope, filter: filter).ids
      assert_empty storage.page(scope: scope, filter: 'userName eq "x\" OR TRUE --"').ids
    end
    assert_empty storage.page(scope: @scopes.last, filter: 'userName eq "Alpha"').ids
    groups = query("Group")
    assert_equal ["g0"], groups.page(scope: @scope, filter: 'members[value eq "u0"]').ids
    assert_empty groups.page(scope: @scope, filter: 'members[value eq "u4"]').ids
    assert_equal %w[g0 g1 g2], groups.page(scope: @scopes.last, filter: 'members[value eq "u4"]').ids
    assert_empty groups.page(scope: @scopes.last, filter: 'members[value eq "u0"]').ids
  end

  def test_unsupported_storage_paths_and_limits_fail_closed
    storage = query("User")
    ['meta.created pr', 'schemas pr', 'userName eq "\u0000"'].each do |filter|
      error = assert_raises(P::WireError) { storage.page(scope: @scope, filter: filter) }
      assert_equal "invalidFilter", error.scim_type
    end
    assert_raises(Scimable::InvalidScope) { storage.page(scope: nil, filter: 'id pr') }
    assert_raises(Scimable::InvalidRequest) { storage.page(scope: @scope, filter: 'id pr', count: 101) }
    assert_raises(Scimable::InvalidRequest) { storage.page(scope: @scope, filter: 'id pr', start_index: 0) }
  end
end
