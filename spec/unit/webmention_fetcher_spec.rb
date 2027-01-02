# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Lokka::Webmention::Fetcher do
  it 'pins the connection to the checked IP and checks a redirect before connecting' do
    allow(Resolv).to receive(:getaddresses).with('example.com').and_return(['93.184.216.34'])
    http = instance_double(Net::HTTP)
    expect(Net::HTTP).to receive(:new).with('example.com', 443, nil).once.and_return(http)
    expect(http).to receive(:ipaddr=).with('93.184.216.34')
    allow(http).to receive(:use_ssl=).with(true)
    allow(http).to receive(:open_timeout=)
    allow(http).to receive(:read_timeout=)
    allow(http).to receive(:write_timeout=)
    allow(http).to receive(:max_retries=)
    redirect = Net::HTTPFound.new('1.1', '302', 'Found')
    redirect['location'] = 'http://127.0.0.1/'
    allow(http).to receive(:request_get).and_yield(redirect)

    expect { described_class.new.get('https://example.com/entry') }.
      to raise_error(described_class::Unavailable)
  end
end
