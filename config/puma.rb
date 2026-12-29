#!/usr/bin/env puma

directory File.expand_path(File.join(File.dirname(__FILE__), '../'))
rackup 'config.ru'

environment ENV['RACK_ENV'] || 'development'

if ENV['RACK_ENV'] == 'production'
  deploy_dir = File.path('/var/www/app/portalshit')
  tmp_dir = File.join(deploy_dir, 'tmp')
  log_dir = File.join(deploy_dir, 'log')
  pid_dir = File.join(tmp_dir, 'pids')

  Dir.mkdir(pid_dir) unless Dir.exist?(pid_dir)

  pidfile         File.join(pid_dir, 'puma.pid')
  state_path      File.join(pid_dir, 'puma.state')
  stdout_redirect File.join(log_dir, 'puma_access.log'), File.join(log_dir, 'puma_error.log'), true
  bind            "unix://#{File.join(tmp_dir, 'sockets', 'puma.sock')}"

  preload_app!

  worker_timeout 20

  # メモリ 2GB のサーバーで Lokka が 2 インスタンス稼働するため、worker を 1 本に絞る。
  workers 1

  before_fork do
    require 'puma_worker_killer'

    # 回収のしきい値はクラスタ全体の ram × percent_usage。
    # 単一 worker の回収中は応答が中断するため、通常使用量より余裕を持たせる。
    PumaWorkerKiller.config do |config|
      config.ram                       = 900 # mb（クラスタ全体。しきい値は 720MB）
      config.frequency                 = 5   # seconds
      config.reaper_status_logs        = false
      config.percent_usage             = 0.80
      config.rolling_restart_frequency = 6 * 3600 # seconds
    end

    # config だけでは reaper は動かない。start を呼ばないと ram / percent_usage の
    # 監視が一切行われず、閾値を超えても worker が回収されない。
    PumaWorkerKiller.start
  end

  on_restart do
    puts 'Refreshing Gemfile'
    ENV["BUNDLE_GEMFILE"] = "/var/www/deploys/portalshit/current/Gemfile"
  end

else
  # production は unix socket のみで待ち受ける。ここで TCP を開くと nginx を迂回して
  # 直接叩けてしまい、nginx 側のレート制限・同時接続制限がバイパスされる。
  port 3000

  stdout_redirect 'log/puma_access.log', 'log/puma_error.log', true
  workers 0
  prune_bundler
end

# SSE（/api/chat/messages）は応答完了までスレッドを 1 本占有する。スレッドは I/O 待ちで
# GVL を解放するので CPU 負荷はほぼ増えない。db/database.yml の pool はこの値以上にすること。
threads 2, 8
