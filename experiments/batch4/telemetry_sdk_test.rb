# frozen_string_literal: true

require 'minitest/autorun'
gem 'opentelemetry-api', '1.11.1'
gem 'opentelemetry-common', '0.25.2'
gem 'opentelemetry-registry', '0.6.3'
gem 'opentelemetry-semantic_conventions', '1.44.0'
gem 'opentelemetry-sdk', '1.10.0'
require 'opentelemetry/sdk'
require 'scimable/enterprise'

class TelemetrySDKTest < Minitest::Test
  def setup
    @exporter = OpenTelemetry::SDK::Trace::Export::InMemorySpanExporter.new
    @provider = OpenTelemetry::SDK::Trace::TracerProvider.new
    @provider.add_span_processor(OpenTelemetry::SDK::Trace::Export::SimpleSpanProcessor.new(@exporter))
    @tracer = @provider.tracer('scimable-acceptance')
    @env = { 'HTTP_AUTHORIZATION' => 'Bearer private-token', 'PATH_INFO' => '/Users/private-id',
      'rack.input' => 'private-body', 'QUERY_STRING' => 'filter=private-name' }
  end

  def teardown
    @provider.shutdown
  end

  def assert_span(status)
    span, *others = @exporter.finished_spans
    assert_empty others
    refute_nil span
    assert_equal 'scimable.request', span.name
    assert_equal({ 'http.response.status_code' => status }, span.attributes)
    assert_empty span.events || []
    assert_operator span.end_timestamp, :>=, span.start_timestamp
    refute_match(/private-(token|id|body|name|exception)/, span.inspect)
  end

  def test_real_exporter_preserves_response_and_minimizes_attributes
    response = [429, { 'content-type' => 'application/scim+json' }, ['private-body']]
    app = Scimable::Enterprise::Telemetry.new(->(env) { assert_same @env, env; response }, tracer: @tracer)
    assert_same response, app.call(@env)
    assert_span(429)
  end

  def test_real_exporter_finishes_span_on_exception
    failure = RuntimeError.new('private-exception')
    app = Scimable::Enterprise::Telemetry.new(->(_) { raise failure }, tracer: @tracer)
    assert_same failure, assert_raises(RuntimeError) { app.call(@env) }
    assert_span(500)
  end
end
