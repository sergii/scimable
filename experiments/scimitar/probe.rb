# frozen_string_literal: true

require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimitar"
require "minitest/autorun"

class ProbeApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-local-probe-not-a-production-secret"
  config.logger = Logger.new(File::NULL)
  config.active_support.deprecation = :stderr
end

ProbeApplication.initialize!

class ScimitarProbeTest < Minitest::Test
  def test_pinned_dependency_and_engine_boot
    assert_equal "2.15.0", Gem.loaded_specs.fetch("scimitar").version.to_s
    assert_operator Scimitar::Engine, :<, Rails::Engine
  end

  def test_resource_types_are_available
    assert_kind_of Class, Scimitar::Resources::User
    assert_kind_of Class, Scimitar::Resources::Group
  end

  def test_storage_agnostic_controller_extension_seam
    controller = Scimitar::ResourcesController
    assert_operator controller, :<, ActionController::Base
    assert_operator Scimitar::ActiveRecordBackedResourcesController, :<, controller
    assert_includes controller.protected_instance_methods, :storage_class
    %i[index show create update replace destroy].each do |operation|
      assert_includes controller.instance_methods, operation
    end
  end
end
