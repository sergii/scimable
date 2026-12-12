# frozen_string_literal: true

require 'digest'
require 'json'

module Scimable
  module Protocol
    # Representation validator, not a monotonic revision or an authorization token.
    module Version
      module_function

      def document(value)
        body = canonical(value)
        meta = body.fetch('meta')
        meta.delete('version')
        tag = %Q{"#{Digest::SHA256.hexdigest(JSON.generate(body))}"}
        meta['version'] = tag
        [body, tag]
      end

      def canonical(value)
        case value
        when Hash then value.map { |k, v| [k.to_s, canonical(v)] }.sort_by(&:first).to_h
        when Array then value.map { |v| canonical(v) }
        else value
        end
      end

      def matches?(header, tag, weak: false)
        unless header.is_a?(String) && header.ascii_only? && header.bytesize.between?(1, 4096)
          raise InvalidRequest, 'Invalid conditional header'
        end
        return true if header.strip == '*'
        # The bounded grammar accepts only server-generated hexadecimal tags.
        tags = header.split(',', -1).map(&:strip)
        unless tags.size.between?(1, 32) && tags.all? { |v| /\A(?:W\/)?"[a-f0-9]{64}"\z/.match?(v) }
          raise InvalidRequest, 'Invalid conditional header'
        end
        tags.any? { |v| (weak ? v.delete_prefix('W/') : v) == tag }
      end
    end
  end
end
