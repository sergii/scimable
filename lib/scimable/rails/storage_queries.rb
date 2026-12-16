# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Internal query seam shared by dedicated and embedded storage.
    # Called only by Storage inside its scoped unit of work. Every relation,
    # snapshot and membership read retains the caller's authenticated keys.
    module StorageQueries
      private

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
        pairs = relation(@membership, keys).where(column => ids).order(column, selected).limit(Storage::MAX_PAGE_MEMBERS + 1).pluck(column, selected)
        raise InvalidRequest, "Page membership limit exceeded" if pairs.size > Storage::MAX_PAGE_MEMBERS
        map = {}
        pairs.each do |id, value|
          values = (map[id] ||= [])
          values << value
          raise InvalidRequest, "Membership limit exceeded" if values.size > Storage::MAX_MEMBERS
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
    end

    private_constant :StorageQueries
  end
end
