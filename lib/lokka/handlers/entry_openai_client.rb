# frozen_string_literal: true

require 'openai'

module EntryOpenAIClient
  class JsonResponse < Faraday::Response::Json
    private

    def parse(body)
      JSON.parse(body, **(@parser_options || {})) unless body.strip.empty?
    end
  end

  def self.build(access_token: ENV['OPENAI_API_KEY'])
    OpenAI::Client.new(access_token: access_token) do |connection|
      connection.builder.swap(Faraday::Response::Json, JsonResponse)
    end
  end
end
