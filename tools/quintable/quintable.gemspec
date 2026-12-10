# frozen_string_literal: true

require_relative "lib/quintable"

Gem::Specification.new do |spec|
  spec.name = "quintable"
  spec.version = Quintable::VERSION
  spec.authors = ["Quintable contributors"]
  spec.summary = "Offline model-based trace replay for Ruby"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir.glob("lib/**/*.rb").sort + %w[README.md LICENSE]
  spec.require_paths = ["lib"]
end
