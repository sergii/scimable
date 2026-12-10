# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

require "monitor"
require_relative "users_http_fixture"
require_relative "groups_http_controller"
require_relative "user_profile_attributes"
require_relative "enterprise_user_attributes"

# Reference host only. The host owns the cross-resource transaction and deletion policy.
module UnifiedHttpFixture
  # Client-assigned, optional, case-exact identifier. No host-generated fallback.
  module ExternalIdentity
    def self.validate(value)
      return nil if value.nil?
      unless value.is_a?(String) && value.valid_encoding? && value.encoding.ascii_compatible? &&
          !value.strip.empty? && value.bytesize <= 1024 && !value.match?(/[[:cntrl:]]/)
        raise Scimitar::ErrorResponse.new(status: 400, detail: "Invalid externalId", scimType: "invalidValue")
      end
      value.dup.freeze
    end
  end

  class UsersStorage < UsersFixture::Store
    private

    def attributes(payload)
      super.merge("externalId" => ExternalIdentity.validate(payload["externalId"]))
        .merge(UserProfileAttributes::KEYS.to_h { |key| [key, nil] })
        .merge(UserProfileAttributes.extract(payload))
        .merge(EnterpriseUserAttributes::URN => EnterpriseUserAttributes.extract(payload))
    end

    def save(rows, id, row)
      (["externalId"] + UserProfileAttributes::KEYS).each { |key| row.delete(key) if row[key].nil? }
      extension = row[EnterpriseUserAttributes::URN]
      manager_id = extension&.dig("manager", "value")
      EnterpriseUserAttributes.invalid! if manager_id && (manager_id == id || !rows.key?(manager_id))
      EnterpriseUserAttributes.sync_schema(row)
      super
    end

    def list(rows, query)
      filter = query && query[:filter]
      if filter.is_a?(String) && filter.bytesize <= 2048
        match = /\AexternalId[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\z/i.match(filter)
        if match
          value = JSON.parse(match[1])
          return rows.values.select { |row| row["externalId"] == value }.map(&:deep_dup)
        end
      end
      super
    rescue JSON::ParserError
      error(400, "Invalid filter", "invalidFilter")
    end

    def apply_patch(row, payload)
      ops = payload["Operations"]
      return super unless payload["schemas"] == [UsersFixture::PATCH_SCHEMA] && ops.is_a?(Array) && ops.size.between?(1, 100)
      ops.each do |op|
        unless op.is_a?(Hash) && op["op"].is_a?(String)
          error(400, "Invalid patch operation", "invalidSyntax")
        end
        verb = op["op"].downcase
        path = op["path"]
        if path.is_a?(String) && (EnterpriseUserAttributes.apply(row, path, verb, op) || UserProfileAttributes.apply(row, path, verb, op))
          next
        elsif path.is_a?(String) && path.casecmp?("externalId")
          if verb == "remove" && !op.key?("value")
            row.delete("externalId")
          elsif %w[add replace].include?(verb) && op.key?("value")
            row["externalId"] = ExternalIdentity.validate(op["value"])
          else
            error(400, "Unsupported externalId patch", "invalidSyntax")
          end
        elsif path.nil? && %w[add replace].include?(verb) && op["value"].is_a?(Hash)
          changes = op["value"].dup
          enterprise = UserProfileAttributes.canonical(changes, [EnterpriseUserAttributes::URN], strict: false)
          enterprise.each { |key, value| EnterpriseUserAttributes.apply(row, key, verb, { "value" => value }) }
          changes.reject! { |key, _| key.casecmp?(EnterpriseUserAttributes::URN) }
          profile = UserProfileAttributes.canonical(changes, UserProfileAttributes::KEYS, strict: false)
          profile.each { |key, value| UserProfileAttributes.apply(row, key, verb, { "value" => value }) }
          changes.reject! { |key, _| UserProfileAttributes::KEYS.any? { |name| name.casecmp?(key) } }
          next if changes.empty? && (profile.any? || enterprise.any?)
          op = op.merge("value" => changes)
          external = changes.keys.select { |key| key.casecmp?("externalId") }
          if external.any?
            error(400, "Ambiguous externalId", "invalidValue") unless external.size == 1
            row["externalId"] = ExternalIdentity.validate(changes.fetch(external.first))
            remaining = changes.reject { |key, _| external.include?(key) }
            super(row, payload.merge("Operations" => [op.merge("value" => remaining)])) unless remaining.empty?
          else
            super(row, payload.merge("Operations" => [op]))
          end
        else
          super(row, payload.merge("Operations" => [op]))
        end
      end
    end

    public

    def member_exists?(scope:, member_id:)
      @rows.fetch([scope.tenant_key, scope.directory_key], {}).key?(member_id)
    end

    def clear_manager_references(scope, manager_id)
      @rows.fetch([scope.tenant_key, scope.directory_key], {}).each_value do |row|
        extension = row[EnterpriseUserAttributes::URN]
        next unless extension&.dig("manager", "value") == manager_id

        extension.delete("manager")
        EnterpriseUserAttributes.sync_schema(row)
      end
    end

    def snapshot
      [@rows.deep_dup, @retired.deep_dup]
    end

    def restore(snapshot)
      @rows, @retired = snapshot
    end
  end

  class GroupsStorage < GroupsFixture::MemoryStorage
    attr_accessor :after_replace

    def replace(scope, row, operation: :replace)
      result = super
      after_replace&.call
      result
    end

    def snapshot
      # Stored group rows are immutable; copy the mutable indexes only.
      @rows.transform_values(&:dup)
    end

    def restore(snapshot)
      @rows = snapshot
    end
  end

  class Host
    attr_reader :groups_storage

    def initialize
      @users = UsersStorage.new
      @groups_storage = GroupsStorage.new
      @group_external_ids = {}
      @groups = GroupsFixture::Store.new(resolve_member: @users.method(:member_exists?), storage: @groups_storage)
      @lock = Monitor.new
      @gateways = { user: @users, group: @groups }.to_h do |resource, adapter|
        gateway = Scimable::Provisioning.new(
          resolve_scope: ->(principal) { principal.scope if principal.instance_of?(Scimable::AuthenticatedPrincipal) },
          authorize: ->(scope:, operation:, **) { scope.tenant_key != "readonly" || %i[list fetch].include?(operation) },
          adapter: ->(**args) { transaction { dispatch(resource, adapter, **args) } }
        )
        [resource, gateway]
      end
    end

    def call(resource, principal, operation, **arguments)
      @gateways.fetch(resource).call(credential: principal, operation: operation, **arguments)
    end

    private

    def transaction
      @lock.synchronize do
        users_snapshot = @users.snapshot
        groups_snapshot = @groups_storage.snapshot
        external_snapshot = @group_external_ids.dup
        committed = false
        begin
          result = yield
          committed = true
          result
        ensure
          unless committed
            @users.restore(users_snapshot)
            @groups_storage.restore(groups_snapshot)
            @group_external_ids = external_snapshot
          end
        end
      end
    end

    def dispatch(resource, adapter, **args)
      return dispatch_group(adapter, **args) if resource == :group
      result = adapter.call(**args)
      if resource == :user && args.fetch(:operation) == :remove
        scope = args.fetch(:scope)
        user_id = args.fetch(:resource_id)
        @users.clear_manager_references(scope, user_id)
        @groups_storage.list(scope).each do |row|
          next unless row.fetch(:member_ids).include?(user_id)

          @groups.call(scope: scope, operation: :patch, resource_id: row.fetch(:id),
            payload: { remove: [user_id] }, query: nil)
        end
      end
      result
    end
    def dispatch_group(adapter, scope:, operation:, resource_id:, payload:, query:)
      key = ->(id) { [scope.tenant_key, scope.directory_key, id] }
      decorate = ->(row) {
        external = @group_external_ids[key.call(row.fetch(:id))]
        external ? row.merge(external_id: external).freeze : row
      }
      arguments = { scope: scope, operation: operation, resource_id: resource_id, payload: payload, query: query }
      case operation
      when :list
        adapter.call(**arguments).map(&decorate)
      when :fetch
        decorate.call(adapter.call(**arguments))
      when :create, :replace
        external = ExternalIdentity.validate(payload[:external_id])
        row = adapter.call(**arguments.merge(payload: payload.reject { |k, _| k == :external_id }))
        @group_external_ids[key.call(row.fetch(:id))] = external
        decorate.call(row)
      when :patch
        # Apply the entire batch within the host transaction, including metadata.
        current = adapter.call(**arguments.merge(operation: :fetch, payload: nil))
        external = @group_external_ids[key.call(resource_id)]
        changes = payload.fetch(:operations).filter_map do |change|
          external = ExternalIdentity.validate(change[:external_id]) if change.key?(:external_id)
          rest = change.reject { |k, _| k == :external_id }
          rest unless rest.empty?
        end
        row = changes.empty? ? current : adapter.call(**arguments.merge(payload: { operations: changes }))
        @group_external_ids[key.call(resource_id)] = external
        decorate.call(row)
      when :remove
        result = adapter.call(**arguments)
        @group_external_ids.delete(key.call(resource_id))
        result
      else
        adapter.call(**arguments)
      end
    end
  end

  AUTHENTICATION = Scimable::Authentication.new(verify: ->(credential) {
    scope = UsersFixture::CREDENTIALS[credential]
    Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: credential == "fixture-read-only" ? "readonly" : "writer") if scope
  })

  class << self
    attr_reader :host

    def reset!
      @host = Host.new
    end
  end
end

Scimitar.engine_configuration = Scimitar::EngineConfiguration.new(
  custom_authenticator: proc do
    response.set_header("WWW-Authenticate", "Bearer")
    match = /\ABearer ([^\s,]+)\z/i.match(request.authorization.to_s)
    if match
      begin
        @principal = UnifiedHttpFixture::AUTHENTICATION.call(match[1])
        true
      rescue Scimable::Unauthorized
        false
      end
    else
      false
    end
  end
)

class UnifiedUsersController < ExperimentUsersController
  rescue_from Scimable::Protocol::WireError do |error|
    handle_scim_error(Scimitar::ErrorResponse.new(status: 400, detail: error.message, scimType: error.scim_type))
  end

  def index
    query = request.query_parameters
    GroupsHttpWire.keys(query, %w[startIndex count filter])
    start = [GroupsHttpWire.integer(query.fetch("startIndex", "1")), 1].max
    count = [[GroupsHttpWire.integer(query.fetch("count", "100")), 0].max, 100].min
    rows = dispatch_provisioning(:list, query: { filter: query["filter"] })
    page = rows.drop(start - 1).take(count)
    render json: { schemas: [GroupsHttpWire::LIST], totalResults: rows.size,
      startIndex: start, itemsPerPage: page.size, Resources: page }
  end

  private

  # Validate raw profile values before Scimitar normalizes complex types.
  def with_scim_resource(&block)
    raw = GroupsHttpWire.decode(request.raw_post)
    if action_name == "replace" && raw.is_a?(Hash) && raw.key?("id")
      GroupsHttpWire.without_echoed_id(raw, request.path_parameters.fetch(:id))
    end
    @profile_attributes = UserProfileAttributes.extract(raw)
    @enterprise_attributes = EnterpriseUserAttributes.extract(raw, require_schema: true)
    super(&block)
  rescue JSON::ParserError
    raise Scimitar::ErrorResponse.new(status: 400, detail: "Invalid JSON")
  end

  def dispatch_provisioning(operation, **arguments)
    if %i[create replace].include?(operation)
      arguments[:payload] = arguments.fetch(:payload).except(*UserProfileAttributes::KEYS, EnterpriseUserAttributes::URN).merge(@profile_attributes)
        .merge(EnterpriseUserAttributes::URN => @enterprise_attributes)
    end
    UnifiedHttpFixture.host.call(:user, @principal, operation, **arguments)
  end

  def handle_unexpected_error(_exception)
    handle_scim_error(Scimitar::ErrorResponse.new(status: 500, detail: "Internal provisioning error"))
  end
end

class UnifiedGroupsController < ExperimentGroupsController
  private

  def external_ids? = true

  def dispatch_group(operation, **arguments)
    UnifiedHttpFixture.host.call(:group, @principal, operation, **arguments)
  end
end
