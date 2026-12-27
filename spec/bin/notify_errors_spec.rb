# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

describe 'Nginx 5xx notifications' do
  let(:root) { File.expand_path('../..', __dir__) }

  it 'notifies every 5xx, includes static paths, and only advances the cursor on success' do
    Dir.mktmpdir do |dir|
      bin = File.join(dir, 'bin')
      FileUtils.mkdir_p([File.join(bin, 'lib'), File.join(bin, 'conf'), File.join(dir, 'log')])
      FileUtils.cp(File.join(root, 'bin/notify_errors'), bin)
      FileUtils.cp(File.join(root, 'bin/lib/format_error_lines.awk'), File.join(bin, 'lib'))
      FileUtils.cp(File.join(root, 'bin/conf/notify_errors.conf'), File.join(bin, 'conf'))
      File.write(File.join(bin, 'lib/common.sh'), <<~SH)
        APP_DIR=#{dir}
        CONFIG_DIR=#{bin}/conf
        LOG_DIR=#{dir}/log
        grep_log() { grep "$@" || [ "$?" -eq 1 ]; }
      SH
      aws = File.join(bin, 'aws')
      File.write(aws, <<~SH)
        #!/bin/bash
        if [ "$FAIL_SEND" = 1 ]; then exit 42; fi
        exit 0
      SH
      File.chmod(0o755, aws)
      log = File.join(dir, 'log/access.log')
      cursor = File.join(dir, 'log/.notify_errors_position')
      File.write(log, [200, 400, 499, 500, 501, 502, 503, 504, 599].map do |code|
        "time:2026-12-27T01:00:00+09:00\trequest_method:GET\trequest_uri:/asset.css?secret=value\tstatus:#{code}\trequest_time:0.1\n"
      end.join)
      env = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'FAIL_SEND' => '1' }
      cmd = ['bash', File.join(bin, 'notify_errors')]
      out, err, status = Open3.capture3(env, *cmd, '--dry-run')
      expect(status.success?).to eq(true), err
      expect(out).to include('合計: 6件', 'ステータス: 500', 'ステータス: 599', '/asset.css')
      expect(out).not_to include('secret=value', 'ステータス: 499')
      expect(File.exist?(cursor)).to eq(false)

      _, _, status = Open3.capture3(env, *cmd)
      expect(status.success?).to eq(false)
      expect(File.exist?(cursor)).to eq(false)

      _, err, status = Open3.capture3(env.merge('FAIL_SEND' => '0'), *cmd)
      expect(status.success?).to eq(true), err
      expect(File.read(cursor).to_i).to eq(File.size(log))

      File.open(log, 'a') { |f| f.puts("status:200\trequest_uri:/") }
      old_position = File.read(cursor)
      _, err, status = Open3.capture3(env, *cmd, '--dry-run')
      expect(status.success?).to eq(true), err
      expect(File.read(cursor)).to eq(old_position)
    end
  end
end
