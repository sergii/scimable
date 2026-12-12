# frozen_string_literal: true

require 'minitest/autorun'
require 'scimable/enterprise'
require 'scimable/rack'
require 'rack/mock'
require 'sqlite3'

class EnterpriseAcceptanceTest < Minitest::Test
  S = Scimable
  E = S::Enterprise
  USER = S::Protocol::UserWire::USER
  PATCH = S::Protocol::GroupWire::PATCH
  NOW = 10_000
  KEY = 'x' * 32
  RSA = OpenSSL::PKey::RSA.generate(2048)

  def setup
    @a = S::Scope.new(tenant_key: 'a', directory_key: 'one')
    @b = S::Scope.new(tenant_key: 'a', directory_key: 'two')
    @profiles = E::DirectoryProfiles.new([[@a, :entra_id], [@b, :strict_rfc]])
    @now = NOW
  end

  def b64(value) = [value].pack('m0').tr('+/','-_').delete_suffix('=').delete_suffix('=')
  def jwk(key = RSA, kid = 'k1')
    { 'kid' => kid, 'kty' => 'RSA', 'alg' => 'RS256', 'use' => 'sig', 'n' => b64(key.n.to_s(2)), 'e' => b64(key.e.to_s(2)) }
  end
  def claims
    { 'iss' => 'https://issuer.invalid', 'aud' => 'scim', 'sub' => 'subject', 'client_id' => 'client', 'jti' => 'token-id', 'iat' => NOW-10, 'exp' => NOW+10 }
  end
  def jwt(payload = claims, header: { 'alg' => 'RS256', 'typ' => 'at+jwt', 'kid' => 'k1' }, key: RSA)
    text = [header, payload].map { |v| b64(v.is_a?(String) ? v : JSON.generate(v)) }.join('.')
    text + '.' + b64(key.sign('SHA256',text))
  end
  def verifier
    @keys ||= E::JwtAccess::Jwks.new({'keys'=>[jwk]}, valid_until: NOW+20)
    E::JwtAccess.new(issuer: claims['iss'], audience: 'scim', profiles: @profiles, jwks: -> { @keys }, clock: -> { @now }, bind: ->(issuer:, client_id:, subject:, token_id:) {
      E::JwtAccess::Binding.new(@a, 'client-ref') if [issuer,client_id,subject,token_id] == [claims['iss'],'client','subject','token-id']
    })
  end

  def test_opaque_rotation_expiry_revocation_and_scope
    records = {}
    auth = E::OpaqueCredentials.new(key: KEY, profiles: @profiles, lookup: ->(fp) { records[fp] }, clock: -> { @now })
    old, fresh = ['old-', 'new-'].map { |p| p + 'x'*40 }
    record = ->(revoked = nil) { E::OpaqueCredentials::Record.new(scope: @a, actor_ref: 'client', not_before: NOW-1, expires_at: NOW+10, revoked_at: revoked) }
    records[auth.fingerprint(old)] = record.call
    records[auth.fingerprint(fresh)] = record.call
    assert_equal :entra_id, auth.call(old).compatibility_profile
    assert_equal :entra_id, auth.call(fresh).compatibility_profile
    records[auth.fingerprint(old)] = record.call(NOW)
    assert_raises(S::Unauthorized) { auth.call(old) }
    assert_equal 'client', auth.call(fresh).actor_ref
    assert_raises(S::Unauthorized) { auth.call('bad') }
    @now += 10
    assert_raises(S::Unauthorized) { auth.call(fresh) }
    refute_includes records.inspect, fresh
    assert_raises(ArgumentError) { E::DirectoryProfiles.new([[@a,:okta],[@a,:entra_id]]) }
  end

  def test_signed_jwt_and_rotation
    verify = verifier
    assert_equal :entra_id, verify.call(jwt).compatibility_profile
    assert_equal 'one', verify.call(jwt(claims.merge('scope'=>'b','profile'=>'okta'))).scope.directory_key
    assert_equal :entra_id, verify.call(jwt(claims.merge('aud'=>['other','scim']))).compatibility_profile
    second = OpenSSL::PKey::RSA.generate(2048)
    @keys = E::JwtAccess::Jwks.new({'keys'=>[jwk(second,'k2')]},valid_until:NOW+20)
    assert_raises(S::Unauthorized) { verify.call(jwt) }
    rotated = jwt(header: {'alg'=>'RS256','typ'=>'at+jwt','kid'=>'k2'},key:second)
    assert_equal 'client-ref', verify.call(rotated).actor_ref
    @keys = E::JwtAccess::Jwks.new({'keys'=>[jwk(second,'k2')]},valid_until:NOW+5)
    @now = NOW+5
    assert_raises(S::Unauthorized) { verify.call(rotated) }
  end

  def test_jwt_rejects_confused_or_invalid_claims_before_binding
    verify = verifier
    [{'iss'=>'wrong'},{'aud'=>'other'},{'exp'=>NOW},{'iat'=>NOW+1},{'nbf'=>NOW+1},{'sub'=>'client'}, {'client_id'=>'subject'}, {'jti'=>''}, {'exp'=>NOW+4000}, {'iat'=>'9999'}].each do |change|
      assert_raises(S::Unauthorized,change.inspect) { verify.call(jwt(claims.merge(change))) }
    end
    %w[iss aud sub client_id jti iat exp].each { |field| assert_raises(S::Unauthorized) { verify.call(jwt(claims.except(field))) } }
    [{'alg'=>'none'},{'alg'=>'HS256'},{'typ'=>'JWT'},{'kid'=>'unknown'},{'jku'=>'https://untrusted.invalid'},{'crit'=>['x']}].each do |change|
      assert_raises(S::Unauthorized) { verify.call(jwt(header: {'alg'=>'RS256','typ'=>'at+jwt','kid'=>'k1'}.merge(change))) }
    end
    assert_raises(S::Unauthorized) { verify.call(jwt(claims.to_json.sub('{','{"iss":"duplicate",'))) }
    assert_raises(S::Unauthorized) { verify.call(jwt(header:'{"alg":"RS256","alg":"RS256","typ":"at+jwt","kid":"k1"}')) }
    assert_raises(S::Unauthorized) { verify.call(jwt(key: OpenSSL::PKey::RSA.generate(2048))) }
    assert_raises(ArgumentError) { E::JwtAccess::Jwks.new({'keys'=>[jwk,jwk]},valid_until:NOW+10) }
    assert_raises(ArgumentError) { E::JwtAccess::Jwks.new({'keys'=>[jwk.merge('d'=>'x')]},valid_until:NOW+10) }
  end

  def test_fuzz_tokens_fail_closed
    verify = verifier
    rng = Random.new(7644)
    300.times do
      parts = Array.new(3) { Array.new(rng.rand(1..80)) { ('a'..'z').to_a[rng.rand(26)] }.join }
      assert_raises(S::Unauthorized) { verify.call(parts.join('.')) }
    end
    assert_raises(S::Unauthorized) { verify.call('a'*8193) }
  end

  def test_budget_concurrent_limit_scope_and_reset
    budget = E::Budget.new(limit: 3, window: 10, max_keys: 2, clock: -> { @now })
    assert_equal 3, 20.times.map { Thread.new { budget.consume(scope:@a) } }.map(&:value).count(true)
    assert budget.consume(scope:@b)
    refute budget.consume(scope:S::Scope.new(tenant_key:'b',directory_key:'one'))
    @now += 10
    assert budget.consume(scope:@a)
    assert budget.consume(scope:S::Scope.new(tenant_key:'b',directory_key:'one'))
    guard = E::DeprovisionGuard.new(budget:E::Budget.new(limit:1,window:10))
    assert guard.call(scope:@a,operation: :deactivate)
    assert_raises(S::Forbidden) { guard.call(scope:@a,operation: :remove) }
    assert guard.call(scope:@b,operation: :remove)
  end

  def test_budget_matches_bounded_reference
    budget = E::Budget.new(limit: 2, window: 5, clock: -> { @now })
    rng = Random.new(42)
    expected = {}
    500.times do
      @now += rng.rand(0..3)
      scope = rng.rand(2).zero? ? @a : @b
      key = scope.directory_key
      start, count = expected.fetch(key, [@now, 0])
      start, count = @now, 0 if @now >= start + 5
      allowed = count < 2
      expected[key] = [start, allowed ? count + 1 : count]
      assert_equal allowed, budget.consume(scope: scope)
    end
  end

  def test_network_and_rate_limit_rack
    app = ->(_) { [200,{},[]] }
    allow = E::NetworkAllowlist.new(app,cidrs:['192.0.2.0/24','2001:db8::/32'])
    assert_equal 200, allow.call({'REMOTE_ADDR'=>'192.0.2.3'})[0]
    assert_equal 200, allow.call({'REMOTE_ADDR'=>'2001:db8::1'})[0]
    assert_equal 403, allow.call({'REMOTE_ADDR'=>'198.51.100.1','HTTP_X_FORWARDED_FOR'=>'192.0.2.3'})[0]
    assert_equal 403, allow.call({'REMOTE_ADDR'=>'192.0.2.3/24'})[0]
    assert_equal 403, allow.call({})[0]
    principal = @profiles.principal(scope:@a,actor_ref:'client')
    limiter = E::RateLimitedAuthentication.new(verify:->(_) { principal },budget:E::Budget.new(limit:1,window:60))
    users = S::Rack::UsersEndpoint.new(authentication:S::Authentication.new(verify:limiter), authorize:->(**){true}, adapter:->(**){ {id:'u',user_name:'U',active:true} })
    req = Rack::MockRequest.new(users)
    assert_equal 200, req.get('/u','HTTP_AUTHORIZATION'=>'Bearer token').status
    assert_equal 429, req.get('/u','HTTP_AUTHORIZATION'=>'Bearer token').status
  end

  def test_versioned_profile_fixtures_and_spoofed_headers
    fixture = JSON.parse(File.read(File.join(__dir__,'provider-fixtures.json')))
    assert_equal 1, fixture['version']
    fixture['cases'].each do |row|
      principal = E::DirectoryProfiles.new([[@a,row['profile'].to_sym]]).principal(scope:@a,actor_ref:'client')
      called = false
      endpoint = S::Rack::UsersEndpoint.new(authentication:S::Authentication.new(verify:->(_){principal}),authorize:->(**){true},adapter:->(**){ called=true; {id:'u',user_name:'U',active:false} })
      resp = Rack::MockRequest.new(endpoint).patch('/u','HTTP_AUTHORIZATION'=>'Bearer token','HTTP_USER_AGENT'=>'Azure Okta spoof','HTTP_X_PROVIDER'=>'entra_id','CONTENT_TYPE'=>'application/scim+json',input:JSON.generate(schemas:[PATCH],Operations:[{op:'replace',path:'active',value:row['value']}]))
      assert_equal(row['legacy_accept'] ? 200 : 400,resp.status,row.inspect)
      assert_equal row['legacy_accept'],called
    end
  end

  def test_journal_transaction_same_connection_and_failure_rollback
    db = SQLite3::Database.new(':memory:')
    db.execute_batch('CREATE TABLE users(id TEXT PRIMARY KEY, label TEXT); CREATE TABLE audit(id TEXT PRIMARY KEY, event TEXT); CREATE TABLE outbox(id TEXT PRIMARY KEY, event TEXT);')
    scope = @a
    principal = @profiles.principal(scope:scope,actor_ref:'secret-actor')
    fail_outbox = false
    writer = ->(table,event) do
      raise 'not in transaction' unless db.transaction_active?
      db.execute("INSERT INTO #{table} VALUES (?,?)", [event.event_id,JSON.generate(event.to_h)])
      true
    end
    journal = E::MutationJournal.new(key: KEY,audit:->(e){writer.call('audit',e)},outbox:->(e){fail_outbox ? false : writer.call('outbox',e)})
    owner = ->(**,&block) do
      response=nil
      db.transaction {response=block.call}
      response
    end
    endpoint = S::Rack::UsersEndpoint.new(authentication:S::Authentication.new(verify:->(_){principal}),authorize:->(**){true},unit_of_work:owner,mutation_journal:journal,adapter:->(payload:,**){ id=SecureRandom.uuid;db.execute('INSERT INTO users VALUES (?,?)',[id,payload.fetch(:user_name)]);{id:id,user_name:payload.fetch(:user_name),active:true} })
    request = -> {Rack::MockRequest.new(endpoint).post('/','HTTP_AUTHORIZATION'=>'Bearer token','CONTENT_TYPE'=>'application/scim+json',input:JSON.generate(schemas:[USER],userName:'sensitive-name'))}
    assert_equal 201,request.call.status
    assert_equal 1,db.get_first_value('SELECT count(*) FROM users')
    event = db.get_first_value('SELECT event FROM audit')
    refute_includes event,'sensitive-name'
    refute_includes event,'secret-actor'
    assert_equal db.get_first_value('SELECT id FROM audit'),db.get_first_value('SELECT id FROM outbox')
    fail_outbox=true
    assert_equal 500,request.call.status
    %w[users audit outbox].each { |table| assert_equal 1,db.get_first_value("SELECT count(*) FROM #{table}") }
    assert_raises(ArgumentError) { S::Rack::UsersEndpoint.new(authentication:S::Authentication.new(verify:->(_){principal}),authorize:->(**){true},adapter:->(**){},mutation_journal:journal) }
  ensure
    db&.close
  end

  def test_telemetry_only_status_and_does_not_change_response
    values = []
    span = Object.new
    span.define_singleton_method(:set_attribute) { |k,v| values << [k,v] }
    span.define_singleton_method(:finish) { values << :finished }
    tracer = Object.new
    tracer.define_singleton_method(:start_span) { |name| values << name;span }
    response = [200,{},['sensitive']]
    app = E::Telemetry.new(->(_){response},tracer:tracer)
    assert_same response,app.call({'HTTP_AUTHORIZATION'=>'secret'})
    assert_equal ['scimable.request',['http.response.status_code',200],:finished],values
    tracer.define_singleton_method(:start_span) { |_| raise 'exporter failure' }
    assert_same response,app.call({})
  end
end
