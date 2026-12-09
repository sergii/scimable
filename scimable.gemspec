# frozen_string_literal: true

require_relative "lib/scimable/version"

Gem::Specification.new do |spec|
  spec.name = "scimable"
  spec.version = Scimable::VERSION
  spec.authors = ["Scimable contributors"]
  spec.summary = "Foundation for enterprise identity provisioning in Ruby"
  spec.homepage = "https://github.com/sergii/scimable"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir.glob("lib/**/*.rb")
  spec.require_paths = ["lib"]
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "allowed_push_host" => "https://rubygems.org"
  }
end
