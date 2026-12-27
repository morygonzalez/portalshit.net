# frozen_string_literal: true

require 'aws-sdk-sesv2'

module ExceptionNotifier
  class SesNotifier
    def initialize(options)
      @region = options.fetch(:region, 'us-east-1')
      @from = options.fetch(:from, 'portal shit! <info@portalshit.net>')
      @to = options[:to]
    end

    def call(exception, options = {})
      env = options[:env]
      subject = build_subject(exception, env)
      body = build_body(exception, env)
      result = send_email(subject, body)
      $stderr.puts "ExceptionNotifier::SesNotifier sent: message_id=#{result.message_id}"
    rescue StandardError => e
      $stderr.puts "ExceptionNotifier::SesNotifier failed: #{e.class}: #{utf8(e.message)}"
    end

    private

    def utf8(value)
      value.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).scrub
    end

    def build_subject(exception, env)
      path = env ? " (#{utf8(env['REQUEST_METHOD'])} #{utf8(env['PATH_INFO'])})" : ''
      "[portalshit] #{exception.class}#{path}".gsub(/[\r\n]/, ' ')[0, 240]
    end

    def build_body(exception, env)
      sections = ["#{exception.class}: #{utf8(exception.message)}", '']

      if env
        # Do not parse the request again; the body may be malformed or contain credentials.
        sections << '== Request =='
        sections << "Path: #{utf8(env['PATH_INFO'])}"
        sections << "Method: #{utf8(env['REQUEST_METHOD'])}"
        sections << "Remote address: #{utf8(env['REMOTE_ADDR'])}"
        sections << "User-Agent: #{utf8(env['HTTP_USER_AGENT'])}"
        sections << ''
      end

      if exception.backtrace
        sections << '== Backtrace =='
        exception.backtrace.each do |line|
          sections << utf8(line).sub(%r{/var/www/deploys/portalshit/releases/\d+/}, 'app/')
        end
      end

      sections.join("\n")
    end

    def send_email(subject, body)
      client = Aws::SESV2::Client.new(region: @region)
      client.send_email(
        from_email_address: @from,
        destination: { to_addresses: Array(@to) },
        content: {
          simple: {
            subject: { data: subject, charset: 'UTF-8' },
            body: { text: { data: body, charset: 'UTF-8' } }
          }
        }
      )
    end
  end
end
