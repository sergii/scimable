# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

# Independent synthetic host. No shared state with the Users HTTP experiment.
module GroupsHttpFixture
  SCOPES = {
    "fixture-a" => %w[a one], "fixture-b" => %w[b one],
    "fixture-a-two" => %w[a two], "fixture-read-only" => %w[a one]
  }.freeze
  USERS = { %w[a one] => %w[shared local], %w[b one] => %w[shared foreign],
    %w[a two] => %w[shared remote] }.freeze
  AUTHENTICATION = Scimable::Authentication.new(verify: ->(credential) {
    keys = SCOPES[credential]
    if keys
      Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: keys[0], directory_key: keys[1]),
        actor_ref: credential == "fixture-read-only" ? "readonly" : "writer")
    end
  })

  class << self
    attr_reader :store

    def reset!
      @store = GroupsFixture::Store.new(resolve_member: ->(scope:, member_id:) {
        USERS.fetch([scope.tenant_key, scope.directory_key], []).include?(member_id)
      })
    end
  end
end

require "scimable/protocol"
GroupsHttpWire = Scimable::Protocol::GroupWire

# Test-only Scimitar controller: explicit wire mapping, no production mount.
class ExperimentGroupsController < Scimitar::ResourcesController
  rescue_from Scimable::Protocol::WireError do |error|
    handle_scim_error(Scimitar::ErrorResponse.new(status: 400, detail: error.message, scimType: error.scim_type))
  end
  rescue_from GroupsFixture::NotFound do
    handle_scim_error(Scimitar::ErrorResponse.new(status: 404, detail: "Group not found"))
  end
  rescue_from Scimable::InvalidRequest do
    handle_scim_error(Scimitar::ErrorResponse.new(status: 400, detail: "Invalid group change", scimType: "invalidValue"))
  end
  rescue_from Scimable::Forbidden do
    handle_scim_error(Scimitar::ErrorResponse.new(status: 403, detail: "Provisioning operation denied"))
  end

  def index
    start, count, filter, exclude = GroupsHttpWire.list_query(request.query_parameters, external_ids: external_ids?)
    rows = dispatch_group(:list)
    # Filter only the authenticated adapter result; apply before pagination.
    if filter
      field, value = filter
      rows = rows.select { |row| field == "externalid" ? row[:external_id] == value : row.fetch(:display_name).casecmp?(value) }
    end
    page = rows.drop(start - 1).take(count)
    render json: { schemas: [GroupsHttpWire::LIST], totalResults: rows.size,
      startIndex: start, itemsPerPage: page.size, Resources: page.map { |row| GroupsHttpWire.resource(row, exclude_members: exclude) } }
  end

  def show
    exclude = GroupsHttpWire.show_projection(request.query_parameters)
    render json: GroupsHttpWire.resource(dispatch_group(:fetch, resource_id: route_id), exclude_members: exclude)
  end

  def create
    row = dispatch_group(:create, payload: GroupsHttpWire.replacement(GroupsHttpWire.decode(request.raw_post), external_ids: external_ids?))
    resource = GroupsHttpWire.resource(row)
    response.set_header("Location", resource.fetch(:meta).fetch(:location))
    render json: resource, status: :created
  end

  def replace
    render json: GroupsHttpWire.resource(dispatch_group(:replace, resource_id: route_id,
      payload: GroupsHttpWire.replacement(GroupsHttpWire.decode(request.raw_post), external_ids: external_ids?, expected_id: route_id)))
  end

  def update
    render json: GroupsHttpWire.resource(dispatch_group(:patch, resource_id: route_id,
      payload: GroupsHttpWire.patch(GroupsHttpWire.decode(request.raw_post), external_ids: external_ids?, expected_id: route_id)))
  end

  def destroy
    dispatch_group(:remove, resource_id: route_id)
    head :no_content
  end

  private

  def external_ids? = false

  def route_id
    request.path_parameters.fetch(:id)
  end

  def dispatch_group(operation, **arguments)
    principal = @principal
    gateway = Scimable::Provisioning.new(
      resolve_scope: ->(credential) { principal.scope if principal && credential.equal?(principal) },
      authorize: ->(scope:, operation:, **) { principal.actor_ref != "readonly" || %i[list fetch].include?(operation) },
      adapter: GroupsHttpFixture.store
    )
    gateway.call(credential: principal, operation: operation, **arguments)
  end

  # The parameter parser can fail before Scimitar adds its response headers.
  def handle_scim_error(error_response, _exception = error_response)
    render json: error_response, status: error_response.status, content_type: "application/scim+json"
  end

  # Avoid reflecting parser or storage exceptions back to callers.
  def handle_unexpected_error(_exception)
    handle_scim_error(Scimitar::ErrorResponse.new(status: 500, detail: "Internal provisioning error"))
  end

  def handle_bad_json_error(_exception)
    handle_scim_error(Scimitar::ErrorResponse.new(status: 400, detail: "Invalid JSON", scimType: "invalidSyntax"))
  end
end
