# frozen_string_literal: true

require_relative '../batch3/acceptance_test'
require 'active_support/notifications'

class Batch5ScaleTest < Minitest::Test
  include Batch3Lab
  E = Scimable::Protocol
  BULK = Scimable::Rack::BulkEndpoint::REQUEST

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
    @now = 1000
    @errors = []
    @codec = E::Cursor.new(key: 'k' * 32, ttl: 10, clock: -> { @now })
    config = Scimable::RailsIntegration.configure(authentication: AUTH,
      authorize_discovery: ->(principal:) { true },
      authorize: ->(principal:, operation:, **) { principal.actor_ref != 'read-only' || %i[list fetch].include?(operation) },
      directory: CRMable::Directory, membership: CRMable::Membership,
      scale: true, cursor_codec: @codec,
      authorize_bulk: ->(principal:) { principal.actor_ref != 'read-only' },
      on_error: ->(error, _) { @errors << error }) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end
    @app = config.build(mount_path: ROOT)
  end

  def raw(verb, path, token: 'a', data: nil, headers: {})
    Rack::MockRequest.new(->(env) { @app.call(env.merge('SCRIPT_NAME' => ROOT)) }).request(verb, path,
      { 'HTTP_AUTHORIZATION' => "Bearer #{token}", 'CONTENT_TYPE' => 'application/scim+json', input: data ? JSON.generate(data) : '' }.merge(headers))
  end

  def request(verb, path, expected: 200, **args)
    result = raw(verb, path, **args)
    assert_equal expected, result.status, "#{verb} #{path} #{result.body} #{@errors.map { |e| e.full_message(highlight: false).lines.first(4).join }.join("\n") }"
    [result, result.body.empty? ? nil : JSON.parse(result.body)]
  end

  def user(name, token: 'a')
    request('POST', '/Users', token: token, expected: 201, data: { schemas: [USER], userName: name })
  end

  def patch(id, name, tag, expected: 200, token: 'a')
    request('PATCH', '/Users/' + id, token: token, expected: expected,
      headers: { 'HTTP_IF_MATCH' => tag }, data: { schemas: [PATCH], Operations: [{ op: 'replace', path: 'userName', value: name }] })
  end

  def test_discovery_status_tracks_real_mount_and_http_contracts
    _, config = request('GET', '/ServiceProviderConfig')
    status = @app.capabilities.feature_status
    %i[patch filter sort etag bulk].each do |feature|
      assert_equal config.fetch(feature.to_s).fetch('supported'), status.dig(feature, :advertised)
    end
    assert_equal %w[User Group], status.dig(:patch, :generic_adapter_resources)
    assert_equal %w[User Group], status.dig(:filter, :generic_adapter_resources)
    assert_equal config.dig('pagination', 'cursor'), status.dig(:cursor, :advertised)
    assert_equal 10, config.dig('pagination', 'cursorTimeout')
    assert status.dig(:bulk, :enabled)
    refute status.dig(:bulk, :advertised)
    response, u = user('Discovery Ada')
    id = u.fetch('id')
    patch(id, 'Discovery Grace', response['etag'])
    _, filtered = request('GET', '/Users?filter=userName%20eq%20%22Discovery%20Grace%22')
    assert_equal [id], filtered.fetch('Resources').map { |row| row.fetch('id') }
    assert_equal ['201'], bulk([create_op('Discovery Bulk', 'discovery')]).fetch('Operations').map { |op| op.fetch('status') }
  end

  def test_conditional_write_read_projection_and_scope
    first, row = user('Ada')
    tag = first['etag']
    assert_match(/\A"[a-f0-9]{64}"\z/, tag)
    assert_equal tag, row.dig('meta', 'version')
    id = row.fetch('id')
    assert_equal tag, request('GET', '/Users/' + id).first['etag']
    request('GET', '/Users/' + id, headers: { 'HTTP_IF_NONE_MATCH' => 'W/' + tag }, expected: 304)
    projected, body = request('GET', '/Users/' + id + '?attributes=id,userName,meta.version')
    assert_nil projected['etag']
    assert_equal tag, body.dig('meta', 'version')
    request('GET', '/Users/' + id + '?attributes=id', headers: { 'HTTP_IF_NONE_MATCH' => tag }, expected: 400)
    patch(id, 'No', 'W/' + tag, expected: 412)
    patch(id, 'No', 'bogus', expected: 400)
    patch(id, 'No', tag, token: 'b', expected: 404)
    patch(id, 'No', tag, token: 'read-only', expected: 403)
    patch(id, 'No', '"' + '0' * 64 + '"', token: 'read-only', expected: 403)
    changed, body = patch(id, 'Grace', tag)
    refute_equal tag, changed['etag']
    assert_equal 'Grace', body['userName']
    patch(id, 'Stale', tag, expected: 412)
    request('DELETE', '/Users/' + id, headers: { 'HTTP_IF_MATCH' => tag }, expected: 412)
    request('DELETE', '/Users/' + id, headers: { 'HTTP_IF_MATCH' => changed['etag'] }, expected: 204)
    request('GET', '/Users/' + id, expected: 404)
  end

  def test_membership_changes_user_version
    response, u = user('Ada')
    request('POST', '/Groups', expected: 201, data: { schemas: [GROUP], displayName: 'Team', members: [{ value: u.fetch('id') }] })
    now, _ = request('GET', '/Users/' + u.fetch('id'))
    refute_equal response['etag'], now['etag']
    patch(u.fetch('id'), 'Changed', response['etag'], expected: 412)
  end

  def test_concurrent_conditional_patch
    response, u = user('Concurrent')
    if ActiveRecord::Base.connection_pool.with_connection { |db| db.adapter_name } == 'PostgreSQL'
      gate = Queue.new
      workers = %w[One Two].map do |name|
        Thread.new do
          gate.pop
          raw('PATCH', '/Users/' + u.fetch('id'), headers: { 'HTTP_IF_MATCH' => response['etag'] },
            data: { schemas: [PATCH], Operations: [{ op: 'replace', path: 'userName', value: name }] }).status
        end
      end
      2.times { gate << true }
      assert_equal [200, 412], workers.map(&:value).sort
    else
      patch(u.fetch('id'), 'One', response['etag'])
      patch(u.fetch('id'), 'Two', response['etag'], expected: 412)
    end
  end

  def test_sort_and_cursor_boundaries
    %w[Zulu alpha Bravo Delta].each { |name| user(name) }
    user('Hidden', token: 'b')
    _, result = request('GET', '/Users?sortBy=userName&sortOrder=descending&count=2')
    assert_equal %w[Zulu Delta], result.fetch('Resources').map { |r| r.fetch('userName') }
    _, result = request('POST', '/Users/.search', data: { schemas: [E::SearchRequest::SCHEMA], filter: 'userName pr', sortBy: 'userName', count: 2 })
    assert_equal %w[alpha Bravo], result.fetch('Resources').map { |r| r.fetch('userName') }
    request('GET', '/Users?sortBy=meta.version', expected: 400)
    request('GET', '/Users?sortOrder=descending', expected: 400)
    _, page = request('GET', '/Users?cursor=&count=2&attributes=id')
    token = page.fetch('nextCursor')
    assert_equal 4, page.fetch('totalResults')
    refute page.key?('startIndex')
    assert_match(/\A[A-Za-z0-9_-]+\z/, token)
    _, next_page = request('GET', "/Users?cursor=#{token}&count=2&attributes=id")
    ids = (page.fetch('Resources') + next_page.fetch('Resources')).map { |r| r.fetch('id') }
    assert_equal ids.sort, ids
    assert_equal 4, ids.uniq.size
    refute next_page.key?('nextCursor')
    request('GET', "/Users?cursor=#{token}&count=2&attributes=id", token: 'b', expected: 400)
    request('GET', "/Users?cursor=#{token}&count=1&attributes=id", expected: 400)
    request('GET', "/Groups?cursor=#{token}&count=2&attributes=id", expected: 400)
    request('GET', "/Users?cursor=#{token}&count=2&attributes=userName", expected: 400)
    tampered = token.dup; tampered[10] = token[10] == 'A' ? 'B' : 'A'
    request('GET', "/Users?cursor=#{tampered}&count=2&attributes=id", expected: 400)
    @now += 10
    _, expired = request('GET', "/Users?cursor=#{token}&count=2&attributes=id", expected: 400)
    assert_equal 'expiredCursor', expired['scimType']
    request('GET', '/Users?cursor=&startIndex=1', expected: 400)
    _, count = request('GET', '/Users?cursor=&count=0')
    assert_empty count['Resources']
    assert_equal 4, count['totalResults']
    refute count.key?('nextCursor')
    _, config = request('GET', '/ServiceProviderConfig')
    assert config.dig('etag', 'supported')
    assert config.dig('sort', 'supported')
    assert config.dig('pagination', 'cursor')
    refute config.dig('bulk', 'supported')
  end

  def bulk(operations, limit: nil, **args)
    body = { schemas: [BULK], Operations: operations }
    body[:failOnErrors] = limit if limit
    request('POST', '/Bulk', data: body, **args).last
  end

  def create_op(name, id)
    { method: 'POST', path: '/Users', bulkId: id, data: { schemas: [USER], userName: name } }
  end

  def test_bulk_forward_reference_partial_failure_and_fail_limit
    group = { method: 'POST', path: '/Groups', bulkId: 'g', data: { schemas: [GROUP], displayName: 'Team', members: [{ value: 'bulkId:u' }] } }
    result = bulk([group, create_op('Ada', 'u'), create_op('ADA', 'dup'), create_op('Grace', 'v')])
    assert_equal %w[201 201 409 201], result.fetch('Operations').map { |r| r.fetch('status') }
    group_id, user_id = result.fetch('Operations').first(2).map { |r| r.fetch('location').split('/').last }
    _, stored = request('GET', '/Groups/' + group_id)
    assert_equal [user_id], stored.fetch('members').map { |r| r.fetch('value') }
    result = bulk([create_op('Ada', 'dup'), create_op('Skipped', 'skip')], limit: 1)
    assert_equal ['409'], result.fetch('Operations').map { |r| r.fetch('status') }
    assert_equal 2, CRMable::User.count
    result = bulk([create_op('Bulk modify', 'x'), { method: 'PATCH', path: '/Users/bulkId:x', data: { schemas: [PATCH], Operations: [{ op: 'replace', path: 'active', value: false }] } }])
    assert_equal %w[201 200], result.fetch('Operations').map { |r| r.fetch('status') }
    id = result['Operations'][0]['location'].split('/').last
    refute request('GET', '/Users/' + id).last['active']
    bulk([create_op('Denied', 'deny')], token: 'read-only', expected: 403)
    bulk([create_op('A', 'same'), create_op('B', 'same')], expected: 400)
    assert_equal 3, CRMable::User.count
  end

  def test_bulk_version_checks_and_post_without_bulk_id
    response, u = user('Conditional')
    id = u.fetch('id')
    patch_data = { schemas: [PATCH], Operations: [{ op: 'replace', path: 'userName', value: 'Updated' }] }
    operations = [
      { method: 'PATCH', path: '/Users/' + id, version: response['etag'], data: patch_data },
      { method: 'PATCH', path: '/Users/' + id, version: response['etag'], data: patch_data },
      { method: 'POST', path: '/Users', data: { schemas: [USER], userName: 'No bulk ID' } }
    ]
    assert_equal %w[200 412 201], bulk(operations).fetch('Operations').map { |r| r.fetch('status') }
    assert_equal 'Updated', request('GET', '/Users/' + id).last['userName']
    assert_equal '404', bulk([operations.first], token: 'b').fetch('Operations').first['status']
    assert_equal 2, CRMable::User.count
  end

  def test_bulk_cycles_and_missing_dependencies
    ext = E::EnterpriseUserAttributes::URN
    ops = [%w[a b], %w[b a]].map do |a, b|
      { method: 'POST', path: '/Users', bulkId: a, data: { schemas: [USER, ext], userName: a, ext => { manager: { value: 'bulkId:' + b } } } }
    end
    results = bulk(ops).fetch('Operations')
    assert_equal %w[409 400], results.map { |r| r.fetch('status') }
    assert_equal 0, CRMable::User.count
    missing = { method: 'POST', path: '/Groups', bulkId: 'g', data: { schemas: [GROUP], displayName: 'G', members: [{ value: 'bulkId:absent' }] } }
    assert_equal '400', bulk([missing]).fetch('Operations').first['status']
    assert_equal 0, CRMable::Group.count
  end

  def test_cursor_post_and_group_sort_ties
    %w[Zulu alpha Bravo].each { |name| user(name) }
    payload = { schemas: [E::SearchRequest::SCHEMA], cursor: '', count: 1, filter: 'userName pr' }
    _, page = request('POST', '/Users/.search', data: payload)
    next_cursor = page.fetch('nextCursor')
    _, second = request('POST', '/Users/.search', data: payload.merge(cursor: next_cursor))
    refute_equal page['Resources'].first['id'], second['Resources'].first['id']
    keys = { tenant_key: SCOPE.tenant_key, directory_key: SCOPE.directory_key }
    CRMable::Group.insert_all!([keys.merge(scim_id: 'z', display_name: 'Same', name_key: 'same'), keys.merge(scim_id: 'a', display_name: 'SAME', name_key: 'same')])
    _, groups = request('GET', '/Groups?sortBy=displayName&sortOrder=descending')
    assert_equal %w[a z], groups.fetch('Resources').map { |row| row.fetch('id') }
  end

  def test_large_group_and_bounded_page_query_count
    keys = { tenant_key: SCOPE.tenant_key, directory_key: SCOPE.directory_key }
    n = 1000
    CRMable::User.insert_all!((1..n).map { |i| keys.merge(scim_id: "u#{i}", user_name: "User #{i}", name_key: "user #{i}", active: true) })
    CRMable::Group.insert_all!((1..11).map { |i| keys.merge(scim_id: "g#{i}", display_name: "Group #{i}", name_key: "group #{i}") })
    CRMable::Membership.insert_all!((1..11).flat_map { |g| (1..n).map { |i| keys.merge(group_id: "g#{g}", user_id: "u#{i}") } })
    _, row = request('GET', '/Groups/g1')
    assert_equal n, row.fetch('members').size
    queries = []
    subscriber = ->(*args) { sql = args.last[:sql]; queries << sql if sql&.match?(/SELECT.*scim_memberships/i) }
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      _, result = request('GET', '/Groups?count=10')
      assert_equal 10, result.fetch('Resources').size
    end
    assert_equal 1, queries.size
    request('GET', '/Groups?count=11', expected: 400)
  end
end
