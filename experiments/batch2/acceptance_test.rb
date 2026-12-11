# frozen_string_literal: true
require 'minitest/autorun'
require 'scimable/protocol'
require 'scimable/rails'
require 'rack/mock'
require 'scimable/protocol/arel_compiler'

class Batch2AcceptanceTest < Minitest::Test
  P=Scimable::Protocol
  CORE=P::UserWire::USER
  EXT=P::EnterpriseUserAttributes::URN
  def setup
    @registry=P::BuiltInSchemas.registry(users:{external_ids:true,profile_attributes:true,enterprise_attributes:true,groups_path:nil},groups:{external_ids:true})
    @compiler=P::Filter::Compiler.new(registry:@registry,resource_type:'User')
    @engine=P::Patch::Application.new(registry:@registry,resource_type:'User')
    @row={'schemas'=>[CORE,EXT],'id'=>'u1','userName'=>'Straße','active'=>true,'externalId'=>'Exact','name'=>{'givenName'=>'Ada','familyName'=>'Lovelace'},'emails'=>[{'value'=>'a@work.invalid','type'=>'work','primary'=>true},{'value'=>'a@home.invalid','type'=>'home','primary'=>false}],EXT=>{'department'=>'Engineering'}}
  end
  def wire(*ops) = JSON.generate('schemas'=>[P::Patch::SCHEMA],'Operations'=>ops)
  def op(verb,path,value=nil)
    x={'op'=>verb,'path'=>path}; x['value']=value unless verb=='remove'; x
  end
  def apply(*ops, row:@row, engine:@engine) = engine.apply(raw:wire(*ops),snapshot:row)
  def error(type,&block)
    e=assert_raises(P::WireError,&block); assert_equal type,e.scim_type
  end
  def test_ac01_registry_and_ac03_resolution
    assert_equal %w[User Group],@registry.resource_types.keys
    assert_equal [CORE,EXT,P::GroupWire::GROUP],@registry.schemas.keys
    assert_equal %w[name givenName],@registry.resolve_attribute(resource_type:'User',path:'NAME.GIVENNAME').segments
    assert_equal EXT,@registry.resolve_attribute(resource_type:'User',path:EXT.upcase+':DEPARTMENT').schema_id
    assert_equal 'id',@registry.resolve_attribute(resource_type:'User',path:'ID').attribute[:name]
    assert_raises(ArgumentError){ @registry.resolve_attribute(resource_type:'Group',path:'userName') }
    assert_raises(FrozenError){ @registry.schemas.fetch(CORE).fetch(:attributes).clear }
  end
  def test_ac02_custom_schema_extension_and_resource
    id='urn:example:2.0:Device'; ext='urn:example:extension:2.0:Device'
    schema=P::SchemaDefinition.define(id:id,name:'Device'){|s|s.attribute('serial',required:true,case_exact:true);s.attribute('size',type:'integer')}
    extension=P::SchemaDefinition.define(id:ext,name:'Asset'){|s|s.attribute('owner');s.attribute('secret',mutability:'writeOnly',returned:'never')}
    resource=P::ResourceTypeDefinition.define(id:'Device',schema:id,endpoint:'/Devices',extensions:[{schema:ext,required:false}])
    r=P::SchemaRegistry.new(schemas:[schema,extension],resource_types:[resource])
    assert_equal '/Devices',r.resource_type_documents(root:'/scim').fetch('Device')[:endpoint]
    assert_equal ext,r.resolve_attribute(resource_type:'Device',path:ext+':owner').schema_id
    compiler=P::Filter::Compiler.new(registry:r,resource_type:'Device')
    assert compiler.compile('size ge 10').match?({'size'=>11})
    error('invalidFilter'){compiler.compile(ext+':secret pr')}
    engine=P::Patch::Application.new(registry:r,resource_type:'Device')
    result=apply(op('add',ext+':owner','Ada'),row:{'schemas'=>[id],'id'=>'d1','serial'=>'ABC'},engine:engine)
    assert_equal [id,ext],result.snapshot['schemas']
    assert_equal 'Ada',result.snapshot.dig(ext,'owner')
    assert_raises(ArgumentError){P::SchemaRegistry.new(schemas:[schema,extension],resource_types:[resource,resource])}
    assert_raises(ArgumentError){P::SchemaRegistry.new(schemas:[schema],resource_types:[resource])}
  end
  def test_ac04_types_required_and_mutability
    samples={'string'=>'x','boolean'=>false,'integer'=>2**60,'decimal'=>1.25,'dateTime'=>'2026-01-01T00:00:00Z','reference'=>'/Users/u1','binary'=>'YQ=='}
    samples.each{|type,v| assert_equal v,P::ValueValidator.validate!(descriptor:{type:type,required:true},value:v); error('invalidValue'){P::ValueValidator.validate!(descriptor:{type:type,required:true},value:nil)}}
    {'boolean'=>'false','integer'=>1.0,'decimal'=>'1.0','dateTime'=>'2026-02-31T12:00:00Z','reference'=>'bad%xx','binary'=>'%%%','string'=>1}.each{|type,v|error('invalidValue'){P::ValueValidator.validate!(descriptor:{type:type},value:v)}}
    error('mutability'){apply(op('remove','id'))};error('mutability'){apply(op('remove','userName'))}
  end
  def test_ac05_discovery_on_real_rack_mount
    scope=Scimable::Scope.new(tenant_key:'a',directory_key:'one')
    auth=Scimable::Authentication.new(verify:->(token){Scimable::AuthenticatedPrincipal.new(scope:scope,actor_ref:token) if token=='a'})
    # Discovery only: resource adapters must not be called.
    adapter=->(**){raise 'Unexpected adapter call'}; policy=->(**){true}
    users=Scimable::Rails::UsersEndpoint.new(authentication:auth,authorize:policy,adapter:adapter,external_ids:true,profile_attributes:true,enterprise_attributes:true)
    groups=Scimable::Rails::GroupsEndpoint.new(authentication:auth,authorize:policy,adapter:adapter,external_ids:true)
    discovery=Scimable::Rails::DiscoveryEndpoint.new(authentication:auth,authorize:policy,users:users,groups:groups)
    req=Rack::MockRequest.new(discovery)
    headers={'HTTP_AUTHORIZATION'=>'Bearer a','SCRIPT_NAME'=>'/scim'}
    types=JSON.parse(req.get('/ResourceTypes',headers).body)
    assert_equal %w[User Group],types.fetch('Resources').map{|x|x.fetch('id')}
    schemas=JSON.parse(req.get('/Schemas',headers).body)
    assert_equal [CORE,EXT,P::GroupWire::GROUP],schemas.fetch('Resources').map{|x|x.fetch('id')}
    config=JSON.parse(req.get('/ServiceProviderConfig',headers).body)
    %w[patch filter bulk sort etag changePassword].each{|x|assert_equal false,config.dig(x,'supported')}
    assert_equal 401,req.get('/Schemas').status
  end
  def test_ac06_ac07_filter_operators_and_same_element
    positives=['userName eq "STRASSE"','userName ne "other"','userName co "rass"','userName sw "STR"','userName ew "SSE"','userName gt "a"','userName ge "strasse"','userName lt "z"','userName le "strasse"','active pr','active eq true','name.givenName eq "ada"','emails[type eq "work" and primary eq true]','emails.type eq "work" and emails.primary eq false','not(active eq false)','title eq null','(active eq true or active eq false) and userName pr',EXT.upcase+':department eq "engineering"']
    positives.each{|f|assert @compiler.compile(f).match?(@row),f}
    ['externalId eq "exact"','emails[type eq "work" and primary eq false]','active eq false','title pr','title ne null','not(userName pr)'].each{|f|refute @compiler.compile(f).match?(@row),f}
    ['active co "x"','active eq "true"','missing pr','emails[unknown pr]','userName eq','userName eq "x" trailing','x'*2049,('('*17)+'active pr'+(')'*17)].each{|f|error('invalidFilter'){@compiler.compile(f)}}
  end
  def test_ac09_ac10_ac11_patch_sequence_atomicity_and_filtered_mutations
    original=Marshal.load(Marshal.dump(@row))
    result=apply(op('replace','active',false),op('replace','name.givenName','Grace'),op('replace','emails[type eq "home"].primary',true),op('replace','emails[type eq "work"]',{'value'=>'other','type'=>'work'}),op('add','emails',[{'value'=>'x','type'=>'other'}]),op('remove','emails[type eq "other"]'))
    assert result.changed; assert_equal false,result.snapshot['active']; assert_equal 'Grace',result.snapshot.dig('name','givenName');assert_equal 'Lovelace',result.snapshot.dig('name','familyName');assert_equal 'other',result.snapshot['emails'].first['value'];assert_equal true,result.snapshot['emails'].last['primary'];assert_equal original,@row
    assert_raises(FrozenError){result.snapshot['emails'].clear}
    error('mutability'){apply(op('replace','active',false),op('remove','id'))}; assert_equal original,@row
    error('noTarget'){apply(op('replace','emails[type eq "missing"].value','x'))}
    error('invalidSyntax'){@engine.prepare(raw:'{"schemas":[],"schemas":[],"Operations":[]}')}
    prepared=@engine.prepare(raw:wire(op('replace','userName','New')))
    assert prepared.changeset.operations.frozen?;assert prepared.changeset.operations.first.value.frozen?
  end
  def test_whole_extension_and_schema_transitions
    result=apply(op('remove',EXT)); refute result.snapshot.key?(EXT);assert_equal [CORE],result.snapshot['schemas']
    result=apply(op('add',EXT,{'department'=>'Research'}),row:result.snapshot);assert_equal [CORE,EXT],result.snapshot['schemas'];assert_equal 'Research',result.snapshot.dig(EXT,'department')
    result=apply(op('replace',EXT,{'department'=>'New'}),row:result.snapshot);assert_equal 'New',result.snapshot.dig(EXT,'department')
    result=apply({'op'=>'add','value'=>{EXT.upcase=>{'department'=>'Newer'},'title'=>'Engineer'}},row:result.snapshot);assert_equal 'Newer',result.snapshot.dig(EXT,'department');assert_equal 'Engineer',result.snapshot['title']
    error('mutability'){apply(op('replace','schemas',[EXT]))}
  end
  def test_whole_extension_required_and_protected_attributes
    core = 'urn:example:2.0:Device'
    extension = 'urn:example:extension:2.0:Device'
    schema = P::SchemaDefinition.define(id: core, name: 'Device') { |s| s.attribute('serial', required: true) }
    ext = P::SchemaDefinition.define(id: extension, name: 'Extension') do |s|
      s.attribute('label', required: true)
      s.attribute('locked', mutability: 'immutable')
      s.attribute('serverValue', mutability: 'readOnly')
    end
    descriptor = P::ResourceTypeDefinition.define(id: 'Device', schema: core, endpoint: '/Devices', extensions: [{schema: extension}])
    registry = P::SchemaRegistry.new(schemas: [schema, ext], resource_types: [descriptor])
    engine = P::Patch::Application.new(registry: registry, resource_type: 'Device')
    row = {'id'=>'d1', 'schemas'=>[core], 'serial'=>'a'}
    result = apply(op('add', extension.upcase, {'schemas'=>[extension], 'label'=>'New', 'locked'=>'v1'}), row: row, engine: engine)
    assert_equal [core, extension], result.snapshot['schemas']
    assert_equal({'label'=>'New','locked'=>'v1'}, result.snapshot[extension])
    error('mutability') { apply(op('remove', extension), row: result.snapshot, engine: engine) }
    error('mutability') { apply(op('replace', extension, {'locked'=>'v2'}), row: result.snapshot, engine: engine) }
    error('mutability') { apply(op('add', extension, {'label'=>'New','serverValue'=>'forbidden'}), row: row, engine: engine) }
    error('invalidValue') { apply(op('add', extension, {'locked'=>'v1'}), row: row, engine: engine) }
    error('invalidValue') { apply(op('add', extension, {'schemas'=>[core],'label'=>'New'}), row: row, engine: engine) }
    assert_equal({'id'=>'d1','schemas'=>[core],'serial'=>'a'}, row)
    assert_raises(ArgumentError) { P::ResourceTypeDefinition.define(id:'Device',schema:core,endpoint:'/Devices?x=1') }
    assert_raises(ArgumentError) { P::ResourceTypeDefinition.define(id:'Device',schema:core,endpoint:'/Devices',extensions:[{schema:extension},{schema:extension.upcase}]) }
  end
  def test_whole_extension_http_and_transaction_rollback
    scope = Scimable::Scope.new(tenant_key: 'a', directory_key: 'one')
    auth = Scimable::Authentication.new(verify: ->(token) { Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if token == 'a' })
    row = {'schemas'=>[CORE], 'id'=>'u1', 'userName'=>'Ada', 'active'=>true}
    transaction = ->(**context, &work) do
      assert_same scope, context.fetch(:scope)
      before = Marshal.load(Marshal.dump(row))
      begin
        work.call
      rescue Exception
        row = before
        raise
      end
    end
    patch_adapter = ->(**args) do
      assert_same scope, args.fetch(:scope)
      assert_equal 'u1', args.fetch(:resource_id)
      mutation = args.fetch(:payload).fetch(:mutation)
      row = mutation.apply(snapshot: row).snapshot
      Scimable::UserData.from_wire(row)
    end
    legacy = ->(**) { raise 'Unexpected legacy adapter invocation' }
    app = Scimable::Rack::Application.new(authentication: auth, authorize_discovery: ->(**){true}, users: {
      authorize: ->(**){true}, adapter: legacy, patch_adapter: patch_adapter,
      unit_of_work: transaction, enterprise_attributes: true
    })
    request = Rack::MockRequest.new(app)
    headers = {'SCRIPT_NAME'=>'/scim', 'HTTP_AUTHORIZATION'=>'Bearer a', 'CONTENT_TYPE'=>'application/scim+json'}
    res = request.patch('/Users/u1', headers.merge(input: wire(op('add',EXT,{'schemas'=>[EXT],'department'=>'Engineering'}))))
    assert_equal 200, res.status, res.body
    assert_equal 'Engineering', JSON.parse(res.body).dig(EXT,'department')
    assert_equal [CORE,EXT], row.fetch('schemas')
    res = request.patch('/Users/u1', headers.merge(input: wire(op('remove',EXT),op('remove','id'))))
    assert_equal 400, res.status, res.body
    assert_equal 'mutability', JSON.parse(res.body).fetch('scimType')
    assert_equal 'Engineering', row.dig(EXT,'department')
    res = request.patch('/Users/u1', headers.merge(input: wire(op('remove',EXT))))
    assert_equal 200, res.status, res.body
    assert_equal [CORE], JSON.parse(res.body).fetch('schemas')
    refute row.key?(EXT)
  end
  def test_ac08_real_database_arel_differential
    pg_url=ENV['SCIMABLE_BATCH2_PG_URL']
    dialect=pg_url ? :postgresql : :sqlite
    ActiveRecord::Base.establish_connection(pg_url || {adapter:'sqlite3',database:':memory:'})
    db=ActiveRecord::Base.connection
    if pg_url
      raise 'Disposable PostgreSQL database required' unless db.select_value('SELECT current_database()') == 'scim_batch2_local'
      raise 'Empty PostgreSQL fixture database required' if db.table_exists?(:users) || db.table_exists?(:emails)
    end
    fixture_owned=true
    db.create_table(:users,id:false){|t|t.string :scope;t.string :id;t.string :name_key;t.boolean :active}
    db.create_table(:emails,id:false){|t|t.string :scope;t.string :user_id;t.string :type_key;t.string :value_key;t.boolean :primary}
    rows=[@row,{'id'=>'u2','userName'=>'Ada','active'=>false,'emails'=>[{'type'=>'work','value'=>'x','primary'=>false}]},{'id'=>'u3','userName'=>'100%_literal','active'=>true,'emails'=>[]}]
    users=Arel::Table.new(:users); emails=Arel::Table.new(:emails)
    rows.each do |row|
      db.execute(Arel::InsertManager.new(users).insert({users[:scope]=>'a',users[:id]=>row['id'],users[:name_key]=>row['userName'].downcase(:fold),users[:active]=>row['active']}.to_a).to_sql)
      row.fetch('emails',[]).each{|e|db.execute(Arel::InsertManager.new(emails).insert({emails[:scope]=>'a',emails[:user_id]=>row['id'],emails[:type_key]=>e['type'],emails[:value_key]=>e['value'],emails[:primary]=>e['primary']}.to_a).to_sql)}
    end
    db.execute(Arel::InsertManager.new(emails).insert({emails[:scope]=>'b',emails[:user_id]=>'u3',emails[:type_key]=>'work',emails[:value_key]=>'x',emails[:primary]=>true}.to_a).to_sql)
    collection=P::Filter::ArelCompiler::Collection.new(emails,{scope: :scope,user_id: :id},{['type']=>emails[:type_key],['value']=>emails[:value_key],['primary']=>emails[:primary]})
    arel=P::Filter::ArelCompiler.new(table:users,columns:{['id']=>users[:id],['userName']=>users[:name_key],['active']=>users[:active]},collections:{['emails']=>collection},dialect:dialect)
    filters=%w[eq ne co sw ew gt ge lt le].product(['strasse','%_','a']).map{|operator,v|"userName #{operator} #{JSON.generate(v)}"}
    filters+=['active eq false','active pr','active eq null','emails pr','emails.type eq "work"','emails[type eq "work" and primary eq true]','emails[type eq "work" and primary eq false]','emails.type eq null','not(emails[type eq "work"])','id eq "u1"','id eq "U1"','userName eq "x\\" OR TRUE --"']
    filters.each do |f|
      plan=@compiler.compile(f); expected=rows.select{|row|plan.match?(row)}.map{|row|row['id']}.sort
      query=users.project(users[:id]).where(users[:scope].eq('a')).where(arel.compile(plan)).order(users[:id])
      assert_equal expected,db.select_values(query.to_sql),f
    end
    error('invalidFilter'){arel.compile(@compiler.compile('name.givenName pr'))}
  ensure
    if pg_url && fixture_owned && db
      db.drop_table(:emails,if_exists:true)
      db.drop_table(:users,if_exists:true)
    end
    ActiveRecord::Base.connection_pool.disconnect! if ActiveRecord::Base.connected?
  end
end
