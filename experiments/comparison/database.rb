# frozen_string_literal: true

# Never accept an arbitrary production database URL. Only disposable local CI
# databases with explicit names are allowed; refuse any preexisting tables.
module ComparisonDatabase
  def self.connect!(sqlite)
    url = ENV["COMPARISON_DATABASE_URL"]
    if url
      unless /\Apostgresql:\/\/postgres:comparison_only@127\.0\.0\.1:5432\/comparison_(scimable|scimitar|scimitar_batch|scimaenaga|embedded|bench_scimable|bench_embedded|bench_scimitar|bench_scimitar_batch)\z/.match?(url)
        abort "Refusing non-disposable comparison database"
      end
      ENV["DATABASE_URL"] = url
      ActiveRecord::Base.establish_connection(url)
    else
      ENV['DATABASE_URL'] = sqlite if sqlite.is_a?(String)
      ActiveRecord::Base.establish_connection(sqlite)
    end
    abort "Expected empty comparison database" unless ActiveRecord::Base.connection_pool.with_connection { |db| db.tables.empty? }
  end
end
