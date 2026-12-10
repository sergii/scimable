# frozen_string_literal: true

require "digest"

module VerificationSources
  PATTERNS = ["formal/**/*.{qnt,lean,yml,json}", "lib/**/*.rb", "test/model_based/*.rb",
              "tools/quintable/**/*", "script/run-quint*", "script/run-lean-proofs",
              "script/*toolchain", "script/run-verification-report", "script/verification_sources.rb"].freeze

  module_function

  def hashes(root)
    Dir.chdir(root) do
      paths = Dir.glob(PATTERNS, File::FNM_DOTMATCH).select { |path| File.file?(path) }.uniq.sort
      paths.to_h { |path| [path, Digest::SHA256.file(path).hexdigest] }
    end
  end
end
