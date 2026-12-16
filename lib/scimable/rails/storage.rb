# frozen_string_literal: true

module Scimable
  module RailsIntegration
    Resource = Data.define(:kind, :model, :id, :label, :folded_label, :active, :external_id, :profile, :enterprise, :manager_id, :extensions, :extension_schemas, :document_filter_limit, :profile_columns) do
      def initialize(kind:, model:, id:, label:, folded_label:, active: nil, external_id: nil, profile: nil, enterprise: nil, manager_id: nil, extensions: nil, extension_schemas: [], document_filter_limit: nil, profile_columns: {})
        raise ArgumentError, "Invalid mapped profile" unless profile_columns.is_a?(Hash) && (profile.nil? || profile_columns.empty?)
        columns = [id, label, folded_label, active, external_id, profile, enterprise, manager_id, extensions].compact + profile_columns.values
        extension_schemas = Protocol::CustomExtensions.new(extension_schemas).schemas
        unless %i[users groups].include?(kind) && model.is_a?(Class) && model < ::ActiveRecord::Base &&
            columns.all? { |v| v.is_a?(Symbol) && /\A[a-z_][a-z0-9_]*\z/.match?(v.to_s) } &&
            columns.uniq.size == columns.size && (columns & %i[tenant_key directory_key]).empty? &&
            (document_filter_limit.nil? || (kind == :users && document_filter_limit.instance_of?(Integer) &&
              document_filter_limit.between?(1, 500) && ([profile, enterprise, extensions].any? || !profile_columns.empty?))) &&
            (enterprise.nil? == manager_id.nil?) && (extensions.nil? == extension_schemas.empty?) &&
            (kind == :users ? !active.nil? : active.nil? && external_id.nil? && profile.nil? && enterprise.nil? && extensions.nil? && profile_columns.empty?)
          raise ArgumentError, "Invalid resource mapping"
        end
        super(kind: kind, model: model, id: id, label: label, folded_label: folded_label, active: active, external_id: external_id,
          profile: profile, enterprise: enterprise, manager_id: manager_id, extensions: extensions, extension_schemas: extension_schemas, document_filter_limit: document_filter_limit, profile_columns: profile_columns.dup.freeze)
      end

      def profile_enabled? = !profile.nil? || !profile_columns.empty?
    end

    CustomResourceMapping = Data.define(:contract, :model, :id, :document, :document_filter_limit) do
      def initialize(contract:, model:, id:, document:, document_filter_limit:)
        columns = [id, document]
        unless contract.instance_of?(Protocol::CustomResource) && model.is_a?(Class) && model < ::ActiveRecord::Base &&
            columns.uniq.size == 2 && columns.all? { |v| v.is_a?(Symbol) && /\A[a-z_][a-z0-9_]*\z/.match?(v.to_s) } &&
            (columns & %i[tenant_key directory_key]).empty? &&
            document_filter_limit.instance_of?(Integer) && document_filter_limit.between?(1, 500)
          raise ArgumentError, "Invalid custom resource mapping"
        end
        super
      end
    end

    Lifecycle = Data.define(:created, :modified, :map_write, :after_write) do
      def initialize(created: nil, modified: nil, map_write: nil, after_write: nil)
        unless ((created.nil? && modified.nil?) ||
            ([created, modified].all? { |v| v.is_a?(Symbol) && /\A[a-z_][a-z0-9_]*\z/.match?(v.to_s) } && created != modified)) &&
            [map_write, after_write].all? { |v| v.nil? || v.respond_to?(:call) }
          raise ArgumentError, "Invalid lifecycle configuration"
        end
        super
      end
    end

    # Reference persistence for dedicated SCIM directory models. All writes,
    # including other host writers, must use this directory-lock convention.
    class Storage
      SCOPE_COLUMNS = %w[tenant_key directory_key].freeze
      MAX_MEMBERS = Protocol::GroupWire::MAX_MEMBERS
      MAX_PAGE_MEMBERS = 10_000
      def initialize(directory:, membership:, users:, groups:, deprovision_guard: nil, custom_resources: [], lifecycle: {}, immutable_profile_attributes: [], allow_unassigned_active: false)
        @directory, @membership, @users, @groups = directory, membership, users, groups
        raise ArgumentError, "Invalid deprovision guard" unless deprovision_guard.nil? || deprovision_guard.respond_to?(:call)
        unless [true, false].include?(allow_unassigned_active) && (!allow_unassigned_active || deprovision_guard.respond_to?(:call))
          raise ArgumentError, "Unassigned active requires explicit opt-in and deprovision guard"
        end
        @allow_unassigned_active = allow_unassigned_active
        @deprovision_guard = deprovision_guard
        @custom_extensions = Protocol::CustomExtensions.new(users.extension_schemas)
        @custom_resources = custom_resources.to_h { |r| [r.contract.name, r] }.freeze
        raise ArgumentError, "Duplicate custom resource" unless @custom_resources.size == custom_resources.size
        @lifecycle = lifecycle.dup.freeze
        supported = users.profile ? Protocol::UserProfileAttributes::STRINGS : users.profile_columns.keys & Protocol::UserProfileAttributes::STRINGS
        unless immutable_profile_attributes.is_a?(Array) && immutable_profile_attributes.uniq == immutable_profile_attributes &&
            (immutable_profile_attributes - supported).empty?
          raise ArgumentError, "Immutable attributes must be mapped scalar User profile fields"
        end
        @immutable_profile_attributes = immutable_profile_attributes.map { |name| name.dup.freeze }.freeze
        mappings = { users: users, groups: groups }.merge(@custom_resources)
        unless (@lifecycle.keys - mappings.keys).empty? && @lifecycle.values.all? { |v| v.instance_of?(Lifecycle) }
          raise ArgumentError, "Unknown lifecycle resource"
        end
        @lifecycle.each do |kind, config|
          mapping = mappings.fetch(kind)
          columns = mapping.to_h.except(:kind, :model, :contract, :extension_schemas, :document_filter_limit, :profile_columns).values.compact + (mapping.respond_to?(:profile_columns) ? mapping.profile_columns.values : [])
          if config.created && ([config.created, config.modified] & (columns + %i[id tenant_key directory_key])).any?
            raise ArgumentError, "Lifecycle timestamp overlaps resource mapping"
          end
          if config.map_write && kind != :users
            raise ArgumentError, "Write mapping currently supports User profile attributes only"
          end
          if config.map_write && !users.profile_enabled?
            raise ArgumentError, "Write mapping requires User profile storage"
          end
        end
        @models = [directory, membership, users.model, groups.model] + custom_resources.map(&:model)
        raise ArgumentError, "Distinct ActiveRecord models and tables required" unless @models.uniq.size == @models.size && @models.all? { |m| m.is_a?(Class) && m < ::ActiveRecord::Base } && @models.map(&:table_name).uniq.size == @models.size
        @pool = directory.connection_pool
        raise ArgumentError, "All models must share one connection pool" unless @models.all? { |m| m.connection_pool.equal?(@pool) }
        @context = :"scimable_storage_#{object_id}"
      end

      def endpoint(kind, authorize:)
        adapter = ->(**args) { call(kind, **args) }
        options = { authorize: ->(**args) { authorize.call(resource_type: kind, **args) }, adapter: adapter,
          filter_adapter: adapter, patch_adapter: adapter, unit_of_work: method(:transaction) }
        options.merge!(external_ids: !@users.external_id.nil?, profile_attributes: @users.profile_enabled?, mapped_profile_paths: (@users.profile_columns.keys unless @users.profile_columns.empty?), enterprise_attributes: !@users.enterprise.nil?, custom_extensions: @custom_extensions.schemas, immutable_profile_attributes: @immutable_profile_attributes, allow_unassigned_active: @allow_unassigned_active) if kind == :users
        options
      end

      def custom_endpoint(name, authorize:, mutation_journal: nil)
        r = @custom_resources.fetch(name)
        { contract: r.contract, authorize: ->(**args) { authorize.call(resource_type: name, **args) },
          adapter: ->(**args) { call(name, **args) }, unit_of_work: method(:transaction), mutation_journal: mutation_journal }
      end

      # Fail before exposing a mount if its basic persistence constraints are absent.
      def verify!
        verify_pool!
        @pool.with_connection do |db|
          raise ArgumentError, "Unsupported database" unless %w[PostgreSQL SQLite].include?(db.adapter_name)
          raise ArgumentError, "SQLite foreign keys disabled" if db.adapter_name == "SQLite" && db.select_value("PRAGMA foreign_keys").to_i != 1
          check_columns!(@directory, SCOPE_COLUMNS)
          check_unique!(db, @directory, SCOPE_COLUMNS)
          [@users, @groups].each do |r|
            check_columns!(r.model, SCOPE_COLUMNS + [r.id, r.label, r.folded_label].map(&:to_s))
            unless [r.id, r.label, r.folded_label].all? { |column| %i[string text].include?(r.model.columns_hash.fetch(column.to_s).type) }
              raise ArgumentError, "Invalid resource column types"
            end
            if r.active
              column = r.model.columns_hash[r.active.to_s]
              unless column && column.type == :boolean && column.null == @allow_unassigned_active &&
                  (!@allow_unassigned_active || (column.default.nil? && column.default_function.nil?))
                raise ArgumentError, "Active column must match explicit lifecycle contract (nullable without default for unassigned active)"
              end
            end
            check_unique!(db, r.model, SCOPE_COLUMNS + [r.id.to_s])
            check_unique!(db, r.model, SCOPE_COLUMNS + [r.folded_label.to_s]) if r.kind == :users
            check_fk!(db, r.model, @directory, SCOPE_COLUMNS, SCOPE_COLUMNS)
          end
          if @users.external_id
            column = @users.model.columns_hash[@users.external_id.to_s]
            raise ArgumentError, "External ID requires a nullable string or text column" unless column && column.null && %i[string text].include?(column.type)
          end
          if @users.profile
            column = @users.model.columns_hash[@users.profile.to_s]
            raise ArgumentError, "Profile requires a non-null JSON or JSONB column" unless column && !column.null && %i[json jsonb].include?(column.type)
          end
          @users.profile_columns.each do |path, name|
            column = @users.model.columns_hash[name.to_s]
            collection = Protocol::UserProfileAttributes::COLLECTIONS.include?(path)
            unless column && (collection ? (!column.null && %i[json jsonb].include?(column.type)) : (column.null && %i[string text].include?(column.type)))
              raise ArgumentError, "Invalid embedded profile column: #{name}"
            end
          end
          if @users.enterprise
            column = @users.model.columns_hash[@users.enterprise.to_s]
            manager = @users.model.columns_hash[@users.manager_id.to_s]
            raise ArgumentError, "Enterprise requires a non-null JSON or JSONB column" unless column && !column.null && %i[json jsonb].include?(column.type)
            raise ArgumentError, "Manager requires a nullable string or text column" unless manager && manager.null && %i[string text].include?(manager.type)
            check_fk!(db, @users.model, @users.model, SCOPE_COLUMNS + [@users.manager_id.to_s], SCOPE_COLUMNS + [@users.id.to_s], restrictive: true)
          end
          if @users.extensions
            column = @users.model.columns_hash[@users.extensions.to_s]
            raise ArgumentError, "Extensions require a non-null JSON or JSONB column" unless column && !column.null && %i[json jsonb].include?(column.type)
          end
          @custom_resources.each_value do |r|
            check_columns!(r.model, SCOPE_COLUMNS + [r.id.to_s, r.document.to_s])
            unless %i[string text].include?(r.model.columns_hash.fetch(r.id.to_s).type) &&
                %i[json jsonb].include?(r.model.columns_hash.fetch(r.document.to_s).type)
              raise ArgumentError, "Invalid custom resource column types"
            end
            check_unique!(db, r.model, SCOPE_COLUMNS + [r.id.to_s])
            check_fk!(db, r.model, @directory, SCOPE_COLUMNS, SCOPE_COLUMNS)
          end
          @lifecycle.each do |kind, config|
            next unless config.created
            r = @custom_resources[kind] || resource(kind)
            columns = [config.created, config.modified].map(&:to_s)
            check_columns!(r.model, columns)
            unless columns.all? { |name| r.model.columns_hash.fetch(name).type == :datetime }
              raise ArgumentError, "Lifecycle timestamps require datetime columns"
            end
          end
          check_columns!(@membership, SCOPE_COLUMNS + %w[group_id user_id])
          check_unique!(db, @membership, SCOPE_COLUMNS + %w[group_id user_id])
          check_fk!(db, @membership, @users.model, SCOPE_COLUMNS + ["user_id"], SCOPE_COLUMNS + [@users.id.to_s])
          check_fk!(db, @membership, @groups.model, SCOPE_COLUMNS + ["group_id"], SCOPE_COLUMNS + [@groups.id.to_s])
        end
        true
      end

      def transaction(scope:, **)
        verify_pool!
        keys = scope_keys(scope)
        raise TypeError, "Nested SCIM unit of work" if Thread.current[@context]
        @pool.with_connection do |db|
          raise TypeError, "SCIM requires an outermost transaction" if db.transaction_open?
          completed = false
          result = db.transaction do
            # PostgreSQL locks the directory row; Rails SQLite uses BEGIN IMMEDIATE.
            @directory.unscoped.where(keys).lock(true).sole
            Thread.current[@context] = keys
            value = yield
            completed = true
            value
          ensure
            Thread.current[@context] = nil
          end
          raise TypeError, "SCIM transaction rolled back" unless completed
          result
        end
      rescue ::ActiveRecord::RecordNotFound
        raise NotFound, "Directory not found"
      rescue ::ActiveRecord::RecordNotUnique
        raise Conflict, "Resource conflicts"
      rescue ::ActiveRecord::RecordInvalid, ::ActiveRecord::RecordNotDestroyed, ::ActiveRecord::InvalidForeignKey
        raise InvalidRequest, "Invalid resource"
      end

      def call(kind, scope:, operation:, resource_id:, payload:, query:)
        verify_pool!
        keys = scope_keys(scope)
        if Thread.current[@context]
          raise Forbidden, "Scope mismatch" unless Thread.current[@context] == keys
          execute(kind, keys, operation, resource_id, payload, query)
        elsif %i[list fetch].include?(operation)
          transaction(scope: scope) { execute(kind, keys, operation, resource_id, payload, query) }
        else
          raise TypeError, "SCIM writes require the active unit of work"
        end
      end

      private

      def verify_pool!
        raise TypeError, "SCIM model connection pool changed" unless @models.all? { |m| m.connection_pool.equal?(@pool) }
      end

      def check_columns!(model, names)
        missing = names.reject { |n| model.columns_hash[n] && !model.columns_hash[n].null }
        raise ArgumentError, "Missing or nullable columns on #{model.name}: #{missing.join(', ')}" unless missing.empty?
      end

      def check_unique!(db, model, columns)
        unless db.indexes(model.table_name).any? { |i| i.unique && i.where.nil? && i.columns == columns }
          raise ArgumentError, "Missing unique index on #{model.name}: #{columns.join(', ')}"
        end
      end

      def check_fk!(db, model, target, columns, primary, restrictive: false)
        unless db.foreign_keys(model.table_name).any? { |fk| fk.to_table == target.table_name && Array(fk.column) == columns && Array(fk.primary_key) == primary && (!restrictive || ([nil, :restrict, :no_action].include?(fk.on_delete) && [nil, :restrict, :no_action].include?(fk.on_update))) }
          raise ArgumentError, "Missing scoped foreign key on #{model.name}"
        end
      end

      def scope_keys(scope)
        raise InvalidScope unless scope.instance_of?(Scope)
        { tenant_key: scope.tenant_key, directory_key: scope.directory_key }.freeze
      end

      def resource(kind) = { users: @users, groups: @groups }.fetch(kind)
      def relation(model, keys) = model.unscoped.where(keys)
      def fold(value) = value.downcase(:fold)
      def find(r, keys, id) = relation(r.model, keys).find_by!(r.id => id)
      def label(r) = r.kind == :users ? :user_name : :display_name

      def execute(kind, keys, op, id, payload, query)
        result = if @custom_resources.key?(kind)
          execute_custom(@custom_resources.fetch(kind), keys, op, id, payload, query)
        else
          execute_builtin(kind, keys, op, id, payload, query)
        end
        hook = @lifecycle[kind]&.after_write
        if hook && %i[create replace patch remove].include?(op)
          actual_id = id || result.fetch(:id) { result.fetch("id") }
          unless hook.call(scope: Scope.new(**keys), resource_type: kind, operation: op, resource_id: actual_id.dup.freeze).equal?(true)
            raise TypeError, "Lifecycle hook rejected write"
          end
        end
        result
      end

      def execute_builtin(kind, keys, op, id, payload, query)
        r = resource(kind)
        case op
        when :list then list(r, keys, query)
        when :fetch then snapshot(r, keys, find(r, keys, id))
        when :create, :replace, :patch then write(r, keys, op, id, payload)
        when :remove
          row = find(r, keys, id)
          guard_deprovision(keys, :remove) if kind == :users
          relation(@membership, keys).where((kind == :users ? :user_id : :group_id) => id).delete_all
          row.destroy!
          true
        else raise InvalidRequest
        end
      rescue ::ActiveRecord::RecordNotFound
        raise NotFound, "Resource not found"
      end

      def custom_snapshot(r, record)
        r.contract.document(record.public_send(r.id), record.public_send(r.document)).merge(timestamp_snapshot(r.contract.name, record))
      rescue Protocol::WireError
        raise TypeError, "Invalid persisted custom resource"
      end

      def execute_custom(r, keys, op, id, payload, query)
        rows = relation(r.model, keys)
        case op
        when :list
          if query.instance_of?(FilterListQuery)
            raise InvalidRequest unless query.resource_type == r.contract.name
            records = rows.order(r.model.arel_table[r.id].asc).limit(r.document_filter_limit + 1).to_a
            if records.size > r.document_filter_limit
              raise Protocol::WireError.new("Custom resource filter exceeds configured limit", scim_type: "tooMany")
            end
            ids = records.filter_map { |record| record.public_send(r.id) if query.plan.match?(custom_snapshot(r, record)) }
            rows = rows.where(r.id => ids)
          elsif !query.instance_of?(ListQuery) || query.attribute || query.sort || query.cursor
            raise InvalidRequest
          end
          total = rows.count
          page = query.count.zero? ? [] : rows.order(r.model.arel_table[r.id].asc).offset(query.start_index - 1).limit(query.count).to_a
          ListResult.new(rows: page.map { |record| custom_snapshot(r, record) }, total_results: total)
        when :fetch
          custom_snapshot(r, find(r, keys, id))
        when :create
          id = SecureRandom.uuid
          fields = r.contract.fields(r.contract.document(id, payload), expected_id: id)
          attrs = { r.id => id, r.document => fields }.merge(timestamp_changes(r.contract.name, nil, changed: true))
          record = r.model.unscoped.create!(keys.merge(attrs))
          custom_snapshot(r, record)
        when :replace, :patch
          record = find(r, keys, id)
          if op == :patch
            mutation = payload.fetch(:mutation)
            raise InvalidRequest unless mutation.instance_of?(Protocol::Patch::Application::Prepared) && mutation.resource_type == r.contract.name
            fields = r.contract.fields(mutation.apply(snapshot: custom_snapshot(r, record).except(:timestamps)).snapshot, expected_id: id)
          else
            fields = r.contract.fields(r.contract.document(id, payload), expected_id: id)
          end
          attrs = { r.document => fields }.merge(timestamp_changes(r.contract.name, record, changed: record.public_send(r.document) != fields))
          record.update!(attrs)
          custom_snapshot(r, record)
        when :remove
          find(r, keys, id).destroy!
          true
        else raise InvalidRequest
        end
      end

      def snapshot(r, keys, record, member_map: nil)
        id = record.public_send(r.id)
        result = { id: id, label(r) => record.public_send(r.label) }
        if r.kind == :users
          active = record.public_send(r.active)
          result[:active] = active unless active.nil? && @allow_unassigned_active
          result[:external_id] = UserData::WIRE.attribute("externalId", record.public_send(r.external_id)) if r.external_id
          result.merge!(read_profile(record.public_send(r.profile))) if r.profile
          result.merge!(read_mapped_profile(r, record)) unless r.profile_columns.empty?
          result.merge!(read_enterprise(record, r)) if r.enterprise
          result[:extensions] = read_extensions(record.public_send(r.extensions)) if r.extensions
          result[:group_ids] = member_map ? member_map.fetch(id, []) : memberships(keys, :user_id, id, :group_id)
        else
          result[:member_ids] = member_map ? member_map.fetch(id, []) : memberships(keys, :group_id, id, :user_id)
        end
        result.merge(timestamp_snapshot(r.kind, record))
      end

      def read_profile(value)
        # Stored JSON contains only the normalized, enabled wire attributes.
        normalized = Protocol::UserProfileAttributes.canonical(value, Protocol::UserProfileAttributes::KEYS)
        UserData.from_wire(normalized.to_h { |key, item|
          [key, Protocol::UserProfileAttributes.normalize(key, item)]
        }.compact)
      rescue Protocol::WireError, TypeError
        raise TypeError, "Invalid stored User profile"
      end

      def read_mapped_profile(r, record)
        wire = {}
        r.profile_columns.each do |path, column|
          value = record.public_send(column)
          top, child = path.split(".")
          if child
            (wire[top] ||= {})[child] = value
          else
            wire[top] = value
          end
        end
        read_profile(wire)
      end

      def mapped_profile_changes(r, wire)
        values = {}
        wire.each do |top, value|
          next if value.nil?
          if top == "name"
            value.each { |child, item| values["name.#{child}"] = item }
          else
            values[top] = value
          end
        end
        unless (values.keys - r.profile_columns.keys).empty?
          raise Protocol::WireError.new("Unmapped profile attribute", scim_type: "invalidValue")
        end
        r.profile_columns.to_h do |path, column|
          value = values[path]
          value ||= [] if Protocol::UserProfileAttributes::COLLECTIONS.include?(path)
          [column, value]
        end
      end

      def read_extensions(value)
        @custom_extensions.normalize(value)
      rescue Protocol::WireError
        raise TypeError, "Invalid stored custom extensions"
      end

      def read_enterprise(record, resource)
        extension = Protocol::EnterpriseUserAttributes
        fields = Protocol::UserProfileAttributes.canonical(record.public_send(resource.enterprise), extension::STRINGS)
        normalized = fields.to_h { |key, value| [key, extension.normalize(key, value)] }.compact
        manager = record.public_send(resource.manager_id)
        normalized["manager"] = extension.manager({ "value" => manager }, store_reference: false) if manager
        normalized.empty? ? {} : UserData.from_wire(extension::URN => normalized)
      rescue Protocol::WireError, TypeError
        raise TypeError, "Invalid stored enterprise User attributes"
      end

      def enterprise_columns(resource, keys, id, proposed)
        extension = Protocol::EnterpriseUserAttributes
        wire = UserData.to_wire(proposed).fetch(extension::URN, {}) || {}
        normalized = extension.mount_attributes(wire)&.compact || {}
        manager = normalized.delete("manager")&.fetch("value")
        if manager && (manager == id || !relation(resource.model, keys).exists?(resource.id => manager))
          raise Protocol::WireError.new("Invalid manager reference", scim_type: "invalidValue")
        end
        { resource.enterprise => normalized, resource.manager_id => manager }
      end

      def memberships(keys, column, id, selected)
        ids = relation(@membership, keys).where(column => id).order(selected).limit(MAX_MEMBERS + 1).pluck(selected)
        raise InvalidRequest, "Membership limit exceeded" if ids.size > MAX_MEMBERS
        ids
      end

      def list(r, keys, query)
        rows = relation(r.model, keys)
        case query
        when ListQuery
          if query.attribute
            if query.attribute == label(r)
              rows = rows.where(r.folded_label => fold(query.value))
            elsif query.attribute == :external_id && r.external_id
              rows = rows.where(r.external_id => query.value)
            else
              raise InvalidRequest
            end
          end
        when FilterListQuery
          raise InvalidRequest unless query.resource_type == (r.kind == :users ? "User" : "Group")
          rows = if r.document_filter_limit && document_filter?(r, query.plan)
            document_filter(r, keys, rows, query.plan)
          else
            rows.where(compiler(r).compile(query.plan))
          end
        else raise InvalidRequest
        end
        total = rows.count
        order = if query.sort
          column = query.sort.attribute == :id ? r.id : (query.sort.attribute == label(r) ? r.folded_label : raise(InvalidRequest))
          r.model.arel_table[column].public_send(query.sort.direction)
        else
          r.model.arel_table[r.id].asc
        end
        if query.cursor
          rows = rows.where(r.model.arel_table[r.id].gt(query.cursor.after)) if query.cursor.after
          records = query.count.zero? ? [] : rows.order(r.model.arel_table[r.id].asc).limit(query.count + 1).to_a
          more = records.size > query.count
          records = records.first(query.count)
        else
          records = query.count.zero? ? [] : rows.order(order, r.model.arel_table[r.id].asc).offset(query.start_index - 1).limit(query.count).to_a
          more = nil
        end
        member_map = page_memberships(r, keys, records)
        ListResult.new(rows: records.map { |record| snapshot(r, keys, record, member_map: member_map) }, total_results: total, more: more)
      end

      # One bounded membership read for a page instead of an N+1 query.
      def page_memberships(r, keys, records)
        return {} if records.empty?
        ids = records.map { |record| record.public_send(r.id) }
        column, selected = r.kind == :users ? %i[user_id group_id] : %i[group_id user_id]
        pairs = relation(@membership, keys).where(column => ids).order(column, selected).limit(MAX_PAGE_MEMBERS + 1).pluck(column, selected)
        raise InvalidRequest, "Page membership limit exceeded" if pairs.size > MAX_PAGE_MEMBERS
        map = {}
        pairs.each do |id, value|
          values = (map[id] ||= [])
          values << value
          raise InvalidRequest, "Membership limit exceeded" if values.size > MAX_MEMBERS
        end
        map
      end

      # The plan is already schema-bound. Only explicitly persisted paths may
      # select the bounded document evaluator; unknown/unmapped paths fail closed.
      def document_filter?(r, plan)
        paths = filter_paths(plan.expression)
        documents = []
        if r.profile_enabled?
          profile = Protocol::UserProfileAttributes
          documents.concat(profile::STRINGS.map { |key| [key] })
          documents << ["name"]
          documents.concat(profile::NAME_FIELDS.map { |key| ["name", key] })
          profile::COLLECTIONS.each do |key|
            documents << [key]
            documents.concat(%w[value type primary].map { |field| [key, field] })
          end
        end
        if r.enterprise
          ent = Protocol::EnterpriseUserAttributes
          documents.concat(ent::STRINGS.map { |key| [ent::URN, key] })
          documents.concat([[ent::URN, "manager"], [ent::URN, "manager", "value"]])
        end
        @custom_extensions.schemas.each do |schema|
          schema.fetch(:attributes).each do |descriptor|
            prefix = [schema.fetch(:id), descriptor.fetch(:name)]
            documents << prefix
            descriptor.fetch(:subAttributes, []).each { |child| documents << prefix + [child.fetch(:name)] }
          end
        end
        return false unless paths.any? { |path| documents.include?(path) }

        columns = [%w[id], %w[userName], %w[active], %w[groups], %w[groups value]]
        columns << ["externalId"] if r.external_id
        Protocol::Filter.invalid! unless (paths - documents - columns).empty?
        true
      end

      def filter_paths(node, prefix = [])
        filter = Protocol::Filter
        case node
        when filter::Logical then node.operands.flat_map { |child| filter_paths(child, prefix) }
        when filter::Negation then filter_paths(node.expression, prefix)
        when filter::ValuePath
          path = prefix + node.path.keys
          [path] + filter_paths(node.expression, path)
        when filter::Comparison, filter::Presence then [prefix + node.path.keys]
        else filter.invalid!
        end
      end

      def document_filter(r, keys, rows, plan)
        # Bound both the number of records and total memberships read. Reject
        # rather than return a silently truncated count or page.
        records = rows.order(r.model.arel_table[r.id].asc).limit(r.document_filter_limit + 1).to_a
        if records.size > r.document_filter_limit
          raise Protocol::WireError.new("Mapped document filter scope exceeds configured limit", scim_type: "tooMany")
        end
        member_map = page_memberships(r, keys, records)
        ids = records.filter_map do |record|
          row = snapshot(r, keys, record, member_map: member_map)
          doc = UserData.to_wire(row.except(:group_ids, :extensions))
          doc.merge!(row.fetch(:extensions, {}))
          doc["groups"] = row.fetch(:group_ids).map { |id| { "value" => id, "type" => "direct" } }
          record.public_send(r.id) if plan.match?(doc)
        end
        rows.where(r.id => ids)
      end

      def compiler(r)
        table = r.model.arel_table
        members = @membership.arel_table
        col = Protocol::Filter::ArelCompiler::Collection
        columns = { ["id"] => table[r.id], [r.kind == :users ? "userName" : "displayName"] => table[r.folded_label] }
        correlations = { tenant_key: :tenant_key, directory_key: :directory_key }
        if r.kind == :users
          columns[["active"]] = table[r.active]
          columns[["externalId"]] = table[r.external_id] if r.external_id
          collections = { ["groups"] => col.new(members, correlations.merge(user_id: r.id), { ["value"] => members[:group_id] }) }
        else
          collections = { ["members"] => col.new(members, correlations.merge(group_id: r.id), { ["value"] => members[:user_id] }) }
        end
        dialect = @pool.with_connection { |db| db.adapter_name == "PostgreSQL" ? :postgresql : :sqlite }
        Protocol::Filter::ArelCompiler.new(table: table, columns: columns, collections: collections, dialect: dialect)
      end

      def write(r, keys, op, id, payload)
        record = op == :create ? nil : find(r, keys, id)
        old = snapshot(r, keys, record).except(:timestamps) if record
        id ||= SecureRandom.uuid
        proposed = if r.kind == :users
          user_change(old, op, id, payload)
        else
          group_change(keys, old, op, id, payload)
        end
        if r.kind == :users
          # PUT omission preserves assigned immutable fields. PATCH is checked by
          # the mount registry per operation, then again after trusted mapping.
          if op == :replace && old
            @immutable_profile_attributes.each do |name|
              key = UserData::ROOT.fetch(name)
              proposed[key] = old[key] if !payload.key?(key) && old.key?(key)
            end
          end
          proposed = map_user_profile(keys, op, id, proposed)
          if old
            @immutable_profile_attributes.each do |name|
              key = UserData::ROOT.fetch(name)
              next if old[key].nil? || proposed[key] == old[key]
              raise Protocol::WireError.new("Immutable profile attribute", scim_type: "mutability")
            end
          end
        end
        name = proposed.fetch(label(r))
        raise InvalidRequest unless name.is_a?(String) && name.valid_encoding? && !name.strip.empty? && name.bytesize <= 1024 && !name.match?(/[[:cntrl:]]/)
        attrs = { r.label => name, r.folded_label => fold(name) }
        if r.kind == :users
          active = proposed[:active]
          unless active.equal?(true) || active.equal?(false) || (@allow_unassigned_active && active.nil?)
            raise Protocol::WireError.new("Active assignment required by storage", scim_type: "mutability")
          end
          # Unassignment removes access just like explicit deactivation. The host
          # must grant access only for active == true; never default nil to true.
          guard_deprovision(keys, :deactivate) if old && old[:active].equal?(true) && !active.equal?(true)
          attrs[r.active] = active
          attrs[r.external_id] = UserData::WIRE.attribute("externalId", proposed[:external_id]) if r.external_id
          if r.profile
            wire = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
            attrs[r.profile] = wire.to_h { |key, value| [key, Protocol::UserProfileAttributes.normalize(key, value)] }.compact
          end
          unless r.profile_columns.empty?
            wire = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
            attrs.merge!(mapped_profile_changes(r, wire))
          end
          attrs.merge!(enterprise_columns(r, keys, id, proposed)) if r.enterprise
          attrs[r.extensions] = @custom_extensions.normalize(proposed.fetch(:extensions, {})) if r.extensions
        end
        changed = !record || attrs.any? { |key, value| record.public_send(key) != value }
        changed ||= r.kind == :groups && old.fetch(:member_ids).sort != proposed.fetch(:member_ids).sort
        attrs.merge!(timestamp_changes(r.kind, record, changed: changed))
        if record
          record.update!(attrs)
        else
          record = r.model.unscoped.create!(keys.merge(attrs).merge(r.id => id))
        end
        sync_members(keys, id, proposed.fetch(:member_ids)) if r.kind == :groups
        snapshot(r, keys, find(r, keys, id))
      end

      # Trusted profile mapping may only change explicitly mapped profile fields.
      # Identity, active state, references, and memberships are never hook outputs.
      def map_user_profile(keys, op, id, proposed)
        hook = @lifecycle[:users]&.map_write
        return proposed unless hook
        profile = UserData.to_wire(proposed).slice(*Protocol::UserProfileAttributes::KEYS)
        mapped = hook.call(scope: Scope.new(**keys), operation: op, resource_id: id.dup.freeze,
          profile: JSON.parse(JSON.generate(profile)))
        normalized = Protocol::UserProfileAttributes.canonical(mapped, Protocol::UserProfileAttributes::KEYS)
        normalized = normalized.to_h { |key, value| [key, Protocol::UserProfileAttributes.normalize(key, value)] }.compact
        native = UserData.from_wire(normalized)
        proposed.except(*Protocol::UserProfileAttributes::KEYS.map { |key| UserData::ROOT.fetch(key) }).merge(native)
      end

      def timestamp_changes(kind, record, changed:)
        config = @lifecycle[kind]
        return {} unless config&.created
        now = Time.now.utc
        return { config.created => now, config.modified => now } unless record
        changed ? { config.modified => [now, record.public_send(config.modified)].max } : {}
      end

      def timestamp_snapshot(kind, record)
        config = @lifecycle[kind]
        return {} unless config&.created
        created, modified = [config.created, config.modified].map { |column| record.public_send(column) }
        raise TypeError, "Invalid persisted timestamps" unless created && modified && created <= modified
        { timestamps: { created: created.utc.iso8601(6), lastModified: modified.utc.iso8601(6) } }
      end

      def guard_deprovision(keys, operation)
        return unless @deprovision_guard
        raise Forbidden, "Deprovision denied" unless @deprovision_guard.call(scope: Scope.new(**keys), operation: operation).equal?(true)
      end

      def user_change(old, op, id, payload)
        row = case op
        when :create then payload.merge(id: id)
        when :replace
          replacement = UserData.apply_replacement(old, payload, allow_unassigned_active: @allow_unassigned_active)
          replacement[:extensions] = payload.fetch(:extensions, {}) if @users.extensions
          replacement
        when :patch
          if payload.key?(:mutation)
            mutation = payload.fetch(:mutation)
            raise InvalidRequest unless mutation.instance_of?(Protocol::Patch::Application::Prepared) && mutation.resource_type == "User"
            schemas = [Protocol::UserWire::USER]
            schemas << Protocol::EnterpriseUserAttributes::URN if old[:enterprise]
            doc = UserData.to_wire(old.except(:group_ids)).merge("schemas" => schemas,
              "groups" => old.fetch(:group_ids).map { |gid| { "value" => gid, "type" => "direct" } })
            extensions = old.fetch(:extensions, {})
            doc["schemas"].concat(extensions.keys)
            doc.merge!(extensions)
            result = mutation.apply(snapshot: doc).snapshot
            row = UserData.from_wire(result)
            row[:extensions] = @custom_extensions.normalize(result.slice(*@custom_extensions.ids)) if @users.extensions
            row
          else
            UserData.apply_patch(old, payload, allow_unassigned_active: @allow_unassigned_active)
          end
        end
        allowed = %i[id user_name active group_ids]
        allowed += [:external_id] if @users.external_id
        allowed += [:enterprise] if @users.enterprise
        allowed += [:extensions] if @users.extensions
        allowed += Protocol::UserProfileAttributes::KEYS.map { |key| UserData::ROOT.fetch(key) } if @users.profile_enabled?
        raise InvalidRequest unless (row.keys - allowed).empty? && row[:id] == id
        row
      end

      def group_change(keys, old, op, id, payload)
        scope = Scope.new(**keys)
        planner = GroupChanges.new(resolve_member: ->(scope:, member_id:) {
          scope_keys(scope) == keys && relation(@users.model, keys).exists?(@users.id => member_id)
        })
        if op == :patch && payload.key?(:mutation)
          mutation = payload.fetch(:mutation)
          raise InvalidRequest unless mutation.instance_of?(Protocol::Patch::Application::Prepared) && mutation.resource_type == "Group"
          doc = JSON.parse(JSON.generate(Protocol::GroupWire.resource(old))).except("meta")
          result = mutation.apply(snapshot: doc).snapshot
          payload = Protocol::GroupWire.replacement(result.except("id"))
          op = :replace
        end
        op == :patch ? planner.patch(scope: scope, original: old, payload: payload) :
          planner.replacement(scope: scope, id: id, payload: payload, current: old ? old.fetch(:member_ids) : [])
      end

      def sync_members(keys, group_id, ids)
        rows = relation(@membership, keys).where(group_id: group_id)
        previous = rows.pluck(:user_id)
        rows.where(user_id: previous - ids).delete_all
        (ids - previous).each do |id|
          raise InvalidRequest, "Group membership limit exceeded" if relation(@membership, keys).where(user_id: id).count >= MAX_MEMBERS
          @membership.unscoped.create!(keys.merge(group_id: group_id, user_id: id))
        end
      end
    end
  end
end
