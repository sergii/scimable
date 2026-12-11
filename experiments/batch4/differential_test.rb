# frozen_string_literal: true

require_relative '../scimitar/users_http_test'
require 'scimable/rack'
require 'scimable/testing/list_page'
require 'rack/mock'

class DifferentialHttpTest < Minitest::Test
  S = Scimable
  USER = S::Protocol::UserWire::USER
  PATCH = S::Protocol::GroupWire::PATCH

  def test_common_user_lifecycle_http_contract
    UsersFixture.reset!
    session = ActionDispatch::Integration::Session.new(UsersExperimentApplication)
    rows = {}
    adapter = ->(scope:, operation:, resource_id:, payload:, query:) do
      scoped = (rows[[scope.tenant_key,scope.directory_key]] ||= {})
      case operation
      when :create
        raise S::Conflict if scoped.values.any? { |row| row[:user_name].casecmp?(payload[:user_name]) }
        id = SecureRandom.uuid
        scoped[id] = payload.merge(id:id)
      when :fetch then scoped.fetch(resource_id) { raise S::NotFound }
      when :patch
        previous = scoped.fetch(resource_id) { raise S::NotFound }
        scoped[resource_id] = S::UserData.apply_patch(previous,payload)
      when :remove
        scoped.delete(resource_id) { raise S::NotFound }; true
      when :list
        result = scoped.values
        result = result.select { |row| query.matches?(row.fetch(query.attribute)) } if query.attribute
        S::ListResult.new(rows:result.slice(query.start_index-1,query.count)||[],total_results:result.size)
      end
    end
    endpoint = S::Rack::UsersEndpoint.new(authentication:S::Authentication.new(verify:->(token) {
      scope=UsersFixture::CREDENTIALS[token]
      S::AuthenticatedPrincipal.new(scope:scope,actor_ref:token) if scope
    }),authorize:->(principal:,operation:,**) { principal.actor_ref != 'fixture-read-only' || %i[list fetch].include?(operation) },adapter:adapter)
    mock = Rack::MockRequest.new(endpoint)
    left_id = right_id = nil
    compare = ->(verb,path,data=nil,token='fixture-a') do
      lpath = '/scim/v2/Users' + path.gsub(':id',left_id.to_s)
      rpath = path.gsub(':id',right_id.to_s)
      rpath = '/' if rpath.empty?
      rpath = '/' + rpath if rpath.start_with?('?')
      headers={'Authorization'=>"Bearer #{token}",'ACCEPT'=>'application/scim+json','CONTENT_TYPE'=>'application/scim+json'}
      session.public_send(verb.downcase,lpath,params:data && JSON.generate(data),headers:headers)
      a=session.response
      b=mock.request(verb,rpath,'SCRIPT_NAME'=>'/scim/v2/Users','HTTP_AUTHORIZATION'=>"Bearer #{token}",'CONTENT_TYPE'=>'application/scim+json',input:data ? JSON.generate(data) : '')
      assert_equal a.status,b.status,"#{verb} #{path}"
      if a.status==204
        assert_empty b.body
      elsif a.status < 300
        l,r=[a.body,b.body].map { |body| JSON.parse(body) }
        if a.status==201
          left_id,right_id=l.fetch('id'),r.fetch('id')
        end
        if l.key?('Resources')
          assert_equal l.fetch('totalResults'),r.fetch('totalResults')
          assert_equal l.fetch('Resources').map { |row| row.values_at('userName','active') },r.fetch('Resources').map { |row| row.values_at('userName','active') }
        else
          assert_equal l.values_at('userName','active'),r.values_at('userName','active')
        end
      else
        error_type = JSON.parse(a.body)['scimType']
        actual_type = JSON.parse(b.body)['scimType']
        error_type.nil? ? assert_nil(actual_type) : assert_equal(error_type, actual_type)
      end
    end
    compare.call('GET','',nil, 'unknown')
    compare.call('POST','',{schemas:[USER],userName:'Ada',active:true})
    compare.call('GET','/:id')
    compare.call('GET','?'+URI.encode_www_form(filter:'userName eq "ADA"'))
    compare.call('POST','',{schemas:[USER],userName:'ADA',active:true})
    compare.call('GET','/:id',nil,'fixture-b')
    compare.call('PATCH','/:id',{schemas:[PATCH],Operations:[{op:'replace',path:'active',value:false}]})
    compare.call('PATCH','/:id',{schemas:[PATCH],Operations:[{op:'replace',path:'active',value:true}]})
    compare.call('DELETE','/:id')
    compare.call('GET','/:id')
  end
end
