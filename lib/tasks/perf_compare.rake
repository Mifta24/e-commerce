# Week 21: compare two saved perf:measure results, so "did that change help?" has a number for an answer.
#
#   BEFORE=baseline AFTER=after-indexes bin/rails perf:compare
#
# BEFORE / AFTER are the LABEL used with perf:measure (the newest file with that label is used),
# or a path to a JSON file. Files live in tmp/perf/.
#
# Reading the table:
#   * queries are exact: any difference is real.
#   * milliseconds jitter: a change smaller than NOISE_MS (default 15) is
#     reported as "noise" and must not be claimed as an improvement or a regression.
class PerfCompare
  # Measured, not guessed: two back-to-back runs of IDENTICAL code differed by up to 13.6 ms on a single
  # journey (home: 40.1 vs 26.5 ms), so anything under 15 ms cannot be told apart from jitter on this
  # machine and a 5,000-product database. Raise it if your own identical-run check shows more.
  NOISE_MS = Float(ENV.fetch("NOISE_MS", 15))

  def initialize(before:, after:)
    @before = load_result(before)
    @after = load_result(after)
  end

  def call
    warn_if_not_comparable
    after_by_name = @after[:journeys].index_by { |j| j[:name] }

    puts format("%-22s %13s %22s  %s", "journey", "queries", "median ms (change)", "verdict")
    @before[:journeys].each do |b|
      a = after_by_name[b[:name]]
      next puts(format("%-22s (missing in AFTER)", b[:name])) unless a

      puts format("%-22s %13s %22s  %s", b[:name], queries_cell(b, a), time_cell(b, a), verdict(b, a))
    end

    puts "\nBudget status in AFTER: #{budget_summary}"
  end

  private

  def load_result(ref)
    path = File.exist?(ref) ? ref : latest_for(ref)
    abort "No result found for '#{ref}'. Run perf:measure with LABEL=#{ref} first (files are in tmp/perf/)." unless path
    JSON.parse(File.read(path), symbolize_names: true).merge(path: path)
  end

  def latest_for(label)
    pattern = /\A#{Regexp.escape(label)}-\d{8}-\d{6}\.json\z/
    Dir.glob(Rails.root.join("tmp/perf/*.json").to_s).select { |f| File.basename(f).match?(pattern) }.max
  end

  # Comparing two runs that used different data or settings is the classic way to fool yourself.
  def warn_if_not_comparable
    b = @before[:meta]
    a = @after[:meta]
    puts "BEFORE: #{b[:label]} (#{File.basename(@before[:path])})"
    puts "AFTER:  #{a[:label]} (#{File.basename(@after[:path])})"
    problems = []
    problems << "different database (#{b[:database]} vs #{a[:database]})" if b[:database] != a[:database]
    # perf:measure logs in as admin, and that writes one audit log, so counts drift by a few rows per run.
    # Only a difference above 1% means the data really is different.
    rows_differ = b[:rows].any? { |table, count| (a[:rows][table].to_f - count).abs > count * 0.01 }
    problems << "different data volume (#{b[:rows]} vs #{a[:rows]})" if rows_differ
    problems << "different number of runs (#{b[:runs]} vs #{a[:runs]})" if b[:runs] != a[:runs]
    problems << "different perform_caching (#{b[:perform_caching]} vs #{a[:perform_caching]})" if b[:perform_caching] != a[:perform_caching]
    puts "WARNING: not an apples-to-apples comparison: #{problems.join('; ')}" if problems.any?
    puts "Time changes under #{NOISE_MS} ms are treated as noise.\n\n"
  end

  def queries_cell(b, a)
    delta = a[:queries] - b[:queries]
    "#{b[:queries]} -> #{a[:queries]} (#{delta.zero? ? '=' : format('%+d', delta)})"
  end

  def time_cell(b, a)
    delta = a[:median_ms] - b[:median_ms]
    "#{b[:median_ms]} -> #{a[:median_ms]} (#{format('%+.1f', delta)})"
  end

  def verdict(b, a)
    parts = []
    parts << (a[:queries] < b[:queries] ? "fewer queries" : "MORE queries") if a[:queries] != b[:queries]
    delta = a[:median_ms] - b[:median_ms]
    parts << (delta < 0 ? "faster" : "SLOWER") if delta.abs >= NOISE_MS
    parts << "time: noise" if delta.abs < NOISE_MS && a[:queries] == b[:queries]
    parts.join(", ")
  end

  def budget_summary
    ok, over = @after[:journeys].partition { |j| j[:verdict] == "ok" }
    "#{ok.size}/#{@after[:journeys].size} within budget" + (over.empty? ? "" : ". Over: #{over.map { |j| "#{j[:name]} (#{j[:verdict]})" }.join(', ')}")
  end
end

namespace :perf do
  desc "Compare two saved perf:measure results: BEFORE=label AFTER=label"
  task compare: :environment do
    abort "Usage: BEFORE=baseline AFTER=after-indexes bin/rails perf:compare" unless ENV["BEFORE"] && ENV["AFTER"]
    PerfCompare.new(before: ENV["BEFORE"], after: ENV["AFTER"]).call
  end
end
