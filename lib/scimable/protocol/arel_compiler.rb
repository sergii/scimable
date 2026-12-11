# frozen_string_literal: true
# Optional Rails integration. Core never loads ActiveRecord.
require 'active_record'
require_relative 'filter_evaluator'
module Scimable
  module Protocol
    module Filter
      # Trusted storage mapping. Case-insensitive strings must map to a
      # case-folded column; textual columns require a compatible collation.
      # The host owns the scoped base relation and connection transaction.
      class ArelCompiler
        Collection = Data.define(:table,:correlations,:columns)
        def initialize(table:, columns:, collections: {}, dialect: :sqlite)
          raise ArgumentError, 'Unsupported SQL dialect' unless %i[sqlite postgresql].include?(dialect)
          @table=table; @columns=columns; @collections=collections; @dialect=dialect
          @collections.each_value do |c|
            raise ArgumentError, 'Collection requires explicit correlation' unless c.instance_of?(Collection) && !c.correlations.empty?
          end
        end
        def compile(plan)
          Filter.invalid! unless plan.instance_of?(Evaluator)
          emit(plan.expression,nil)
        end
        private
        def q(v) = Arel::Nodes.build_quoted(v)
        def fn(name,*args) = Arel::Nodes::NamedFunction.new(name,args)
        def not_(node) = Arel::Nodes::Not.new(node)
        def false_if_null(node) = fn('COALESCE',node,q(false))
        def conjunction(nodes) = nodes.reduce { |a,b| a.and(b) }
        def emit(n,collection)
          case n
          when Logical
            predicates=n.operands.map { |x| emit(x,collection) }
            n.operator==:and ? conjunction(predicates) : predicates.reduce { |a,b| a.or(b) }
          when Negation then not_(emit(n.expression,collection))
          when ValuePath
            Filter.invalid! if collection
            c=@collections[n.path.keys] || Filter.invalid!
            exists(c,emit(n.expression,c))
          when Comparison,Presence
            if collection
              scalar(n,collection.columns[n.path.keys] || Filter.invalid!)
            elsif (c=@collections[n.path.keys])
              Filter.invalid! unless n.instance_of?(Presence)
              exists(c,nil)
            elsif (pair=@collections.find { |keys,_| n.path.keys.size>keys.size && n.path.keys.first(keys.size)==keys })
              keys,c=pair; column=c.columns[n.path.keys.drop(keys.size)] || Filter.invalid!
              if n.instance_of?(Comparison) && n.literal.nil?
                Filter.invalid! unless %i[eq ne].include?(n.operator)
                assigned=exists(c,column.not_eq(nil)); n.operator==:eq ? not_(assigned) : assigned
              else
                exists(c,scalar(n,column))
              end
            else
              Filter.invalid! if n.path.descriptors.any? { |d| d[:multiValued] }
              scalar(n,@columns[n.path.keys] || Filter.invalid!)
            end
          else Filter.invalid!
          end
        end
        def exists(c,predicate)
          conditions=c.correlations.map { |child,parent| c.table[child].eq(@table[parent]) }
          conditions << predicate if predicate
          c.table.project(q(1)).where(conjunction(conditions)).exists
        end
        def scalar(n,column)
          d=n.path.descriptors.last
          Filter.invalid! if d[:type]=='complex' || %w[decimal binary dateTime].include?(d[:type])
          if n.instance_of?(Presence)
            return d[:type]=='string' ? false_if_null(column.not_eq(nil).and(column.not_eq(''))) : column.not_eq(nil)
          end
          v=n.literal
          if v.nil?
            Filter.invalid! unless %i[eq ne].include?(n.operator)
            return n.operator==:eq ? column.eq(nil) : column.not_eq(nil)
          end
          # NUL cannot be transported to PostgreSQL text storage.
          Filter.invalid! if v.is_a?(String) && v.include?("\0")
          expr=case n.operator
          when :eq then column.eq(v); when :ne then column.not_eq(v)
          when :gt then column.gt(v); when :ge then column.gteq(v); when :lt then column.lt(v); when :le then column.lteq(v)
          when :co then fn(@dialect==:sqlite ? 'instr' : 'strpos',column,q(v)).gt(0)
          when :sw then fn(@dialect==:sqlite ? 'instr' : 'strpos',column,q(v)).eq(1)
          when :ew
            if v.empty? then column.not_eq(nil)
            elsif @dialect==:sqlite then fn('substr',column,q(-v.length)).eq(v)
            else fn('right',column,q(v.length)).eq(v)
            end
          else Filter.invalid!
          end
          false_if_null(expr)
        end
      end
    end
  end
end
