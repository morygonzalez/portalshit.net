# 本番環境

アプリケーションは `portalshit.net` の `app` ユーザー（ホームディレクトリ `/var/www/app`）で稼働する。Capistrano のデプロイ先は `/var/www/deploys/portalshit`。

## cron

ジョブを追加・変更するときは [config/crontab](../../config/crontab) を編集する。デプロイ時に `bin/install_crontab` が `app` ユーザーの crontab 内の portalshit 用ブロックを更新する。ジョブは `$BIN`（`/var/www/deploys/portalshit/current/bin`）を基準にスクリプトを呼び出す。

検索インデックスや類似記事の更新などは Docker で実行する。`bin/batch_container` はデプロイ済みリリースのコードと `.batch-image` に記録されたイメージを組み合わせる。記録がない場合は、サーバー上の `morygonzalez/portalshit:ruby-4.0.10` を使う。DB 設定、環境変数ファイル、検索インデックスはサーバーの共有ディレクトリからマウントする。
