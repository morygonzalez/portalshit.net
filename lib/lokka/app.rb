# frozen_string_literal: true

require 'lokka'
require 'lokka/manual_redirects'
require 'lokka/helpers/markdown_helper'
require 'lokka/middleware/force_utf8'
require 'lokka/middleware/reject_invalid_query_keys'

module Lokka
  class App < Sinatra::Base
    include Padrino::Helpers::TranslationHelpers

    configure do
      enable :method_override, :raise_errors, :static
      set :app_file, __FILE__
      set :root, File.expand_path('../..', __dir__)
      set public_folder: proc { File.join(root, 'public') }
      set views: proc { public_folder }
      set theme: proc { File.join(public_folder, 'theme') }
      set supported_templates: %w[erb haml slim]
      set supported_stylesheet_templates: %w[scss sass]
      set supported_javascript_templates: %w[]
      set :scss, {}
      set :sass, {}
      set :per_page, 10
      set :admin_per_page, 200
      set :default_locale, 'en'
      set :session_secret, ENV['SESSION_SECRET'] || SecureRandom.hex(64)
      set :sessions,
          expire_after: 60 * 60 * 24 * 30,
          same_site: :lax,
          httponly: true,
          secure: production?
      set :protect_from_csrf, true
      supported_stylesheet_templates.each do |style|
        set style, style: :compressed
      end
      ::I18n.load_path += Dir["#{root}/i18n/*.yml"]
      use Lokka::Middleware::ForceUtf8
      use Lokka::Middleware::RejectInvalidQueryKeys
      use RequestStore::Middleware
      register Sinatra::Flash
      register Padrino::Helpers
      register Sinatra::Namespace
      register Sinatra::Cache
      helpers Kaminari::Helpers::SinatraHelpers
      helpers Lokka::Helpers
      helpers Lokka::PermalinkHelper
      helpers Lokka::RenderHelper
      helpers Lokka::MarkdownHelper
      Lokka.load_plugin(self)
      Lokka::Database.connect
      Haml::Template.options[:escape_html] = false
    end

    configure :production do
      set :cache_output_dir, -> { "#{public_folder}/system/cache/" }
      require 'rack/ssl-enforcer'
      use Rack::SslEnforcer, except_agents: /ELB-HealthChecker/

      require 'lokka/middleware/exception_notifier'
      use Lokka::Middleware::ExceptionNotifier,
        ses: {
          to: 'morygonzalez@gmail.com',
          from: 'portal shit! <info@portalshit.net>',
          region: 'us-east-1'
        }
    end

    configure :development do
      register Sinatra::Reloader
      supported_stylesheet_templates.each do |style|
        set style, style: :expanded
      end
      enable :logging
      file = File.new("#{settings.root}/log/#{settings.environment}.log", 'a+')
      file.sync = true
      use Rack::CommonLogger, file
      require 'better_errors'
      use BetterErrors::Middleware
      BetterErrors.application_root = __dir__
    end

    require 'lokka/app/admin.rb'
    %w[
      categories comments entries posts pages field_names snippets tags themes users file_upload server_metrics
    ].each do |f|
      require "lokka/app/admin/#{f}"
    end
    require 'lokka/app/entries.rb'
    %w[file_upload_handler entry_preview_handler entry_summarizer entry_tag_generator].each do |f|
      require "lokka/handlers/#{f}"
    end

    not_found do
      # API のハンドラーが返した 404 のボディを維持する。
      return body if request.path_info.start_with?('/api/')

      if (request.get? || request.head?) && !request.path_info.match?(%r{\A/(?:admin|api)(?:/|\z)})
        destination = ManualRedirects.load[request.path_info]
        if destination
          query = request.query_string
          return redirect(query.empty? ? destination : "#{destination}?#{query}", 302)
        end
      end

      if custom_permalink?
        return redirect(request.path.sub(%r{/$}, '')) if %r{/$}.match?(request.path)

        correct_path = custom_permalink_fix(request.path)
        return redirect(correct_path) if correct_path

        if request.path =~ /\A\/(?!admin).+?\/edit\z/
          entry_path = request.path.gsub(/\/edit\z/, '')
          @entry = custom_permalink_entry(entry_path)
          name = @entry.class.name.downcase.pluralize
          return redirect to("admin/#{name}/#{@entry.id}/edit")
        else
          @entry = custom_permalink_entry(request.path)
          status 200
          return setup_and_render_entry if @entry
        end

        status 404
      end

      if (request.get? || request.head?) && article_slug_suggestion_path?(request.path_info)
        candidate = not_found_candidate
        return redirect(candidate.link, 302) if candidate && candidate.link != request.path_info
      end

      content_type 'text/html', charset: 'utf-8'
      static_page = File.join(settings.public_folder, '404.html')
      File.file?(static_page) ? File.binread(static_page) : render_static_not_found
    end

    def render_static_not_found(stylesheet: '/theme/portalshit/style.css')
      I18n.with_locale(:ja) do
        haml :'theme/portalshit/static_404', layout: false, locals: {
          stylesheet: stylesheet,
          header_style: settings.header_bg_params.fetch(:style),
          header_candidates: settings.header_bg_candidates
        }
      end
    end

    error do
      'Error: ' + env['sinatra.error'].name
    end

    get '/*.css' do |path|
      content_type 'text/css', charset: 'utf-8'
      render_any path.to_sym, views: settings.views
    end

    get '/*.js' do |path|
      content_type 'text/javascript', charset: 'utf-8'
      render_any path.to_sym, views: settings.views
    end

    run! if app_file == $PROGRAM_NAME
  end
end
