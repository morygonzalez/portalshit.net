# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'shellwords'
require 'tmpdir'

describe 'Nginx 5xx notifications' do
  let(:root) { File.expand_path('../..', __dir__) }

  it 'notifies every 5xx, includes static paths, and only advances the cursor on success' do
    Dir.mktmpdir do |dir|
      bin = File.join(dir, 'bin')
      FileUtils.mkdir_p([File.join(bin, 'lib'), File.join(bin, 'conf'), File.join(dir, 'log')])
      FileUtils.cp(File.join(root, '.ruby-version'), dir)
      FileUtils.cp(File.join(root, 'bin/notify_errors'), bin)
      FileUtils.cp(File.join(root, 'bin/lib/format_error_lines.awk'), File.join(bin, 'lib'))
      FileUtils.cp(File.join(root, 'bin/conf/notify_errors.conf'), File.join(bin, 'conf'))
      common = File.read(File.join(root, 'bin/lib/common.sh'))
      File.write(File.join(bin, 'lib/common.sh'), common.sub("'/var/www/app/portalshit'", Shellwords.escape(dir)))
      aws = File.join(bin, 'aws')
      File.write(aws, <<~SH)
        #!/bin/bash
        if [ "$FAIL_SEND" = 1 ]; then exit 42; fi
        [ "$1 $2 $3 $4 $5" = "sesv2 send-email --region us-east-1 --cli-input-json" ] || exit 1
        cat "${6#file://}" > "$PAYLOAD_FILE"
      SH
      File.chmod(0o755, aws)
      log = File.join(dir, 'log/access.log')
      cursor = File.join(dir, 'log/.notify_errors_position')
      File.write(log, [200, 400, 499, 500, 501, 502, 503, 504, 599].map do |code|
        "time:2026-12-27T01:00:00+09:00\trequest_method:GET\trequest_uri:/asset.css?secret=value\tstatus:#{code}\trequest_time:0.1\n"
      end.join)
      payload_file = File.join(dir, 'payload.json')
      env = { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'FAIL_SEND' => '1', 'PAYLOAD_FILE' => payload_file }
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
      payload = JSON.parse(File.read(payload_file))
      expect(payload.fetch('FromEmailAddress')).to eq('portal shit! <info@portalshit.net>')
      expect(payload.fetch('Destination')).to eq('ToAddresses' => ['morygonzalez@gmail.com'])
      message = payload.fetch('Content').fetch('Simple')
      expect(message.fetch('Subject')).to eq('Data' => '[portalshit] 5xx エラーが発生しました', 'Charset' => 'UTF-8')
      expect(message.dig('Body', 'Text', 'Charset')).to eq('UTF-8')
      expect(message.dig('Body', 'Text', 'Data')).to eq(out.split("\n\n", 2).last.chomp)

      File.open(log, 'a') { |f| f.puts("status:200\trequest_uri:/") }
      old_position = File.read(cursor)
      _, err, status = Open3.capture3(env, *cmd, '--dry-run')
      expect(status.success?).to eq(true), err
      expect(File.read(cursor)).to eq(old_position)
    end
  end
end
