# frozen_string_literal: true

# Explicit synthetic fixture, not part of the packaged gem. The app-owned URN
# deliberately differs from upstream's reserved IETF test/extension schema.
class CaseExactFixture
  URN = "urn:example:scim:schemas:core:2.0:CaseExactFixture"

  def initialize
    @lock = Monitor.new
    @state = {}
  end

  def transaction(scope:, **)
    @lock.synchronize do
      before = @state.deep_dup
      begin
        yield
      rescue Exception
        @state = before
        raise
      end
    end
  end

  def call(scope:, operation:, resource_id:, payload:, query:)
    @lock.synchronize do
      rows = (@state[[scope.tenant_key, scope.directory_key]] ||= {})
      case operation
      when :create
        id = SecureRandom.uuid
        rows[id] = payload.merge("id" => id, "schemas" => [URN])
        rows[id].deep_dup
      when :fetch
        rows.fetch(resource_id) { raise Scimable::NotFound }.deep_dup
      when :list
        matched = rows.values
        if query.instance_of?(Scimable::FilterListQuery)
          raise Scimable::InvalidRequest unless query.resource_type == "TestResource"
          matched = matched.select { |row| query.plan.match?(row) }
        elsif !query.instance_of?(Scimable::ListQuery)
          raise Scimable::InvalidRequest
        end
        matched = matched.sort_by { |row| row.fetch("id") }
        Scimable::ListResult.new(rows: (matched.slice(query.start_index - 1, query.count) || []).deep_dup,
          total_results: matched.size)
      when :remove
        raise Scimable::NotFound unless rows.delete(resource_id)
        true
      else
        raise Scimable::InvalidRequest
      end
    end
  end

  def endpoint(authentication:, authorize:)
    p = Scimable::Protocol
    schema = p::SchemaDefinition.define(id: URN, name: "TestResource") do |s|
      s.attribute("identifier", required: true)
      s.attribute("caseExactString", case_exact: true)
    end
    contract = p::CustomResource.new(name: "TestResource", endpoint: "/TestResources", schema: schema)
    Scimable::Rack::CustomResourceEndpoint.new(contract: contract, authentication: authentication,
      authorize: authorize, adapter: method(:call), unit_of_work: method(:transaction))
  end
end
