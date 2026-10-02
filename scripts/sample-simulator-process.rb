require 'open3'

pid = Integer(ARGV.fetch(0))
duration = Integer(ARGV.fetch(1, '150'))
abort 'Use a positive PID and duration' unless pid.positive? && duration.positive?
puts 'elapsed_seconds,rss_mb,cpu_percent'
previous = nil
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
loop do
  output, status = Open3.capture2e('ps', '-p', pid.to_s, '-o', 'rss=', '-o', 'time=')
  abort 'FAIL: sampled process exited' unless status.success? && !output.strip.empty?
  rss, time = output.split
  cpu = time.split(':').reduce(0.0) { |total, part| total * 60 + Float(part) }
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  percent = previous ? (cpu - previous[1]) / (elapsed - previous[0]) * 100 : 0
  puts format('%.1f,%.2f,%.2f', elapsed, Integer(rss) / 1024.0, percent)
  $stdout.flush
  break if elapsed >= duration
  previous = [elapsed, cpu]
  sleep 5
end
