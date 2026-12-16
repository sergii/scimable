# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol/patch_application"

class InternalSeamsTest < Minitest::Test
  def test_patch_preparation_is_not_public_api
    assert_raises(NameError) { Scimable::Protocol::Patch::Preparation }
    assert Scimable::Protocol::Patch::Application.public_instance_methods(false).include?(:prepare)
    assert Scimable::Protocol::Patch::Application.public_instance_methods(false).include?(:apply)
  end
end
