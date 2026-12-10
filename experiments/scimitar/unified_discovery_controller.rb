# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

require_relative "discovery_controller"

# The unified reference host exposes only its exercised resource surface.
# General PATCH and filtering remain unadvertised until conformance is established.
class UnifiedDiscoveryController < ExperimentDiscoveryController
  before_action :reject_unknown_query

  def resource_types
    render_list(resource_catalog.values)
  end

  def resource_type
    resource = resource_catalog[request.path_parameters.fetch(:id)]
    return render_error(404, "Resource type not found") unless resource

    render_scim(resource)
  end

  def schemas
    render_list(schema_catalog.values)
  end

  def schema
    resource = schema_catalog[request.path_parameters.fetch(:id)]
    return render_error(404, "Schema not found") unless resource

    render_scim(resource)
  end

  private

  def authenticate_fixture
    match = /\ABearer ([^\s,]+)\z/i.match(request.authorization.to_s)
    if match
      begin
        UnifiedHttpFixture::AUTHENTICATION.call(match[1])
        return
      rescue Scimable::Unauthorized
        # Unknown credentials are not associated with any directory.
      end
    end
    response.set_header("WWW-Authenticate", 'Bearer realm="scim"')
    render_error(401, "Provisioning authentication required")
  end

  def reject_unknown_query
    return if request.query_parameters.empty?

    render_error(400, "Unsupported discovery query")
  end

  def resource_catalog
    { "User" => user_resource_type, "Group" => group_resource_type }
  end

  def schema_catalog
    { UsersFixture::USER_SCHEMA => user_schema, GroupsHttpWire::GROUP => group_schema,
      EnterpriseUserAttributes::URN => enterprise_schema }
  end

  def user_resource_type
    super.merge(schemaExtensions: [{ schema: EnterpriseUserAttributes::URN, required: false }])
  end

  def enterprise_schema
    attribute = ->(name, type = "string") {
      { name: name, type: type, multiValued: false, required: false,
        mutability: "readWrite", returned: "default", uniqueness: "none" }
    }
    attributes = EnterpriseUserAttributes::STRINGS.map { |key| attribute.call(key) }
    attributes << attribute.call("manager", "complex").merge(subAttributes: [
      attribute.call("value").merge(caseExact: true),
      attribute.call("$ref", "reference").merge(referenceTypes: ["User"]) ])
    { schemas: ["#{CORE}:Schema"], id: EnterpriseUserAttributes::URN, name: "EnterpriseUser",
      description: "Bounded enterprise extension", attributes: attributes,
      meta: metadata("Schema", "Schemas/#{EnterpriseUserAttributes::URN}") }
  end

  def user_schema
    schema = super
    attribute = ->(name, type = "string", multi = false) {
      { name: name, type: type, multiValued: multi, required: false,
        mutability: "readWrite", returned: "default", uniqueness: "none" }
    }
    schema[:attributes] += UserProfileAttributes::STRINGS.map { |key| attribute.call(key) }
    schema[:attributes] << attribute.call("name", "complex").merge(
      subAttributes: UserProfileAttributes::NAME_FIELDS.map { |key| attribute.call(key) })
    UserProfileAttributes::COLLECTIONS.each do |key|
      schema[:attributes] << attribute.call(key, "complex", true).merge(subAttributes: [
        attribute.call("value", "string").merge(required: true), attribute.call("type"),
        attribute.call("primary", "boolean") ])
    end
    schema
  end

  def group_resource_type
    {
      schemas: ["#{CORE}:ResourceType"], id: "Group", name: "Group", endpoint: "/Groups",
      description: "Limited direct-user group resource",
      schema: GroupsHttpWire::GROUP, schemaExtensions: [],
      meta: metadata("ResourceType", "ResourceTypes/Group")
    }
  end

  def group_schema
    {
      schemas: ["#{CORE}:Schema"], id: GroupsHttpWire::GROUP, name: "Group",
      description: "Attributes implemented by the synthetic direct-user group experiment",
      attributes: [
        { name: "displayName", type: "string", multiValued: false, required: true,
          description: "Group display name", caseExact: false, mutability: "readWrite", returned: "default", uniqueness: "none" },
        { name: "members", type: "complex", multiValued: true, required: false,
          description: "Direct user references only", mutability: "readWrite", returned: "default", uniqueness: "none",
          subAttributes: [
            { name: "value", type: "string", multiValued: false, required: true,
              description: "User identifier in the authenticated directory", caseExact: true,
              mutability: "immutable", returned: "default", uniqueness: "none" },
            { name: "type", type: "string", multiValued: false, required: false,
              description: "Optional input discriminator; only User is accepted", canonicalValues: ["User"], caseExact: true,
              mutability: "immutable", returned: "never", uniqueness: "none" }
          ] }
      ],
      meta: metadata("Schema", "Schemas/#{GroupsHttpWire::GROUP}")
    }
  end
end
