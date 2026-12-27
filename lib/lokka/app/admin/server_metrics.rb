# frozen_string_literal: true

module Lokka
  class App
    namespace '/admin' do
      get '/server-metrics/:period' do
        period = params[:period]
        halt 400 unless %w[today yesterday 30-days].include?(period)

        jst_today = Time.now.getlocal('+09:00').to_date
        daily = period == '30-days'
        end_date = period == 'today' ? jst_today : jst_today - 1
        start_date = daily ? end_date - 29 : end_date
        months = (start_date..end_date).map { |date| date.strftime('%Y-%m') }.uniq
        first_day = start_date.iso8601
        last_day = end_date.iso8601

        metrics_dir = File.join(settings.root, 'log', 'server-metrics')
        # Each format has its own monthly file; unavailable columns remain NA.
        headers = []
        filtered = months.flat_map do |month|
          [month, "#{month}-v2", "#{month}-v3"].flat_map do |stem|
            path = File.join(metrics_dir, "#{stem}.tsv")
            begin
              lines = File.readlines(path, chomp: true)
            rescue Errno::ENOENT
              next []
            end
            next [] if lines.empty?

            file_headers = lines.shift.split("\t")
            headers |= file_headers
            lines.filter_map do |line|
              next unless line[0, 10].between?(first_day, last_day)

              file_headers.zip(line.split("\t", -1)).to_h
            end
          end
        end.sort_by { |row| row['timestamp'] }

        halt 404 if filtered.empty?

        headers |= %w[swap_in_pages_per_sec swap_out_pages_per_sec cpu_iowait cpu_steal]

        content_type 'text/tab-separated-values'
        response.headers['x-report-date-range'] = "#{first_day},#{last_day}" if daily

        if params[:raw]
          return [headers.join("\t"), *filtered.map { |row| headers.map { |key| row[key] || 'NA' }.join("\t") }].join("\n") + "\n"
        end

        metric_headers = headers.drop(1)
        groups = filtered.group_by { |row| row.fetch('timestamp')[0, daily ? 10 : 13] }
        averaged = groups.map do |prefix, rows|
          avg = metric_headers.map do |key|
            values = rows.filter_map { |row| Float(row[key], exception: false) }
            values.empty? ? 'NA' : (values.sum / values.size).round(2)
          end
          [daily ? prefix : "#{prefix[11, 2]}:00", *avg].join("\t")
        end

        [[daily ? 'date' : 'hour', *metric_headers].join("\t"), *averaged].join("\n") + "\n"
      end
    end
  end
end
