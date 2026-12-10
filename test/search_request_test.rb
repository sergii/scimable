# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class SearchRequestTest < Minitest::Test
  Wire = Scimable::Protocol::SearchRequest
  Error = Scimable::Protocol::WireError

  def test_normalizes_standard_search_document
    assert_equal({ "attributes" => "userName,name.givenName", "filter" => 'userName eq "a"', "startIndex" => "2", "count" => "0" },
      Wire.normalize("schemas" => [Wire::SCHEMA], "attributes" => %w[userName name.givenName], "filter" => 'userName eq "a"', "startIndex" => 2, "count" => 0))
    assert_equal({}, Wire.normalize("schemas" => [Wire::SCHEMA]))
  end

  def test_rejects_invalid_shapes_and_conflicting_options
    [nil, [], {}, { "schemas" => [] }, { "schemas" => [Wire::SCHEMA], "sortBy" => "id" },
      { "schemas" => [Wire::SCHEMA], "tenant_key" => "b" }].each { |body| assert_raises(Error) { Wire.normalize(body) } }
    [{ "attributes" => "id" }, { "attributes" => [] }, { "attributes" => ["id,active"] },
      { "attributes" => [nil] }, { "attributes" => ["id"], "excludedAttributes" => ["active"] },
      { "count" => "2" }, { "count" => 1.5 }, { "count" => 1_000_000_000 }, { "filter" => [] }].each do |attrs|
      assert_raises(Error) { Wire.normalize({ "schemas" => [Wire::SCHEMA] }.merge(attrs)) }
    end
  end
end
