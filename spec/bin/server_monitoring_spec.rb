# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require 'rspec'

describe 'Server monitoring aggregators' do
  let(:bin_lib) { File.expand_path('../../bin/lib', __dir__) }

  def run_awk(script, input, *args)
    output, error, status = Open3.capture3('awk', *args, '-f', File.join(bin_lib, script), stdin_data: input)
    expect(status.success?).to eq(true), error
    output
  end

  it 'extracts the latest CPU sample by header, ignoring restart and average lines' do
    input = <<~SAR
      Linux host
      00:00:00 CPU %user %nice %system %iowait %steal %idle
      00:05:00 all 1.00 0.00 2.00 3.00 4.00 90.00
      00:10:00 LINUX RESTART
      00:10:00 CPU %user %nice %system %iowait %steal %idle
      00:15:00 all 14.75 0.00 10.66 71.59 3.00 0.00
      Average: all 1.00 0.00 2.00 3.00 4.00 90.00
    SAR
    expect(run_awk('sar_cpu.awk', input)).to eq("14.75 10.66 0.00 71.59 3.00\n")
  end

  it 'preserves missing CPU fields as unavailable' do
    input = "00:00:00 CPU %user %system %idle\n00:05:00 all 1.00 2.00 97.00\n"
    expect(run_awk('sar_cpu.awk', input)).to eq("1.00 2.00 97.00 NA NA\n")
    expect(run_awk('sar_cpu.awk', 'Linux host')).to eq("NA NA NA NA NA\n")
    expect(run_awk('sar_cpu.awk', input + "00:10:00 LINUX RESTART\n")).to eq("NA NA NA NA NA\n")
  end

  it 'groups slow upstream requests, including the threshold, without query strings or stale values' do
    input = <<~LOG
      status:200\trequest_method:GET\trequest_uri:/article?q=1\tupstream_response_time:0.500
      status:200\trequest_method:GET\trequest_uri:/article?q=2\tupstream_response_time:1.500
      status:200\trequest_method:GET\trequest_uri:/article\tupstream_response_time:0.499
      status:504\trequest_method:GET\trequest_uri:/article\tupstream_response_time:60
      status:200\trequest_method:POST\trequest_uri:/article\tupstream_response_time:0.75
      status:200\trequest_method:GET\trequest_uri:/missing
      status:200\trequest_method:GET\trequest_uri:/multiple\tupstream_response_time:1.0, 0.2
      upstream_response_time:2
    LOG
    Dir.mktmpdir do |dir|
      output = File.join(dir, 'slow')
      run_awk('nginx_slow_requests.awk', input, '-v', "slow_file=#{output}")
      expect(File.readlines(output, chomp: true).sort).to eq([
        "(unknown)\t(unknown)\t(unknown)\t1\t2000\t2000",
        "200\tGET\t/article\t2\t1000\t1500",
        "200\tPOST\t/article\t1\t750\t750",
        "504\tGET\t/article\t1\t60000\t60000"
      ].sort)
    end
  end
end
