# frozen_string_literal: true

require 'timeout'

module Lokka
  module OGP
    class Fetcher
      FAILED_REFRESH_RETRY_INTERVAL = 1.hour
      REFRESH_QUEUE_LIMIT = 100
      REFRESH_WORKERS = 3
      LOCK_BUCKETS = 64

      # Puma の各プロセス内でキューを共有し、アクセス集中時もスレッド数と
      # 待機件数を制限する。キューが満杯なら次のアクセスで再試行する。
      @refresh_mutex = Mutex.new
      @refresh_pid = nil

      class << self
        def schedule_refresh(url)
          @refresh_mutex.synchronize do
            start_refresh_workers if @refresh_pid != Process.pid
            return if @refresh_pending[url]

            @refresh_pending[url] = true
            begin
              @refresh_queue.push(url, true)
            rescue ThreadError
              @refresh_pending.delete(url)
            end
          end
        end

        private

        def start_refresh_workers
          @refresh_pid = Process.pid
          @refresh_queue = SizedQueue.new(REFRESH_QUEUE_LIMIT)
          @refresh_pending = {}
          queue = @refresh_queue
          pending = @refresh_pending
          REFRESH_WORKERS.times do
            Thread.new do
              loop do
                url = queue.pop
                begin
                  new(url).fetch
                rescue StandardError => e
                  warn "[lokka-ogp] background refresh failed: #{e.class}: #{e.message}"
                ensure
                  @refresh_mutex.synchronize { pending.delete(url) }
                end
              end
            end
          end
        end
      end

      attr_reader :url

      def initialize(url)
        @url = url
      end

      def fetch
        # 自ホスト宛は絶対に HTTP を発行しない。自己リクエストが Puma の
        # スレッドを食い潰して 504 になるため、カードは LocalEntry が DB から
        # 組み立てる。ここは呼び出し漏れに対する保険。
        return false if LocalEntry.self_host?(url)
        if element.exist?
          clear_failed_refresh
          return true
        end
        return File.exist?(cache_path) if retry_deferred?

        # 取得先が公開サイトかどうかを名前解決して確かめる。キャッシュに当たる
        # 場合は DNS を引かせたくないので、exist? の後に置いている。
        yield :network if block_given?
        unless UrlGuard.safe?(url)
          mark_failed_refresh
          return File.exist?(cache_path)
        end

        # 固定数のロックを共有し、ロックファイルの数を制限する。
        # 異なる URL が同じロックを使う場合も待たず、次のアクセスで再試行する。
        FileUtils.mkdir_p(Element::CACHE_DIR)
        File.open(lock_path, File::RDWR | File::CREAT, 0o644) do |lock|
          # 他スレッドが取得中なら待たない。ロック待ちは下の Timeout の外側
          # なので、待つと Puma のスレッドが上限なく詰まる。既存のキャッシュが
          # あればそれで済ませ、なければ今回は諦める。
          return File.exist?(cache_path) unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          return true if element.exist?
          return File.exist?(cache_path) if retry_deferred?

          # 外部サイトへの複数回の逐次リクエストが積み重なって Puma のスレッドを
          # 長時間占有しないよう、取得処理全体に上限時間を設ける。
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          begin
            refreshed = Timeout.timeout(8) { element.create }
          ensure
            elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
            puts "[lokka-ogp] external fetch duration=#{format('%.3f', elapsed)}s success=#{!!refreshed}"
          end
          if refreshed
            clear_failed_refresh
            true
          else
            mark_failed_refresh
            File.exist?(cache_path)
          end
        end
      rescue URI::InvalidURIError => e
        mark_failed_refresh
        puts e.message
        File.exist?(cache_path)
      rescue StandardError
        mark_failed_refresh
        raise
      end

      # 外部への HTTP を一切発行せず、既にあるキャッシュだけを返す。第三者が
      # URL を指定できる経路（/api/chat/ogp）から呼ぶためのもので、踏み台に
      # されないよう「新規取得は本文のレンダリング時だけ」に閉じるのが目的。
      # 期限切れでも表示できるものがあれば返す。
      def existing_html
        return nil unless File.exist?(cache_path)

        File.read(cache_path)
      end

      def cached_html(&observe)
        begin
          html = File.read(cache_path)
          observe&.call(:hit)
          self.class.schedule_refresh(url) unless element.exist? || retry_deferred?
          return html
        rescue Errno::ENOENT
          # 削除処理と重なった場合は未キャッシュとして取得する。
        end

        begin
          observe&.call(:miss)
          return nil unless fetch(&observe)
        rescue StandardError
          # 有効期限後の再取得に失敗しても、以前の表示可能なキャッシュが
          # あればそれを返し、外部サイトの障害を 502 に波及させない。
          raise unless File.exist?(cache_path)
        end
        return nil unless File.exist?(cache_path)

        File.read(cache_path)
      end

      def element
        @element ||= Element.new(url)
      end

      private

      def cache_path
        File.join(Element::CACHE_DIR, element.uname)
      end

      def lock_path
        bucket = element.uname.to_i(16) % LOCK_BUCKETS
        File.join(Element::CACHE_DIR, format('ogp-bucket-%02d.lock', bucket))
      end

      def failed_refresh_path
        "#{cache_path}.failed"
      end

      def retry_deferred?
        File.exist?(failed_refresh_path) &&
          File.mtime(failed_refresh_path) > FAILED_REFRESH_RETRY_INTERVAL.ago
      rescue SystemCallError
        false
      end

      def mark_failed_refresh
        FileUtils.mkdir_p(Element::CACHE_DIR)
        FileUtils.touch(failed_refresh_path)
      rescue SystemCallError
        nil
      end

      def clear_failed_refresh
        File.delete(failed_refresh_path) if File.exist?(failed_refresh_path)
      rescue SystemCallError
        nil
      end
    end
  end
end
