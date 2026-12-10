# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "digest"
require_relative "../../tools/quintable/lib/quintable/lean_audit"

class LeanEvidenceTest < Minitest::Test
  if ENV.key?("SCIMABLE_LEAN_EVIDENCE")
    def test_independent_reference_evidence
      report = JSON.parse(File.read(ENV.fetch("SCIMABLE_LEAN_EVIDENCE"), encoding: "UTF-8"))
      assert_equal 1, report.fetch("schema_version")
      assert_equal "passed", report.fetch("status")
      assert_equal "independent_reference_theorems", report.fetch("mode")
      assert_match(/\ALean \(version 4\.35\.0,/, report.fetch("lean"))
      assert_equal "not_attempted", report.fetch("quint_model_proof")
      assert_equal "not_attempted", report.fetch("ruby_implementation_proof")
      proof = report.fetch("proof")
      assert_equal "passed", proof.fetch("status")
      assert_equal Digest::SHA256.file(File.expand_path("../../formal/lean/ScopedWrites.lean", __dir__)).hexdigest, proof.fetch("source_sha256")
      expected = %w[write_reads_target write_preserves_other writes_preserve_other].map { |name| "Scimable.ScopedWrites.#{name}" }
      assert_equal expected.sort, proof.fetch("axioms").keys.sort
      proof.fetch("axioms").each_value do |axioms|
        assert_empty axioms - Quintable::LeanAudit::STANDARD_AXIOMS
      end
      controls = report.fetch("negative_controls")
      assert_equal %w[custom_axiom scope_confusion sorry], controls.keys.sort
      controls.each_value do |control|
        assert_equal "rejected", control.fetch("status")
        refute_empty control.fetch("diagnostic")
      end
    end
  end
end
