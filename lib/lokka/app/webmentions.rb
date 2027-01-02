# frozen_string_literal: true

require 'lokka/webmention'

module Lokka
  class App
    helpers do
      def webmention_csrf_token
        session[:webmention_csrf_token] ||= SecureRandom.hex(32)
      end

      def verify_webmention_csrf!
        token = session[:webmention_csrf_token]
        submitted = params['csrf_token']
        halt 403 unless token && submitted.is_a?(String) && Rack::Utils.secure_compare(token, submitted)
      end

      def public_webmention_links(entry)
        Mention.public_webmentions.where(target_entry_id: entry.id).order(verified_at: :desc, id: :desc).filter_map do |mention|
          [mention, Webmention.parse_url(mention.source_url)]
        rescue Webmention::InvalidURL
          nil
        end
      end
    end

    post '/webmention' do
      halt 415 unless request.media_type == 'application/x-www-form-urlencoded'
      Webmention.receive(params['source'], params['target'])
      status 202
      ''
    rescue Webmention::InvalidURL
      halt 400, 'Invalid Webmention source or target'
    end

    namespace '/admin' do
      get '/webmentions' do
        @webmention_csrf_token = webmention_csrf_token
        @mentions = Mention.webmentions.includes(:target_entry).order(id: :desc).
                     page(params[:page]).per(settings.admin_per_page)
        haml :'admin/webmentions', layout: :'admin/layout'
      end

      get '/webmention_deliveries' do
        @webmention_csrf_token = webmention_csrf_token
        @deliveries = WebmentionDelivery.order(id: :desc).page(params[:page]).per(settings.admin_per_page)
        haml :'admin/webmention_deliveries', layout: :'admin/layout'
      end

      post '/webmention_deliveries/:id/retry' do |id|
        verify_webmention_csrf!
        delivery = WebmentionDelivery.find_by(id: id) || halt(404)
        delivery.with_lock do
          halt 409 unless delivery.status == 'failed'

          delivery.enqueue!(linked: delivery.linked?)
        end
        redirect to('/admin/webmention_deliveries'), 303
      end

      post '/webmentions/:id' do |id|
        verify_webmention_csrf!

        mention = Mention.webmentions.find_by(id: id) || halt(404)
        decision = params['decision']
        halt 400 unless %w[approved rejected spam].include?(decision)

        mention.with_lock do
          halt 409 if decision == 'approved' && mention.verification_status != 'verified'

          changes = { moderation_status: decision }
          changes.merge!(verify_after: nil, verification_token: nil) if decision == 'spam'
          mention.update!(changes)
        end
        redirect to('/admin/webmentions'), 303
      end
    end
  end
end
