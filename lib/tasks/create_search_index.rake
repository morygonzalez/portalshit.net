# frozen_string_literal: true

desc 'Create full text search index'
task :create_search_index, :force do |_task, arguments|
  puts 'Search index is up-to-date' unless Search.rebuild(force: arguments[:force] == 'true')
end

task :create_new_index do
  Search.rebuild(force: true)
end
