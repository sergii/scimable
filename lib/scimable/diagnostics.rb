# frozen_string_literal: true

require 'json'
require 'scimable'
require 'scimable/protocol'
require 'stringio'

module Scimable
  # Offline inspection of an explicitly supplied envelope; not production logging.
  module Diagnostics
    METHODS = %w[GET POST PUT PATCH DELETE].freeze
    TYPES = %w[invalidFilter invalidSyntax invalidPath noTarget invalidValue mutability uniqueness invalidCursor expiredCursor invalidCount].freeze
    ROUTES = %w[Users Groups Bulk Schemas ResourceTypes ServiceProviderConfig].freeze
    module_function

    def inspect_envelope(raw)
      document = Protocol::GroupWire.decode(raw)
      raise InvalidRequest unless document.is_a?(Hash)
      method = document['method']
      path = document['path']
      route = path.is_a?(String) && path.match(%r{\A/(Users|Groups|Bulk|Schemas|ResourceTypes|ServiceProviderConfig)(?:/[^/?#]+)?\z})
      status = document['status']
      type = document['scimType']
      # All strings in the output come from fixed allowlists, never raw values.
      { version: 1, method: METHODS.include?(method) ? method : 'unknown',
        resource: route ? route[1] : 'unknown', status: status.instance_of?(Integer) && status.between?(100, 599) ? status : nil,
        scimType: TYPES.include?(type) ? type : nil }
    rescue Protocol::WireError
      raise InvalidRequest, 'Invalid diagnostic envelope'
    end

    # Deliberately only canned synthetic inputs. No recorded payload or credentials,
    # URLs, sockets, or user-supplied paths. The host supplies a disposable Rack app.
    class Replay
      FIXTURES = {
        'discovery' => ['GET', '/ServiceProviderConfig', nil].freeze,
        'invalid-user' => ['POST', '/Users', { 'schemas' => [Protocol::UserWire::USER].freeze, 'userName' => false }.freeze].freeze,
        'invalid-filter' => ['GET', '/Users', nil].freeze
      }.freeze

      def self.call(name, app: nil, execute: false)
        method, path, data = FIXTURES.fetch(name) { raise InvalidRequest, 'Unknown synthetic fixture' }
        return { fixture: name, method: method, path: path, executed: false } unless execute
        raise ArgumentError, 'Disposable local Rack app required' unless app.respond_to?(:call)
        query = name == 'invalid-filter' ? 'filter=invalid' : ''
        env = { 'REQUEST_METHOD' => method, 'PATH_INFO' => path, 'QUERY_STRING' => query,
          'CONTENT_TYPE' => 'application/scim+json', 'rack.input' => StringIO.new(data ? JSON.generate(data) : '') }
        status, _, body = app.call(env)
        begin
          # Only report status; never export response data.
          raise TypeError, 'Invalid Rack status' unless status.instance_of?(Integer) && status.between?(100, 599)
          { fixture: name, method: method, path: path, executed: true, status: status }
        ensure
          body.close if body.respond_to?(:close)
        end
      end
    end
  end
end
