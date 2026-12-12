# frozen_string_literal: true

require 'active_record'
require 'scimable/production_replay'

module Scimable
  module RailsIntegration
    # Dedicated host table on the exact same pool as the resource adapters.
    # Do not delete/reuse enrolled keys inside the advertised replay lifetime.
    class ReplayLedger
      COLUMNS = %w[tenant_key directory_key replay_key fingerprint receipt].freeze
      UNIQUE = %w[tenant_key directory_key replay_key].freeze
      def initialize(model:, connection_pool:)
        raise ArgumentError unless model.is_a?(Class) && model < ::ActiveRecord::Base && model.connection_pool.equal?(connection_pool)
        @model, @pool = model, connection_pool
        @pool.with_connection do |db|
          unless COLUMNS.all? { |name| model.columns_hash[name] && !model.columns_hash[name].null } &&
              db.indexes(model.table_name).any? { |i| i.unique && i.where.nil? && i.columns == UNIQUE }
            raise ArgumentError, 'Missing replay ledger constraints'
          end
        end
      end

      def lookup(scope:, key:)
        check!
        row = @model.unscoped.find_by(tenant_key: scope.tenant_key, directory_key: scope.directory_key, replay_key: key)
        Diagnostics::ProductionReplay::Entry.new(row.fingerprint, row.receipt) if row
      end

      def insert!(scope:, key:, entry:)
        check!
        @model.unscoped.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key, replay_key: key,
          fingerprint: entry.fingerprint, receipt: entry.receipt)
        true
      end

      private

      def check!
        raise TypeError, 'Replay ledger must share active transaction' unless @model.connection_pool.equal?(@pool) &&
          @pool.with_connection { |db| db.transaction_open? }
      end
    end
  end
end
