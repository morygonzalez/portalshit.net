# frozen_string_literal: true

require File.expand_path('../../spec_helper', __dir__)

describe Lokka::Middleware::RejectInvalidQueryKeys do
  let(:inner_app) { ->(_env) { [200, { 'Content-Type' => 'text/plain' }, ['ok']] } }
  let(:middleware) { described_class.new(inner_app) }

  def call(query, path: '/')
    env = Rack::MockRequest.env_for("#{path}?#{query}")
    middleware.call(env)
  end

  def post(body, content_type: 'application/x-www-form-urlencoded')
    env = Rack::MockRequest.env_for(
      '/', method: 'POST', input: body, 'CONTENT_TYPE' => content_type
    )
    middleware.call(env)
  end

  context 'with a valid query string' do
    it 'passes through plain keys' do
      status, _headers, body = call('page=2')
      expect(status).to eq 200
      expect(body).to eq ['ok']
    end

    it 'allows multiple valid keys' do
      status, = call('page=2&query=foo&utm_source=bar')
      expect(status).to eq 200
    end

    it 'allows keys starting with underscore' do
      status, = call('_token=abc')
      expect(status).to eq 200
    end

    it 'allows repeated keys' do
      status, = call('tag=a&tag=b')
      expect(status).to eq 200
    end
  end

  context 'with no query string' do
    it 'passes through empty query' do
      status, = middleware.call(Rack::MockRequest.env_for('/'))
      expect(status).to eq 200
    end
  end

  context 'with a valueless query (asset cache-buster)' do
    it 'allows `?1234567890` style timestamps used by Padrino asset_path' do
      status, = call('1761420123', path: '/theme/portalshit/style.css')
      expect(status).to eq 200
    end

    it 'allows valueless queries on non-asset paths too' do
      status, = call('1761420123')
      expect(status).to eq 200
    end
  end

  context 'with static asset paths' do
    it 'skips validation for .css requests even if keys are odd' do
      status, = call('v=1761420123', path: '/theme/portalshit/style.css')
      expect(status).to eq 200
    end

    it 'skips validation for .js requests' do
      status, = call('v=abc', path: '/theme/portalshit/app.js')
      expect(status).to eq 200
    end

    it 'skips validation for image requests' do
      status, = call('w=100&h=100', path: '/images/foo.png')
      expect(status).to eq 200
    end
  end

  context 'with an invalid query string' do
    it 'rejects keys containing spaces (the reported SQL-injection probe)' do
      status, _headers, body = call("page=3'nvOpzp&%20AND%201=1")
      expect(status).to eq 400
      expect(body).to eq ['Bad Request']
    end

    it 'rejects keys starting with a digit' do
      status, = call('1=2')
      expect(status).to eq 400
    end

    it 'rejects bracketed keys' do
      status, = call('post[title]=foo')
      expect(status).to eq 400
    end

    it 'rejects hyphenated keys' do
      status, = call('utm-source=foo')
      expect(status).to eq 400
    end

    it 'rejects when any one key is invalid even if others are valid' do
      status, = call('page=2&%20bad=1')
      expect(status).to eq 400
    end

    it 'does not call the inner app' do
      called = false
      app = described_class.new(->(_env) { called = true; [200, {}, []] })
      app.call(Rack::MockRequest.env_for('/?%20AND%201=1'))
      expect(called).to eq false
    end
  end

  it 'does not convert an application ArgumentError into a bad request' do
    app = described_class.new(->(_env) { raise ArgumentError, 'application failure' })
    expect { app.call(Rack::MockRequest.env_for('/')) }.to raise_error(ArgumentError, 'application failure')
  end

  context 'with form parameters' do
    it 'passes through valid form keys, including nested form values' do
      status, = post('comment%5Bbody%5D=hello&author=codex')
      expect(status).to eq 200
    end

    it 'passes through the reCAPTCHA response submitted by comment forms' do
      status, = post('comment%5Bbody%5D=hello&g-recaptcha-response=token')
      expect(status).to eq 200
    end

    it 'rejects an invalid UTF-8 form key used by the PHP-CGI probe' do
      status, _headers, body = post('%ADd+allow_url_include%3D1=1')
      expect(status).to eq 400
      expect(body).to eq ['Bad Request']
    end

    it 'rejects a PHP payload used as a form key' do
      status, = post('%3C%3Fphp+echo%281%29%3B+%3F%3E=')
      expect(status).to eq 400
    end

    it 'does not call the inner app for an invalid form key' do
      called = false
      app = described_class.new(->(_env) { called = true; [200, {}, []] })
      app.call(Rack::MockRequest.env_for(
        '/', method: 'POST', input: '%ADd+allow_url_include%3D1=1',
             'CONTENT_TYPE' => 'application/x-www-form-urlencoded'
      ))
      expect(called).to eq false
    end
  end
end
