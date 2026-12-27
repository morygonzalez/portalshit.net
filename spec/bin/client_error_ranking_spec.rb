# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require 'rspec'

describe 'Client error ranking' do
  let(:aggregator) { File.expand_path('../../bin/lib/client_error_ranking.awk', __dir__) }

  let(:summarizer) { File.expand_path('../../bin/lib/client_error_summary.awk', __dir__) }

  def summarize(detail)
    sorted, error, status = Open3.capture3(
      { 'LC_ALL' => 'C' }, 'sort', '-t', "\t", '-k1,1n', '-k2,2', '-k4,4nr', '-k3,3',
      stdin_data: detail.empty? ? '' : detail.join("\n") + "\n"
    )
    expect(status.success?).to eq(true), error
    summary, error, status = Open3.capture3('awk', '-f', summarizer, stdin_data: sorted)
    expect(status.success?).to eq(true), error
    summary.lines(chomp: true)
  end

  def aggregate(input)
    Dir.mktmpdir do |dir|
      files = %w[404-paths other-paths details server-details].map { |name| File.join(dir, name) }
      _, error, status = Open3.capture3(
        'awk', '-v', "not_found_path_file=#{files[0]}",
        '-v', "other_path_file=#{files[1]}", '-v', "detail_file=#{files[2]}",
        '-v', "server_detail_file=#{files[3]}", '-f', aggregator, stdin_data: input
      )
      expect(status.success?).to eq(true), error
      files.map { |path| File.exist?(path) ? File.readlines(path, chomp: true).sort : [] }
    end
  end

  it 'keeps legacy rankings and separates status, method and query-free path' do
    input = <<~LOG
      status:402\trequest_method:POST\trequest_uri:/article?token=abc
      status:402\trequest_method:POST\trequest_uri:/article?token=def
      status:429\trequest_method:POST\trequest_uri:/article
      status:402\trequest_method:GET\trequest_uri:/article
      status:404\trequest_method:GET\trequest_uri:/image.avif
      status:499\trequest_method:GET\trequest_uri:/article
      status:200\trequest_method:GET\trequest_uri:/article
      status:503\trequest_method:GET\trequest_uri:/article
    LOG
    not_found, other, detail = aggregate(input)
    expect(not_found).to eq(['1 /image.avif'])
    expect(other).to eq(['1 /article?token=abc', '1 /article?token=def', '3 /article'].sort)
    expect(detail).to eq([
      "402\tGET\t/article\t1",
      "402\tPOST\t/article\t2",
      "404\tGET\t/image.avif\t1",
      "429\tPOST\t/article\t1",
      "499\tGET\t/article\t1"
    ])
  end

  it 'does not reuse missing fields and counts unknown method/path explicitly' do
    input = <<~LOG
      status:404\trequest_method:GET\trequest_uri:/a%3Fb
      status:400
      request_method:POST\trequest_uri:/ignored
      status:402\trequest_uri:/article
    LOG
    _, _, detail = aggregate(input)
    expect(detail).to eq([
      "400\t(unknown)\t(unknown)\t1",
      "402\t(unknown)\t/article\t1",
      "404\tGET\t/a%3Fb\t1"
    ])
  end

  it 'summarizes all normalized paths by status and method with a deterministic top path' do
    input = <<~LOG
      status:402\trequest_method:POST\trequest_uri:/z?q=1
      status:402\trequest_method:POST\trequest_uri:/a?q=1
      status:402\trequest_method:POST\trequest_uri:/z?q=2
      status:402\trequest_method:POST\trequest_uri:/a?q=2
      status:402\trequest_method:POST\trequest_uri:/less-popular
      status:402\trequest_method:GET\trequest_uri:/a
      status:404\trequest_method:POST\trequest_uri:/a
      status:404
      status:200\trequest_method:GET\trequest_uri:/a
    LOG
    _, _, detail = aggregate(input)
    expect(summarize(detail)).to eq([
      "Status\tMethod\tCount\tTop Path (count)",
      "402\tGET\t1\t/a (1)",
      "402\tPOST\t5\t/a (2)",
      "404\t(unknown)\t1\t(unknown) (1)",
      "404\tPOST\t1\t/a (1)"
    ])
  end

  it 'separates 5xx without changing the 4xx results' do
    input = <<~LOG
      status:500\trequest_method:GET\trequest_uri:/article?q=1
      status:500\trequest_method:GET\trequest_uri:/article?q=2
      status:502\trequest_method:POST\trequest_uri:/article
      status:504
      status:402\trequest_method:POST\trequest_uri:/article
      status:200\trequest_method:GET\trequest_uri:/article
    LOG
    not_found, other, detail, server = aggregate(input)
    expect(not_found).to eq([])
    expect(other).to eq(['1 /article'])
    expect(detail).to eq(["402\tPOST\t/article\t1"])
    expect(server).to eq([
      "500\tGET\t/article\t2",
      "502\tPOST\t/article\t1",
      "504\t(unknown)\t(unknown)\t1"
    ])
  end

  it 'produces no ranking rows when there are no client errors' do
    result = aggregate("status:200\trequest_method:GET\trequest_uri:/\n")
    expect(result).to eq([[], [], [], []])
    expect(summarize(result[2])).to eq(["Status\tMethod\tCount\tTop Path (count)"])
  end
end
