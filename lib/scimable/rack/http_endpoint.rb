# frozen_string_literal: true

require "uri"
require "securerandom"

module Scimable
  module Rack
    # Shared internal Rack transport helpers.
    class HttpEndpoint
      ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
      MAX_QUERY = 8192
      MAX_CREDENTIAL = 8192

      private

      def configure_error_reporter(on_error)
        unless on_error.nil? || on_error.respond_to?(:call)
          raise ArgumentError, "Invalid error reporter"
        end
        @on_error = on_error
      end

      # Never forward the Rack environment, principal, credentials or request data.
      # The trusted callback receives the original exception, which may itself
      # contain sensitive host data and must be sanitized before external export.
      def report_error(exception, resource_type:, operation:, stage:)
        return unless @on_error
        context = { correlation_id: SecureRandom.uuid.freeze, resource_type: resource_type,
          operation: operation, stage: stage }.freeze
        @on_error.call(exception, context)
      rescue StandardError
        # Reporting failures must not change the sanitized SCIM response.
        nil
      end

      def authenticate(header)
        match = header.is_a?(String) && header.bytesize <= MAX_CREDENTIAL && header.ascii_only? && /\ABearer ([^\s,]+)\z/i.match(header)
        raise Unauthorized unless match
        @authentication.call(match[1])
      end

      def parse_query(raw)
        Protocol::GroupWire.fail_wire("Invalid query", "invalidValue") unless raw.is_a?(String) && raw.bytesize <= MAX_QUERY
        Protocol::GroupWire.fail_wire("Invalid query", "invalidValue") if raw.match?(/%(?![0-9a-fA-F]{2})/)
        Protocol::GroupWire.fail_wire("Invalid query", "invalidValue") unless URI.decode_www_form_component(raw, Encoding::UTF_8).valid_encoding?
        pairs = URI.decode_www_form(raw, Encoding::UTF_8)
        Protocol::GroupWire.fail_wire("Invalid query", "invalidValue") if pairs.map(&:first).uniq.size != pairs.size
        pairs.to_h
      rescue ArgumentError
        Protocol::GroupWire.fail_wire("Invalid query", "invalidValue")
      end

      def read_body(env)
        Protocol::GroupWire.decode(read_raw_body(env))
      end

      def read_raw_body(env)
        type = env.fetch("CONTENT_TYPE", "").split(";", 2).first.to_s.strip.downcase
        Protocol::GroupWire.fail_wire("Unsupported content type", "invalidSyntax") unless %w[application/scim+json application/json].include?(type)
        input = env["rack.input"]
        input&.read(Protocol::GroupWire::MAX_BODY + 1)
      end

      def search_query(env, sort: false, cursor: false)
        Protocol::GroupWire.keys(parse_query(env.fetch("QUERY_STRING", "")), [])
        Protocol::SearchRequest.normalize(read_body(env), sort, cursor)
      end

      def list_response(rows, start, total)
        page = block_given? ? rows.map { |row| yield(row) } : rows
        json(200, { schemas: [Protocol::GroupWire::LIST], totalResults: total,
          startIndex: start, itemsPerPage: page.size, Resources: page })
      end

      def json(status, document, headers = {})
        [status, { "content-type" => "application/scim+json", "cache-control" => "no-store" }.merge(headers), [JSON.generate(document)]]
      end

      def error(status, detail, type: nil, headers: {})
        document = { schemas: [ERROR_SCHEMA], status: status.to_s, detail: detail }
        document[:scimType] = type if type
        json(status, document, headers)
      end
    end
  end
end
