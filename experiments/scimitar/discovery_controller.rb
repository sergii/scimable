# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

# Explicit discovery for the limited fixture, not a production controller.
# Do not mount the entire Scimitar engine: its default metadata may describe
# resources and capabilities that this experiment does not expose.
class ExperimentDiscoveryController < ActionController::Base
  before_action :authenticate_fixture
  before_action :reject_filter

  CORE = "urn:ietf:params:scim:schemas:core:2.0"
  MESSAGE = "urn:ietf:params:scim:api:messages:2.0"

  def configuration
    render_scim(
      schemas: ["#{CORE}:ServiceProviderConfig"],
      patch: { supported: false },
      bulk: { supported: false, maxOperations: 0, maxPayloadSize: 0 },
      filter: { supported: false, maxResults: 0 },
      changePassword: { supported: false },
      sort: { supported: false },
      etag: { supported: false },
      authenticationSchemes: [{
        type: "oauthbearertoken",
        name: "Bearer token",
        description: "Test-only bearer credential",
        specUri: "https://www.rfc-editor.org/rfc/rfc6750",
        primary: true
      }],
      meta: metadata("ServiceProviderConfig", "ServiceProviderConfig")
    )
  end

  def resource_types
    render_list([user_resource_type])
  end

  def resource_type
    return render_error(404, "Resource type not found") unless params[:id] == "User"

    render_scim(user_resource_type)
  end

  def schemas
    render_list([user_schema])
  end

  def schema
    return render_error(404, "Schema not found") unless params[:id] == UsersFixture::USER_SCHEMA

    render_scim(user_schema)
  end

  private

  def authenticate_fixture
    match = /\ABearer ([^\s,]+)\z/i.match(request.authorization.to_s)
    return if match && UsersFixture::CREDENTIALS.key?(match[1])

    response.set_header("WWW-Authenticate", 'Bearer realm="scim"')
    render_error(401, "Provisioning authentication required")
  end

  def reject_filter
    return unless request.query_parameters.key?("filter")

    render_error(403, "Discovery does not support filters")
  end

  def metadata(type, path)
    { resourceType: type, location: "#{request.base_url}/scim/v2/#{path}" }
  end

  def user_resource_type
    {
      schemas: ["#{CORE}:ResourceType"],
      id: "User",
      name: "User",
      endpoint: "/Users",
      description: "Limited test user resource",
      schema: UsersFixture::USER_SCHEMA,
      schemaExtensions: [],
      meta: metadata("ResourceType", "ResourceTypes/User")
    }
  end

  def user_schema
    {
      schemas: ["#{CORE}:Schema"],
      id: UsersFixture::USER_SCHEMA,
      name: "User",
      description: "Writable attributes implemented by the synthetic experiment",
      attributes: [
        {
          name: "userName", type: "string", multiValued: false,
          description: "User identifier within the authenticated fixture scope",
          required: true, caseExact: false, mutability: "readWrite",
          returned: "default", uniqueness: "server"
        },
        {
          name: "active", type: "boolean", multiValued: false,
          description: "Administrative status",
          required: false, mutability: "readWrite",
          returned: "default", uniqueness: "none"
        }
      ],
      meta: metadata("Schema", "Schemas/#{UsersFixture::USER_SCHEMA}")
    }
  end

  def render_list(resources)
    render_scim(
      schemas: ["#{MESSAGE}:ListResponse"],
      totalResults: resources.size,
      startIndex: 1,
      itemsPerPage: resources.size,
      Resources: resources
    )
  end

  def render_error(status, detail)
    render_scim({ schemas: ["#{MESSAGE}:Error"], status: status.to_s, detail: detail }, status: status)
  end

  def render_scim(document = nil, status: 200, **attributes)
    render json: document || attributes, status: status, content_type: "application/scim+json"
  end
end
