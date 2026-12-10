# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

# No persistent database, real users, credentials or production configuration.
module UsersFixture
  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  PATCH_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
  CREDENTIALS = {
    "fixture-a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
    "fixture-b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one"),
    "fixture-a-two" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
    "fixture-read-only" => Scimable::Scope.new(tenant_key: "readonly", directory_key: "one")
  }.freeze

  class Resource
    def self.scim_resource_type
      Scimitar::Resources::User
    end
  end

  # Deliberately limited fixture, not a general SCIM persistence implementation.
  class Store
    def initialize
      @rows = {}
      @retired = {}
    end

    def call(scope:, operation:, resource_id:, payload:, query:)
      key = [scope.tenant_key, scope.directory_key]
      rows = (@rows[key] ||= {})
      case operation
      when :list
        list(rows, query)
      when :fetch
        fetch(rows, resource_id).deep_dup
      when :create
        id = SecureRandom.uuid
        row = {
          "schemas" => [USER_SCHEMA],
          "id" => id,
          "meta" => { "resourceType" => "User", "location" => "/scim/v2/Users/#{id}" }
        }.merge(attributes(payload))
        save(rows, id, row)
      when :replace
        row = fetch(rows, resource_id).merge(attributes(payload))
        save(rows, resource_id, row)
      when :patch
        row = fetch(rows, resource_id).deep_dup
        apply_patch(row, payload)
        save(rows, resource_id, row)
      when :remove
        row = fetch(rows, resource_id)
        (@retired[key] ||= {})[resource_id] = row.merge("active" => false)
        rows.delete(resource_id)
        true
      else
        raise Scimable::InvalidRequest, "Operation not implemented in this experiment"
      end
    end

    private

    def fetch(rows, id)
      rows.fetch(id) { error(404, "Resource not found") }
    end

    def list(rows, query)
      filter = query && query[:filter]
      return rows.values.map(&:deep_dup) if filter.nil?

      # Only a narrowly bounded equality expression is supported by this fixture.
      match = filter.is_a?(String) && filter.bytesize <= 2048 &&
        /\AuserName[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\z/i.match(filter)
      error(400, "Unsupported filter", "invalidFilter") unless match
      value = JSON.parse(match[1])
      rows.values.select { |row| row.fetch("userName").casecmp?(value) }.map(&:deep_dup)
    rescue JSON::ParserError
      error(400, "Invalid filter", "invalidFilter")
    end

    def attributes(payload)
      name = payload["userName"]
      active = payload["active"]
      active = true if active.nil?
      unless name.is_a?(String) && !name.strip.empty?
        error(400, "userName required", "invalidValue")
      end
      unless active.equal?(true) || active.equal?(false)
        error(400, "active must be boolean", "invalidValue")
      end

      { "userName" => name, "active" => active }
    end

    def save(rows, id, row)
      attributes(row)
      if rows.any? { |other_id, other| other_id != id && other.fetch("userName").casecmp?(row.fetch("userName")) }
        error(409, "Duplicate userName", "uniqueness")
      end

      rows[id] = row.deep_dup
      row.deep_dup
    end

    def apply_patch(row, payload)
      unless payload["schemas"] == [PATCH_SCHEMA] && payload["Operations"].is_a?(Array) &&
          payload["Operations"].size.between?(1, 100)
        error(400, "Invalid patch document", "invalidSyntax")
      end

      payload["Operations"].each do |operation|
        unless operation.is_a?(Hash) && %w[add replace].include?(operation["op"].to_s.downcase)
          error(400, "Unsupported patch operation", "invalidSyntax")
        end

        value = operation["value"]
        path = operation["path"]
        changes = path.nil? ? value : { path => value }
        unless changes.is_a?(Hash) && !changes.empty?
          error(400, "Invalid patch value", "invalidValue")
        end

        changes.each do |attribute, new_value|
          case attribute.to_s.downcase
          when "username"
            unless new_value.is_a?(String) && !new_value.strip.empty?
              error(400, "userName required", "invalidValue")
            end
            row["userName"] = new_value
          when "active"
            unless new_value.equal?(true) || new_value.equal?(false)
              error(400, "active must be boolean", "invalidValue")
            end
            row["active"] = new_value
          else
            error(400, "Unsupported patch path", "invalidPath")
          end
        end
      end
    end

    def error(status, detail, type = nil)
      options = { status: status, detail: detail }
      options[:scimType] = type if type
      raise Scimitar::ErrorResponse.new(**options)
    end
  end

  class << self
    attr_accessor :gateway

    def reset!
      self.gateway = Scimable::Provisioning.new(
        resolve_scope: ->(credential) { CREDENTIALS[credential] },
        authorize: ->(scope:, operation:, **) { scope.tenant_key != "readonly" || %i[list fetch].include?(operation) },
        adapter: Store.new
      )
    end
  end
end

class ExperimentUsersController < Scimitar::ResourcesController
  rescue_from Scimable::Forbidden do
    render json: {
      schemas: ["urn:ietf:params:scim:api:messages:2.0:Error"],
      status: "403", detail: "Provisioning operation denied"
    }, status: :forbidden, content_type: "application/scim+json"
  end

  def index
    rows = dispatch_provisioning(:list, query: { filter: params[:filter] })
    page = scim_pagination_info(rows.length)
    super(page, rows.drop(page.offset).take(page.limit)) { |row| row }
  end

  def show
    super { |id| dispatch_provisioning(:fetch, resource_id: id) }
  end

  def create
    super do |resource|
      row = dispatch_provisioning(:create, payload: resource.as_json.stringify_keys)
      response.set_header("Location", row.fetch("meta").fetch("location"))
      row
    end
  end

  def replace
    super do |id, resource|
      dispatch_provisioning(:replace, resource_id: id, payload: resource.as_json.stringify_keys)
    end
  end

  def update
    super do |id, patch|
      dispatch_provisioning(:patch, resource_id: id, payload: patch.stringify_keys)
    end
  end

  def destroy
    super { |id| dispatch_provisioning(:remove, resource_id: id) }
  end

  protected

  def storage_class
    UsersFixture::Resource
  end

  private

  def dispatch_provisioning(operation, **arguments)
    UsersFixture.gateway.call(credential: @fixture_credential, operation: operation, **arguments)
  end
end
