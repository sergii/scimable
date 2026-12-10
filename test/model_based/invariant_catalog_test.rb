# frozen_string_literal: true

require "minitest/autorun"
require "yaml"

class InvariantCatalogTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  REQUIRED = %w[id name source model witness property scope assumption simulation replay proof].freeze

  def test_catalog_has_unique_ids_and_explicit_evidence_boundaries
    catalog = YAML.safe_load_file(File.join(ROOT, "formal/invariants.yml"))
    assert_equal 1, catalog.fetch("version")
    rows = catalog.fetch("invariants")
    refute_empty rows
    ids = rows.map { |row| row.fetch("id") }
    assert_equal ids.uniq, ids
    rows.each do |row|
      assert_equal REQUIRED.sort, row.keys.sort
      assert_match(/\ASCIM-INV-\d{3}\z/, row.fetch("id"))
      REQUIRED.each { |key| refute_empty row.fetch(key).strip }
      %w[model witness].each do |key|
        path = row.fetch(key)
        assert_match(/\A(?:formal\/quint|test\/model_based)\/[a-z_]+\.(?:qnt|rb)\z/, path)
        assert File.file?(File.join(ROOT, path)), "Missing #{path}"
      end
      %w[simulation replay].each { |key| assert_includes %w[passed pending], row.fetch(key) }
      assert_equal "not_attempted", row.fetch("proof"), "A proof claim needs a separately validated proof gate"
    end
  end
end
