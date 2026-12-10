module Lokka
  module Archives
    module AddDateTimeMethodsToPost
      refine Post do
        def year
          created_at.year.to_s.rjust(4, '0')
        end

        def monthnum
          created_at.month.to_s.rjust(2, '0')
        end

        def month
          created_at.month.to_s.rjust(2, '0')
        end

        def quarter
          "#{year}-Q#{((created_at.month - 1) / 3) + 1}"
        end

        def week
          created_at.strftime('%G-W%V')
        end

        def day
          created_at.day.to_s.rjust(2, '0')
        end

        def hour
          created_at.hour.to_s.rjust(2, '0')
        end

        def minute
          created_at.min.to_s.rjust(2, '0')
        end

        def second
          created_at.sec.to_s.rjust(2, '0')
        end

        def post_id
          id.to_s
        end

        def postname
          slug || id.to_s
        end

        def clever_link
          if permalink_format
            params = permalink_keys.each_with_object({}) {|key, hash| hash[key] = send(key) }
            permalink_helper.custom_permalink_path(params)
          else
            slug
          end
        end

        private

        def permalink_helper
          Lokka::PermalinkHelper
        end

        def permalink_format
          @permalink_format ||= permalink_helper.custom_permalink_format if permalink_helper.custom_permalink?
        end

        def permalink_keys
          @permalink_keys ||=
            permalink_format.map {|item| item.sub(%r{(?:%(.+?)%)?/?}, '\1') }.
            delete_if(&:blank?).map(&:to_sym)
        end
      end
    end

    class Aggregator
      using AddDateTimeMethodsToPost

      POST_COLUMNS = %i[id category_id title slug created_at].freeze
      PROJECTED_PERMALINK_KEYS = %w[
        id category_id title slug created_at year monthnum month quarter week day
        hour minute second post_id postname category
      ].freeze
      private_constant :POST_COLUMNS, :PROJECTED_PERMALINK_KEYS

      class << self
        def categories
          RequestStore[:categories] ||= Category.find(
            Category.joins(:entries).where(entries: Post.published).
            group(:id).order(count_entries_id: :desc).count(:'entries.id').
            keys
          )
        end

        def generate(posts)
          posts = posts.select(*POST_COLUMNS) if can_project_posts?
          posts.preload(:category, :tags).group_by {|post| post.created_at.beginning_of_month.to_formatted_s(:db) }.
            each_with_object({}) do |(month, month_posts), object|
              object[month] ||= []
              month_posts.each do |post|
                category = post.category
                object[month] << {
                  id: post.id,
                  category: { id: category[:id], title: category[:title], slug: category[:slug] },
                  tags: post.tags,
                  title: post.title,
                  link: post.clever_link,
                  created_at: post.created_at
                }
              end
              object
            end
        end

        private

        def can_project_posts?
          helper = Lokka::PermalinkHelper
          return true unless helper.custom_permalink?

          # Custom keys can call Post methods that depend on other columns.
          helper.permalink_format && (helper.custom_permalink_format - PROJECTED_PERMALINK_KEYS).empty?
        end
      end
    end
  end
end
