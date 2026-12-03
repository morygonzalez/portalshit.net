# frozen_string_literal: true

require 'ipaddr'
require 'set'

module RankingIPs
  CLOUDFLARE_IPS = File.expand_path('../conf/cloudflare_ips.txt', __dir__)
  REMOTE_ADDR = /(?:\A|\t)remote_addr:([^\t\r\n]*)/
  FORWARDED_FOR = /(?:\A|\t)forwardedfor:([^\t\r\n]*)/

  module_function

  def config_lines(path)
    File.readlines(path, encoding: 'BINARY').filter_map do |line|
      value = line.partition('#').first.strip
      value unless value.empty?
    end
  end

  def parse_address(value)
    return unless value&.match?(/\A[0-9a-fA-F:.]+\z/)

    address = IPAddr.new(value)
    address.ipv4_mapped? ? address.native : address
  rescue IPAddr::InvalidAddressError
    nil
  end

  def ignored_ips(paths)
    values = ENV.fetch('IGNORE_IPS', '').split(/[\s,]+/).reject(&:empty?)
    paths.each do |path|
      values.concat(config_lines(path))
    rescue Errno::ENOENT
      # The private files are optional.
    rescue SystemCallError => e
      warn "Could not read ranking ignore IPs: #{e}"
    end

    addresses = values.to_set { |value| parse_address(value) }
    warn 'Ignoring invalid addresses in the ranking IGNORE_IPS settings.' if addresses.delete?(nil)
    addresses
  end

  def cloudflare_networks
    config_lines(CLOUDFLARE_IPS).map { |network| IPAddr.new(network) }
  end

  def client_ip(line, networks)
    peer = parse_address(line[REMOTE_ADDR, 1]&.strip)
    return peer unless peer && networks.any? { |network| network.include?(peer) }

    forwarded = line[FORWARDED_FOR, 1]
    parse_address(forwarded&.rpartition(',')&.last&.strip)
  end

  def exclude(paths)
    ignored = ignored_ips(paths)
    return IO.copy_stream($stdin, $stdout) if ignored.empty?

    networks = cloudflare_networks
    $stdin.each_line do |line|
      $stdout.write(line) unless ignored.include?(client_ip(line, networks))
    end
  end

  def count
    networks = cloudflare_networks
    counts = Hash.new(0)
    $stdin.each_line do |line|
      ip = client_ip(line, networks)
      counts[ip] += 1 if ip
    end

    counts.max_by(200) { |_, total| total }.each do |ip, total|
      puts "#{total} #{ip}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdin.binmode
  $stdout.binmode
  case ARGV
  in ['exclude', path, *other_paths]
    RankingIPs.exclude([path, *other_paths])
  in ['count']
    RankingIPs.count
  else
    abort "Usage: #{$PROGRAM_NAME} {exclude IGNORE_FILE [IGNORE_FILE ...]|count}"
  end
end
