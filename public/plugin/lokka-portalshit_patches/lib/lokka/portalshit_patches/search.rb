require 'fileutils'
require 'tantiny'
require 'tempfile'
require 'tokenizer'

class Search
  INDEX_MUTEX = Mutex.new
  BATCH_SIZE = 200

  class << self
    # Tantiny::Index は 1 プロセスに 1 つだけ持つ。開くたびにファイル
    # ディスクリプタと mmap を消費するので、二重生成は避ける。
    #
    # 初回参照まで遅らせているのは、preload_app! を使っていると
    # クラス定義時＝fork 前の master で開くことになるため。worker 側で
    # 開き直すほうが fork を跨いだ状態の継承がなく安全で、テスト実行時に
    # 実インデックスを開いてしまう副作用もなくなる。
    def index
      @index || INDEX_MUTEX.synchronize do
        @index ||= begin
          @loaded_rebuild = rebuild_version
          build_index
        end
      end
    end

    def query(query, limit = 10)
      reload_completed_rebuild
      instance = self.new(query, limit)
      instance.result
    end

    def add(entry)
      writer = index
      with_lock('.write.lock') do
        document = Entry.uncached do
          current_entry = Entry.published.find_by(id: entry.id)
          document_for(current_entry) if current_entry
        end
        next unless document

        writer << document
        writer.reload
      end
    end

    def rebuild(force: false)
      with_lock('.rebuild.lock') do
        published = Entry.published.reorder(nil)
        completed = rebuild_version
        updated_at = published.maximum(:updated_at)
        if !force && completed && File.exist?(File.join(index_path, 'meta.json')) &&
            (updated_at.nil? || updated_at < completed.last)
          next false
        end

        started_at = Time.now
        File.unlink(rebuild_marker_path) if completed
        writer = build_index
        published.select(:id).find_in_batches(batch_size: BATCH_SIZE) do |batch|
          # Read after acquiring the same lock used by article saves.
          with_lock('.write.lock') do
            documents = Entry.uncached do
              published.where(id: batch.map(&:id)).order(:id).preload(:category, :tags).
                map { |entry| document_for(entry) }
            end
            next if documents.empty?

            writer.transaction { documents.each { |document| writer << document } }
          end
        end
        publish_rebuild_marker(started_at)
        true
      end
    end

    private

    def document_for(entry)
      category_title = entry.category&.title
      {
        id: entry.id,
        title: entry.title,
        title_tokenized: Tokenizer.run(entry.title).join(' '),
        category: "/#{category_title}",
        category_tokenized: category_title && Tokenizer.run(category_title).join(' '),
        tags: entry.tag_list.join(' '),
        body: Tokenizer.run(entry.raw_body).join(' '),
        date: entry.created_at
      }
    end

    def with_lock(name)
      FileUtils.mkdir_p(index_path)
      File.open(File.join(index_path, name), File::RDWR | File::CREAT, 0o644) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    def reload_completed_rebuild
      reader = index
      version = rebuild_version
      return if version.nil? || version == @loaded_rebuild

      INDEX_MUTEX.synchronize do
        version = rebuild_version
        if version && version != @loaded_rebuild
          reader.reload
          @loaded_rebuild = version
        end
      end
    end

    def index_path
      Lokka::App.search_index_path
    end

    def rebuild_marker_path
      File.join(index_path, '.last-rebuild')
    end

    def rebuild_version
      stat = File.stat(rebuild_marker_path)
      [stat.ino, stat.mtime]
    rescue Errno::ENOENT
      nil
    end

    def publish_rebuild_marker(started_at)
      Tempfile.create('.last-rebuild-', index_path) do |marker|
        # Updates committed during the rebuild remain eligible for the next run.
        File.utime(started_at, started_at, marker.path)
        File.rename(marker.path, rebuild_marker_path)
      end
    end

    def build_index
      schema = proc do
        id :id
        string :title
        text :title_tokenized
        facet :category
        text :category_tokenized
        text :tags
        text :body
        date :date
      end

      return Tantiny::Index.new(index_path, &schema) if File.exist?(File.join(index_path, 'meta.json'))

      with_lock('.write.lock') { Tantiny::Index.new(index_path, &schema) }
    end
  end

  attr_reader :query, :limit, :query_type

  def initialize(query, limit = nil)
    @query = query
    @limit = limit
  end

  def search_type
    @search_type = if query =~ /category:/
                     :category
                   elsif query =~ /tags?:/
                     :tag
                   else
                     :all
                   end
  end

  def query_type
    @query_type = if query =~ /tags?:/
                    if query =~ /\s/
                      :phrase_query
                    else
                      :term_query
                    end
                  elsif query =~ /category:/
                    :facet_query
                  else
                    :smart_query
                  end
  end

  def keywords
    case
    when search_type == :tag
      query.match(/tags?:(.+)/)
      tags = $1
      return [] if tags.nil?
      tags.split(",").map(&:strip).map(&:downcase)
    when search_type == :all
      tokenized = Tokenizer.run(query)
      if tokenized.any?
        [tokenized.join(' ')]
      else
        [query.delete('"')]
      end
    when search_type == :category
      query.match(/category:(.+?)(?:\s|\z)/)
      ["/#{$1}"]
    else
      keywords = [Tokenizer.run(query)].flatten
      keywords << query if keywords.length > 1
      keywords
    end
  end

  def fields
    case search_type
    when :tag
      :tags
    when :category
      :category
    else
      %i[title title_tokenized body category_tokenized tags]
    end
  end

  def exec_query(keyword)
    index.send(query_type, fields, keyword)
  end

  def queries
    case keywords.length
    when 0
      index.empty_query
    when 1
      exec_query(keywords[0])
    else
      original_keyword = keywords.pop
      keywords.inject(exec_query(original_keyword)) do |query, keyword|
        query.|(exec_query(keyword))
      end
    end
  end

  def result
    if limit
      index.search(queries, limit: limit)
    else
      index.search(queries)
    end
  end

  private

  def index
    Search.index
  end
end
