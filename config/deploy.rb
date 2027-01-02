# config valid only for Capistrano 3.1
# lock '3.13.0'

require 'stringio'

set :default_env, { 'RUBYOPT' => '--encoding=UTF-8' }

set :application, 'portalshit'
set :repo_url, 'https://github.com/morygonzalez/portalshit.net.git'

# Default branch is :master
# ask :branch, proc { `git rev-parse --abbrev-ref HEAD`.chomp }
set :branch, proc { `git rev-parse --abbrev-ref HEAD`.chomp }
# set :branch, 'portalshit'

# Default deploy_to directory is /var/www/my_app
# set :deploy_to, '/var/www/my_app'
set :deploy_to, "/var/www/deploys/#{fetch(:application)}"

# Default value for :scm is :git
# set :scm, :git

# Default value for :format is :pretty
# set :format, :pretty

# Default value for :log_level is :debug
# set :log_level, :debug

# Default value for :pty is false
# set :pty, true

# Default value for :linked_files is []
append :linked_files,
  'db/database.yml',
  '.env',
  'config/filtered_locations.yml'

# Default value for linked_dirs is []
append :linked_dirs,
  'log',
  'tmp/pids',
  'tmp/sockets',
  'tmp/amazon',
  'tmp/ogp',
  'tmp/index',
  'tmp/popular_entries',
  'tmp/generated_fragments',
  'vendor/bundle',
  'node_modules',
  'public/log-aggregation',
  'public/og-image'

# Default value for default_env is {}
# set :default_env, { path: "/opt/ruby/bin:$PATH" }

# Default value for keep_releases is 5
# set :keep_releases, 5

set :bundle_without, %w{test postgresql sqlite batch}.join(' ')

set :batch_image_repository, 'morygonzalez/portalshit'
set :batch_image, "#{fetch(:batch_image_repository)}:ruby-4.1.0"

set :puma_conf, '/var/www/app/portalshit/config/puma.rb'
set :user, 'app'
set :puma_systemctl_user, fetch(:user)
# MALLOC_ARENA_MAX: glibc はスレッドごとに独立した malloc arena（最大 64MB）を
# 作るため、threads 2,8 の構成では未返却メモリが積み上がって RSS が膨らむ。
# 実測では worker の RSS 316MB のうち 283MB（89.6%）が匿名メモリで、起動直後の
# ベースライン 123MB から +160MB 育っていた。arena を 2 個に絞って抑える。
set :puma_service_unit_env_vars, ['RACK_ENV=production', 'RUBYOPT=-EUTF-8', 'MALLOC_ARENA_MAX=2']
set :puma_access_log, '/var/www/app/portalshit/log/puma_access.log'
set :puma_error_log, '/var/www/app/portalshit/log/puma_error.log'

namespace :deploy do
  desc 'Pull and verify the batch image for the new release'
  task :prepare_batch_image do
    digest = ENV['BATCH_IMAGE_DIGEST']
    next if digest.nil?
    abort 'BATCH_IMAGE_DIGEST must be a sha256:<64 lowercase hex digits> digest' unless /\Asha256:[0-9a-f]{64}\z/.match?(digest)

    image = "#{fetch(:batch_image_repository)}@#{digest}"
    on roles(:app) do
      execute :docker, 'pull', '--platform', 'linux/amd64', image
    end
    invoke 'deploy:compile_userdic', image

    on roles(:app) do
      execute :bash, release_path.join('bin/check_batch_image'), image
      upload! StringIO.new("#{image}\n"), release_path.join('.batch-image').to_s
    end
  end
  after :updated, :prepare_batch_image

  desc 'Copy compiled MeCab userdic from Docker image'
  task :compile_userdic, [:image] do |_, args|
    on roles(:app) do
      next if args[:image].nil? && test(:test, '-f', release_path.join('.batch-image'))

      within release_path do
        execute :docker, 'run', '--rm',
          '-v', "#{release_path}/lib/tokenizer:/work",
          args[:image] || fetch(:batch_image),
          'cp', '/app/lib/tokenizer/userdic.dic', '/work/userdic.dic'
      end
    end
  end
  desc 'Run database migrations'
  task :migrate do
    on roles(:app) do
      within release_path do
        execute '/var/www/app/.rbenv/bin/rbenv', 'exec', 'bundle', 'exec', 'rake', 'db:migrate', 'RACK_ENV=production'
      end
    end
  end
  desc 'Rebuild stored internal references before publishing'
  task :rebuild_internal_mentions do
    next unless ENV['REBUILD_INTERNAL_MENTIONS'] == '1'

    on roles(:app) do
      within release_path do
        execute '/var/www/app/.rbenv/bin/rbenv', 'exec', 'bundle', 'exec', 'rake', 'mentions:rebuild', 'RACK_ENV=production'
      end
    end
  end
  after :updated, :migrate
  after :migrate, :rebuild_internal_mentions

  before :restart, :compile_userdic

  desc 'Build JavaScript'
  task :build_js do
    on roles(:web) do
      within release_path do
        execute '$HOME/.nodenv/shims/npm', 'install'
        execute '$HOME/.nodenv/shims/npm', 'run', 'build'
      end
    end
  end
  before :restart, :build_js

  desc 'Build the static 404 page for the new release'
  task :build_error_page do
    invoke 'deploy:build_js'
    on roles(:web) do
      within release_path do
        with rack_env: :production do
          execute :rake, 'assets:build_404'
        end
      end
    end
  end
  after :updated, :build_error_page

  desc 'Restart application'
  task :restart do
    on roles(:app), in: :sequence, wait: 5 do
      # Your restart mechanism here, for example:
      # execute :touch, release_path.join('tmp/restart.txt')
    end
  end
  desc 'Update crontab'
  task :update_crontab do
    on roles(:app) do
      within release_path do
        execute release_path.join('bin/install_crontab')
      end
    end
  end
  after :publishing, :update_crontab

  desc 'Install imageproxy systemd user service'
  task :install_imageproxy_service do
    on roles(:app) do
      service_source = release_path.join('config/imageproxy.service')
      service_dest = '/var/www/app/.config/systemd/user/imageproxy.service'
      execute :cp, service_source, service_dest
      execute :systemctl, '--user', 'daemon-reload'
      execute :systemctl, '--user', 'enable', 'imageproxy'
      execute :systemctl, '--user', 'restart', 'imageproxy'
    end
  end
  after :publishing, :install_imageproxy_service

  after :publishing, :restart

  after :restart, :clear_cache do
    on roles(:web), in: :groups, limit: 3, wait: 10 do
      # Here we can do anything such as:
      # within release_path do
      #   execute :rake, 'cache:clear'
      # end
      #
      # within release_path do
      #   execute :sh, 'bin/access_ranking'
      #   execute :sh, 'bin/referer_ranking'
      # end
    end
  end
end
