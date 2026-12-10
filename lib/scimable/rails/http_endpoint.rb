# frozen_string_literal: true

require "uri"

module Scimable
  module Rails
    # Shared internal Rack transport helpers.
    class HttpEndpoint
      ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
      MAX_QUERY = 8192
      MAX_CREDENTIAL = 8192

      private

      def authenticate(header)
        match = header.is_a?(String) && header.bytesize <= MAX_CREDENTIAL && /\ABearer ([^\s,]+)\z/i.match(header)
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
        type = env.fetch("CONTENT_TYPE", "").split(";", 2).first.to_s.strip.downcase
        Protocol::GroupWire.fail_wire("Unsupported content type", "invalidSyntax") unless %w[application/scim+json application/json].include?(type)
        input = env["rack.input"]
        Protocol::GroupWire.decode(input&.read(Protocol::GroupWire::MAX_BODY + 1))
      end

      def search_query(env)
        Protocol::GroupWire.keys(parse_query(env.fetch("QUERY_STRING", "")), [])
        Protocol::SearchRequest.normalize(read_body(env))
      end

      def list_response(rows, start, count)
        page = rows.drop(start - 1).take(count)
        page = page.map { |row| yield(row) } if block_given?
        json(200, { schemas: [Protocol::GroupWire::LIST], totalResults: rows.size,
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
