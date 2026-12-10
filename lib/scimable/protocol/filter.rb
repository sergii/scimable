# frozen_string_literal: true

require "json"
require "strscan"
require_relative "wire_error"

module Scimable
  module Protocol
    module Filter
      MAX_BYTES = 2048
      MAX_TOKENS = 256
      MAX_NODES = 128
      MAX_DEPTH = 16
      Token = Data.define(:kind, :value, :start, :finish)
      Literal = Data.define(:kind, :value)
      Comparison = Data.define(:path, :operator, :literal)
      Presence = Data.define(:path)
      Logical = Data.define(:operator, :operands)
      Negation = Data.define(:expression)
      ValuePath = Data.define(:path, :expression)

      def self.invalid!
        raise WireError.new("Invalid filter syntax or complexity", scim_type: "invalidFilter")
      end

      class Lexer
        STRING = /"(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*"/
        NUMBER = /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/
        WORD = /[A-Za-z$][A-Za-z0-9_$.:%-]*/
        PUNCTUATION = { "(" => :open, ")" => :close, "[" => :bracket, "]" => :end_bracket }.freeze

        def self.call(input)
          Filter.invalid! unless input.is_a?(String) && input.bytesize.between?(1, MAX_BYTES)
          text = input.dup.force_encoding(Encoding::UTF_8)
          Filter.invalid! unless text.valid_encoding?
          scanner = StringScanner.new(text)
          tokens = []
          until scanner.eos?
            scanner.skip(/[ \t]+/)
            break if scanner.eos?
            start = scanner.pos
            if (raw = scanner.scan(STRING))
              kind = :string
              value = JSON.parse(raw)
              Filter.invalid! unless value.valid_encoding?
            elsif (raw = scanner.scan(NUMBER))
              kind = :number
              value = raw
            elsif (raw = scanner.scan(WORD))
              kind = :word
              value = raw
            else
              value = scanner.getch
              kind = PUNCTUATION[value]
              Filter.invalid! unless kind
            end
            tokens << Token.new(kind, value.freeze, start, scanner.pos)
            Filter.invalid! if tokens.size > MAX_TOKENS
          end
          (tokens << Token.new(:eof, nil, scanner.pos, scanner.pos)).freeze
        rescue JSON::ParserError
          Filter.invalid!
        end
      end

      class Parser
        NAME = /(?:[A-Za-z][A-Za-z0-9_-]*|\$ref)/i
        PATH = /\A(?:urn:[A-Za-z0-9][A-Za-z0-9-]*:[A-Za-z0-9._:%-]+:)?#{NAME}(?:\.#{NAME})?\z/i
        OPERATORS = %w[eq ne co sw ew gt lt ge le].freeze

        def self.call(input)
          new(Lexer.call(input)).parse
        end

        def initialize(tokens)
          @tokens = tokens
          @index = 0
          @nodes = 0
        end

        def parse
          result = expression(0, false)
          Filter.invalid! unless current.kind == :eof
          result
        end

        private

        def current = @tokens.fetch(@index)

        def take
          token = current
          Filter.invalid! if token.kind == :eof
          @index += 1
          token
        end

        def expect(kind)
          Filter.invalid! unless current.kind == kind
          take
        end

        def keyword?(word)
          current.kind == :word && current.value.casecmp?(word)
        end

        def spaced!
          Filter.invalid! unless @index.positive? && @tokens[@index - 1].finish < current.start
        end

        def node(value)
          @nodes += 1
          Filter.invalid! if @nodes > MAX_NODES
          value
        end

        def expression(depth, inside_value)
          Filter.invalid! if depth > MAX_DEPTH
          logical(:or) { logical(:and) { primary(depth, inside_value) } }
        end

        def logical(operator)
          items = [yield]
          while keyword?(operator.to_s)
            spaced!
            take
            spaced!
            items << yield
          end
          items.size == 1 ? items.first : node(Logical.new(operator, items.freeze))
        end

        def primary(depth, inside_value)
          if current.kind == :open
            take
            result = expression(depth + 1, inside_value)
            expect(:close)
            return result
          end
          # A schema can itself define an attribute named "not".
          if keyword?("not") && @tokens[@index + 1]&.kind == :open
            take
            expect(:open)
            result = expression(depth + 1, inside_value)
            expect(:close)
            return node(Negation.new(result))
          end
          path = expect(:word).value
          Filter.invalid! unless PATH.match?(path)
          if current.kind == :bracket
            Filter.invalid! if inside_value || @tokens[@index - 1].finish != current.start
            take
            result = expression(depth + 1, true)
            expect(:end_bracket)
            return node(ValuePath.new(path, result))
          end
          spaced!
          operator = expect(:word).value.downcase
          return node(Presence.new(path)) if operator == "pr"
          Filter.invalid! unless OPERATORS.include?(operator)
          spaced!
          node(Comparison.new(path, operator.to_sym, literal))
        end

        def literal
          token = take
          case token.kind
          when :string, :number
            # Keep exact number lexemes for the future typed compiler.
            Literal.new(token.kind, token.value)
          when :word
            case token.value
            when "true" then Literal.new(:boolean, true)
            when "false" then Literal.new(:boolean, false)
            when "null" then Literal.new(:null, nil)
            else Filter.invalid!
            end
          else Filter.invalid!
          end
        end
      end
    end
  end
end
