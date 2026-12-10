# frozen_string_literal: true

require "minitest/autorun"
require "digest"
require "json"
require "yaml"

class BoundedEvidenceTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  if ENV.key?("SCIMABLE_BMC_EVIDENCE")
    def test_fresh_bounded_evidence
      report = JSON.parse(File.read(ENV.fetch("SCIMABLE_BMC_EVIDENCE"), encoding: "UTF-8"))
      assert_equal "passed", report.fetch("status")
      assert_equal "bounded_model_check", report.fetch("mode")
      assert_equal "0.35.0", report.fetch("quint")
      assert_equal "0.62.4", report.fetch("apalache")
      assert_equal "not_attempted", report.fetch("proof")
      rows = YAML.safe_load_file(File.join(ROOT, "formal/invariants.yml")).fetch("invariants")
      models = report.fetch("models")
      assert_equal rows.map { |row| File.basename(row.fetch("model"), ".qnt") }.uniq.sort, models.keys.sort
      rows.each do |row|
        path = File.join(ROOT, row.fetch("model"))
        result = models.fetch(File.basename(path, ".qnt"))
        assert_equal Digest::SHA256.file(path).hexdigest, result.fetch("model_sha256")
        assert_equal "passed", result.fetch("status")
        assert_equal 0, result.fetch("exit_code")
        assert_operator result.fetch("depth"), :>=, 5
        # Only named state properties are checked by Apalache; replay-only
        # transition descriptions are deliberately excluded from this claim.
        properties = row.fetch("property").split(", ").select { |name| /\A[a-zA-Z][a-zA-Z0-9_]*\z/.match?(name) }
        assert_equal properties.sort, result.fetch("properties").sort
      end
      negative = report.fetch("negative_control")
      assert_equal "violation", negative.fetch("status")
      assert_equal 1, negative.fetch("exit_code")
      assert_equal ["otherScopesUnchanged"], negative.fetch("properties")
      assert_operator negative.fetch("counterexample_states"), :>=, 2
    end
  end
end
