# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class WireFuzzTest < Minitest::Test
  Group = Scimable::Protocol::GroupWire
  User = Scimable::Protocol::UserWire
  Error = Scimable::Protocol::WireError
  SEED = 20261210

  def test_escaped_unpaired_surrogates_are_rejected_before_dispatch
    %w[D800 DBFF DC00 DFFF].each do |code|
      escape = "\\u#{code}"
      ["{\"#{escape}\":1}", "{\"nested\":[{\"value\":\"#{escape}\"}]}",
       "{\"schemas\":[\"#{Group::PATCH}\"],\"Operations\":[{\"op\":\"replace\",\"path\":\"#{escape}\",\"value\":\"x\"}]}"].each do |raw|
        error = assert_raises(Error) { Group.decode(raw) }
        assert_equal "invalidSyntax", error.scim_type
      end
    end
  end

  def test_invalid_surrogates_in_embedded_filter_literals
    %w[D800 DBFF DC00 DFFF].each do |code|
      literal = %Q("\\u#{code}")
      [[Group, "displayName"], [User, "userName"]].each do |wire, field|
        error = assert_raises(Error) { wire.list_query({ "filter" => "#{field} eq #{literal}" }) }
        assert_equal "invalidFilter", error.scim_type
      end
      error = assert_raises(Error) do
        Group.patch({ "schemas" => [Group::PATCH], "Operations" => [{ "op" => "remove", "path" => "members[value eq #{literal}]" }] })
      end
      assert_equal "invalidPath", error.scim_type
      error = assert_raises(Error) do
        User.patch({ "schemas" => [User::PATCH], "Operations" => [{ "op" => "replace", "path" => "emails[type eq #{literal}].value", "value" => "new" }] }, profile_attributes: true)
      end
      assert_equal "invalidPath", error.scim_type
    end
  end

  def test_unicode_scalar_boundaries_round_trip
    random = Random.new(SEED)
    points = [0, 0x7f, 0x80, 0xd7ff, 0xe000, 0xffff, 0x10000, 0x10ffff]
    500.times do
      points << random.rand(0..0x10ffff)
    end
    points.reject { |point| (0xd800..0xdfff).cover?(point) }.each do |point|
      text = [point].pack("U")
      escaped = if point <= 0xffff
        format("\\u%04X", point)
      else
        offset = point - 0x10000
        format("\\u%04X\\u%04X", 0xd800 + (offset >> 10), 0xdc00 + (offset & 0x3ff))
      end
      assert_equal({ text => [text] }, Group.decode(%Q({"#{escaped}":["#{escaped}"]})), "U+#{point.to_s(16)}")
    end
  end

  def test_generated_payloads_only_normalize_or_raise_wire_error
    random = Random.new(SEED)
    pool = [nil, false, true, 0, 1, -1, 1.5, "", " ", "Київ", "😀", "x\u0000y", "x" * 1024, "x" * 1025, "x" * 2049, [], {}, [1], { "value" => "a" }, [{ "value" => "a" }]]
    user_fields = ["userName", "active", "externalId", "name", "emails", "displayName", "unknown"]
    group_fields = ["displayName", "members", "externalId", "unknown"]
    1000.times do |index|
      wire = random.rand(2).zero? ? User : Group
      user = wire == User
      field = (user ? user_fields : group_fields).sample(random: random)
      value = pool.sample(random: random)
      body = if random.rand(2).zero?
        { "schemas" => [user ? User::USER : Group::GROUP], (user ? "userName" : "displayName") => "initial", field => value }
      else
        { "schemas" => [wire::PATCH], "Operations" => [{ "op" => %w[add remove replace invalid].sample(random: random), "path" => field, "value" => value }] }
      end
      decoded = Group.decode(JSON.generate(body))
      before = Marshal.dump(decoded)
      context = "seed=#{SEED} case=#{index}"
      begin
        options = user ? { profile_attributes: true, external_ids: true, allow_unassigned_active: true } : { external_ids: true }
        result = decoded.key?("Operations") ? wire.patch(decoded, **options) : wire.replacement(decoded, **options)
        assert_kind_of Hash, result, context
      rescue Error => error
        assert_includes %w[invalidSyntax invalidValue invalidPath mutability noTarget], error.scim_type, context
      ensure
        assert_equal before, Marshal.dump(decoded), context
      end
    end
  end
end
