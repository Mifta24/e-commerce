# Guards for the number of SQL queries a request makes (Week 21, Day 3).
#
# Two kinds of guard, use the one that fits:
#
#   assert_queries_do_not_grow(grow: -> { ...add more rows... }) { get products_url }
#     The page must cost the same number of queries with 2 records or 20. This is THE
#     N+1 guard: an N+1 is by definition a count that grows with the data, so the check
#     does not need a magic number and does not break when someone adds a legitimate query.
#
#   assert_queries_at_most(9) { get products_url }
#     A ceiling for the page as a whole. Catches the other regression: a new query that is
#     constant (e.g. a badge count added to the layout) and so never "grows".
#
# What counts: every SQL statement except SCHEMA and TRANSACTION noise. Cached statements
# DO count (an identical query run twice is the same mistake whether or not the database
# was hit, and counting them keeps the number stable between runs). For that reason the
# numbers here can be higher than `bin/rails perf:measure`, which leaves cached hits out.
module QueryCountTestHelper
  IGNORED_QUERY_NAMES = %w[SCHEMA TRANSACTION].freeze

  # SQL text of every statement the block runs.
  def capture_queries
    statements = []
    counter = lambda do |*, payload|
      statements << payload[:sql] unless payload[:name].in?(IGNORED_QUERY_NAMES)
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    statements
  end

  def count_queries(&block)
    capture_queries(&block).size
  end

  def assert_queries_at_most(max, &block)
    statements = capture_queries(&block)
    # the message is a lambda: it is only built when the assertion fails
    assert_operator statements.size, :<=, max,
                    -> { "expected at most #{max} queries, got #{statements.size}:\n#{describe_queries(statements)}" }
  end

  # Runs the block (one request) once to warm up, once with the current data, calls `grow`
  # to add more records, then runs it again. Both counts must be equal.
  def assert_queries_do_not_grow(grow:, &request)
    request.call # warm up: first request loads classes and caches that later ones do not pay for
    before = capture_queries(&request)
    grow.call
    after = capture_queries(&request)

    assert_equal before.size, after.size, lambda {
      "queries grew from #{before.size} to #{after.size} when data grew (N+1?). " \
        "Statements that ran more often:\n#{describe_growth(before, after)}"
    }
  end

  private

  # "WHERE id = 7" and "WHERE id = 9" are the same statement for our purposes.
  def normalize_sql(sql)
    sql.gsub(/'[^']*'/, "?").gsub(/\b\d+\b/, "?").squish
  end

  def describe_queries(statements)
    statements.map { |sql| normalize_sql(sql) }.tally.map { |sql, n| "  #{n}x #{sql.truncate(160)}" }.join("\n")
  end

  def describe_growth(before, after)
    was = before.map { |sql| normalize_sql(sql) }.tally
    now = after.map { |sql| normalize_sql(sql) }.tally
    grown = now.select { |sql, n| n > was.fetch(sql, 0) }
    grown.map { |sql, n| "  #{was.fetch(sql, 0)}x -> #{n}x #{sql.truncate(160)}" }.join("\n")
  end
end
