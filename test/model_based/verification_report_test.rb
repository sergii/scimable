# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "digest"
require "yaml"
require_relative "../../script/verification_sources"

class VerificationReportTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  if ENV.key?("SCIMABLE_VERIFICATION_REPORT")
    def test_current_report_does_not_promote_unverified_claims
      report = JSON.parse(File.read(ENV.fetch("SCIMABLE_VERIFICATION_REPORT"), encoding: "UTF-8"))
      assert_equal "evaluated_gates_passed", report.fetch("status")
      assert_equal false, report.fetch("coverage_complete")
      assert_equal "passed", report.fetch("mbt_suite")
      assert_equal "passed", report.fetch("standalone_package")
      catalog = YAML.safe_load_file(File.join(ROOT, "formal/invariants.yml")).fetch("invariants")
      assert_equal catalog.map { |row| row.fetch("id") }, report.fetch("invariants").map { |row| row.fetch("id") }
      assert_equal VerificationSources.hashes(ROOT), report.fetch("source_sha256")
      report.fetch("invariants").each do |row|
        assert_equal "passed", row.fetch("bounded_status")
        assert_operator row.fetch("bounded_depth"), :>=, 5
        assert_equal "not_evaluated", row.fetch("quint_model_proof")
        assert_equal "not_evaluated", row.fetch("ruby_implementation_proof")
        refute_empty row.fetch("assumption")
      end
      assert_equal "passed", report.dig("independent_reference_evidence", "proof", "status")
      assert_includes report.fetch("not_evaluated"), "Quint model proofs via Veil"
    end
  end
end
