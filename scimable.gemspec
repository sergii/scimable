# frozen_string_literal: true

require_relative "lib/scimable/version"

Gem::Specification.new do |spec|
  spec.name = "scimable"
  spec.version = Scimable::VERSION
  spec.authors = ["Scimable contributors"]
  spec.summary = "Host-integrated SCIM provisioning for Ruby and Rails"
  spec.description = "Storage-neutral SCIM provisioning contracts and optional Rails-mounted endpoints."
  spec.license = "MIT"
  spec.homepage = "https://github.com/sergii/scimable"
  spec.required_ruby_version = ">= 4.0"
  spec.add_dependency "json", "~> 3.2"
  spec.files = Dir.glob("lib/**/*.rb").sort + %w[LICENSE README.md CHANGELOG.md SECURITY.md docs/integration/rails.md]
  spec.require_paths = ["lib"]
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "allowed_push_host" => "https://rubygems.org"
  }
end
