# frozen_string_literal: true

require "digest"
require "open3"

module Quintable
  # Audits an explicitly named set of theorems in an Init-only Lean source file.
  # This is not a proof generator or a Quint-to-Lean translator.
  module LeanAudit
    STANDARD_AXIOMS = %w[propext Classical.choice Quot.sound].freeze
    module_function

    def parse(output, theorems)
      raise ArgumentError, "Unique theorem names required" unless theorems.is_a?(Array) && !theorems.empty? && theorems.uniq == theorems && theorems.all? { |name| name.is_a?(String) && name.match?(/\A[A-Za-z_][A-Za-z0-9_.]*\z/) }

      theorems.to_h do |name|
        prefix = /\A'#{Regexp.escape(name)}' /
        lines = output.lines.map(&:strip).select { |line| prefix.match?(line) }
        raise ArgumentError, "Missing or duplicate axiom audit for #{name}" unless lines.size == 1
        line = lines.first
        axioms = if line == "'#{name}' does not depend on any axioms"
          []
        elsif (match = /\A'#{Regexp.escape(name)}' depends on axioms: \[([^\]]*)\]\z/.match(line))
          match[1].split(",").map(&:strip)
        else
          raise ArgumentError, "Unrecognized axiom audit for #{name}"
        end
        raise ArgumentError, "Unapproved axioms for #{name}: #{axioms.join(', ')}" unless (axioms - STANDARD_AXIOMS).empty?
        [name, axioms]
      end
    end

    def check(lean:, source:, theorems:)
      path = File.expand_path(source)
      source_hash = Digest::SHA256.file(path).hexdigest
      output, status = Open3.capture2e(lean, "-DwarningAsError=true", path)
      output = output.force_encoding(Encoding::UTF_8).scrub
      raise ArgumentError, "Lean failed (#{status.exitstatus}): #{output}" unless status.success?
      raise ArgumentError, "Lean source changed during checking" unless Digest::SHA256.file(path).hexdigest == source_hash
      { "status" => "passed", "source_sha256" => source_hash, "axioms" => parse(output, theorems) }
    end
  end
end
