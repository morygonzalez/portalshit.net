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
        header = nil
        filtered = months.flat_map do |month|
          path = File.join(metrics_dir, "#{month}.tsv")
          begin
            lines = File.readlines(path, chomp: true)
          rescue Errno::ENOENT
            next []
          end
          header ||= lines.first
          lines.drop(1).select { |line| line[0, 10].between?(first_day, last_day) }
        end

        halt 404 if filtered.empty?

        content_type 'text/tab-separated-values'
        response.headers['x-report-date-range'] = "#{first_day},#{last_day}" if daily

        if params[:raw]
          return [header, *filtered].join("\n") + "\n"
        end

        headers = header.split("\t").drop(1).unshift(daily ? 'date' : 'hour')
        numeric_indices = (1...headers.length).to_a

        groups = filtered.group_by { |line| line[0, daily ? 10 : 13] }
        averaged = groups.map do |prefix, rows|
          columns = rows.map { |r| r.split("\t") }
          avg = numeric_indices.map do |i|
            values = columns.map { |c| c[i].to_f }
            (values.sum / values.size).round(2)
          end
          [daily ? prefix : "#{prefix[11, 2]}:00", *avg].join("\t")
        end

        [headers.join("\t"), *averaged].join("\n") + "\n"
      end
    end
  end
end
