# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "rack/mock"
require "json"
require "securerandom"
require "monitor"
require "scimable/rails"
require "scimable/testing/list_page"
require "scimable/testing/wire_user_adapter"
require_relative "generic_probe_host"
require_relative "case_exact_fixture"

# Synthetic host, not a production persistence adapter. Every mutation stages a
# scoped snapshot and publishes it only after all resource changes succeed.
class UnifiedMountHost
  include GenericProbeHost
  UserWire = Scimable::Protocol::UserWire
  ENTERPRISE = Scimable::Protocol::EnterpriseUserAttributes::URN
  attr_accessor :fail_cleanup

  def reset!
    @lock = Monitor.new
    @state = {}
    @revoked = []
    @fail_cleanup = false
  end

  def verify(token)
    @lock.synchronize do
      return unless %w[a b a-two readonly].include?(token) && !@revoked.include?(token)
      scope = Scimable::Scope.new(tenant_key: token == "b" ? "b" : "a", directory_key: token == "a-two" ? "two" : "one")
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token)
    end
  end

  def revoke(token)
    @lock.synchronize { @revoked << token }
  end

  def authorize(principal:, scope:, operation:, **)
    principal.scope.equal?(scope) && (principal.actor_ref != "readonly" || %i[list fetch].include?(operation))
  end

  def discovery(principal:)
    principal.actor_ref != "readonly"
  end

  def users(**args)
    dispatch(:users, **args)
  end

  def groups(**args)
    dispatch(:groups, **args)
  end

  private

  def dispatch(kind, scope:, operation:, resource_id:, payload:, query:)
    raise Scimable::InvalidRequest unless query.nil? || query.instance_of?(Scimable::ListQuery)
    @lock.synchronize do
      key = [scope.tenant_key, scope.directory_key]
      staged = (@state[key] || { users: {}, groups: {} }).deep_dup
      rows = staged.fetch(kind)
      if operation == :list
        page = Scimable::Testing::ListPage.public_send(kind, query, rows.values)
        return Scimable::ListResult.new(rows: page.rows.map { |row| snapshot(kind, row, staged) }, total_results: page.total_results)
      end
      return snapshot(kind, rows.fetch(resource_id) { raise Scimable::NotFound }, staged) if operation == :fetch
      id = operation == :create ? SecureRandom.uuid : resource_id
      old = rows.fetch(id) { raise Scimable::NotFound } unless operation == :create
      if operation == :remove
        rows.delete(id)
        if kind == :users
          rows.each_value do |row|
            extension = row[ENTERPRISE]
            next unless extension&.dig("manager", "value") == id
            extension.delete("manager")
            row.delete(ENTERPRISE) if extension.empty?
          end
          staged.fetch(:groups).each_value.with_index do |group, index|
            group[:member_ids] = group.fetch(:member_ids) - [id]
            raise IOError, "private cleanup failure" if @fail_cleanup && index == 1
          end
        end
        result = true
      elsif kind == :users
        result = case operation
        when :patch then UserWire.apply_patch(old, payload, allow_unassigned_active: ENV["SCIMABLE_TEST_OPTIONAL_ACTIVE"] == "1")
        when :replace then UserWire.apply_replacement(old, payload, allow_unassigned_active: ENV["SCIMABLE_TEST_OPTIONAL_ACTIVE"] == "1")
        else payload.merge("id" => id)
        end
        raise Scimable::Conflict if rows.any? { |other, row| other != id && row.fetch("userName").casecmp?(result.fetch("userName")) }
        manager_id = result.dig(ENTERPRISE, "manager", "value")
        raise Scimable::InvalidRequest if manager_id && (manager_id == id || !rows.key?(manager_id))
        rows[id] = result
      else
        expected_scope = scope
        changes = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) { scope.equal?(expected_scope) && staged.fetch(:users).key?(member_id) })
        if operation == :patch
          result = old.except(:external_id)
          external_id = old[:external_id]
          payload.fetch(:operations).each do |change|
            external_id = validate_external_id(change[:external_id]) if change.key?(:external_id)
            attributes = change.except(:external_id)
            result = changes.patch(scope: scope, original: result, payload: attributes) unless attributes.empty?
          end
        else
          result = changes.replacement(scope: scope, id: id, payload: payload.except(:external_id), current: old ? old.fetch(:member_ids) : [])
          external_id = validate_external_id(payload[:external_id])
        end
        result = result.merge(external_id: external_id)
        rows[id] = result
      end
      @state[key] = staged.deep_dup
      operation == :remove ? result : snapshot(kind, result, staged)
    end
  end

  def snapshot(kind, row, staged)
    result = row.deep_dup
    return result unless kind == :users
    result["group_ids"] = staged.fetch(:groups).values.select { |group| group.fetch(:member_ids).include?(row.fetch("id")) }.map { |group| group.fetch(:id) }
    result
  end

  def validate_external_id(value)
    return nil if value.nil?
    raise Scimable::InvalidRequest unless value.is_a?(String) && value.valid_encoding? && !value.strip.empty? && value.bytesize <= 1024
    value
  end
end

class UnifiedMountApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-unified-mount-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
end
UnifiedMountApplication.initialize!
HOST = UnifiedMountHost.new
AUTH = Scimable::Authentication.new(verify: HOST.method(:verify))
GENERIC_PROBE = ENV["SCIMABLE_TEST_GENERIC"] == "1"
user_options = GENERIC_PROBE ? { filter_adapter: HOST.method(:generic_users), patch_adapter: HOST.method(:generic_users), unit_of_work: HOST.method(:generic_transaction) } : {}
group_options = GENERIC_PROBE ? { filter_adapter: HOST.method(:generic_groups), patch_adapter: HOST.method(:generic_groups), unit_of_work: HOST.method(:generic_transaction) } : {}
USERS = Scimable::Rails::UsersEndpoint.new(authentication: AUTH, authorize: HOST.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(HOST.method(:users)), external_ids: true, profile_attributes: true, enterprise_attributes: true, groups_path: "/identity/scim/Groups", allow_unassigned_active: ENV["SCIMABLE_TEST_OPTIONAL_ACTIVE"] == "1", **user_options)
GROUPS = Scimable::Rails::GroupsEndpoint.new(authentication: AUTH, authorize: HOST.method(:authorize), adapter: HOST.method(:groups), external_ids: true, **group_options)
# Diagnostic only: exercise upstream checkers without changing published discovery.
class PatchProbeDiscovery < Scimable::Rails::DiscoveryEndpoint
  private

  def configuration(root)
    document = super.merge(patch: { supported: true })
    GENERIC_PROBE ? document.merge(filter: { supported: true, maxResults: 100 }) : document
  end
end
# The class above is deliberately not packaged with the gem.
discovery_class = ENV["SCIMABLE_TEST_PROBE_PATCH"] == "1" ? PatchProbeDiscovery : Scimable::Rails::DiscoveryEndpoint
CASE_EXACT = ENV["SCIMABLE_TEST_CASE_EXACT"] == "1" ? CaseExactFixture.new.endpoint(authentication: AUTH, authorize: HOST.method(:authorize)) : nil
DISCOVERY = discovery_class.new(authentication: AUTH, authorize: HOST.method(:discovery), users: USERS, groups: GROUPS,
  custom_resources: [CASE_EXACT].compact)
UnifiedMountApplication.routes.draw do
  mount USERS, at: "/identity/scim/Users"
  mount GROUPS, at: "/identity/scim/Groups"
  mount CASE_EXACT, at: "/identity/scim/TestResources" if CASE_EXACT
  mount DISCOVERY, at: "/identity/scim"
  get "/health", to: ->(_) { [200, { "content-type" => "text/plain" }, ["ok"]] }
end


HOST.reset!
STDOUT.sync = true
installed = File.realpath(Gem.loaded_specs.fetch("scimable").full_gem_path)
abort "Expected isolated installed gem" unless installed.start_with?(File.realpath(ENV.fetch("GEM_HOME")) + "/gems/")
warn "Installed Scimable: #{installed}"
STDIN.each_line do |line|
  begin
    req = JSON.parse(line)
    env = Rack::MockRequest.env_for(req.fetch("url"), method: req.fetch("method"), input: req.fetch("body"))
    req.fetch("headers").each do |key, value|
      normalized = key.upcase.tr("-", "_")
      normalized = "HTTP_#{normalized}" unless %w[CONTENT_TYPE CONTENT_LENGTH].include?(normalized)
      env[normalized] = value
    end
    status, headers, body = UnifiedMountApplication.call(env)
    response = +""
    begin
      body.each { |part| response << part }
    ensure
      body.close if body.respond_to?(:close)
    end
    puts JSON.generate(status: status, headers: headers, body: response)
  rescue StandardError => e
    warn "Bridge error: #{e.class}: #{e.message}"
    puts JSON.generate(status: 500, headers: {}, body: "Bridge failure")
  end
end
