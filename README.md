# portal shit! (source code of https://portalshit.net)

[![CircleCI](https://circleci.com/gh/morygonzalez/portalshit.net/tree/portalshit.svg?style=svg)](https://circleci.com/gh/morygonzalez/portalshit.net/tree/portalshit)

## macOSでtantinyを読み込めない場合

`mis-aligned LINKEDIT string pool` エラーが発生する場合は、デバッグ情報を残してtantinyを再ビルドする。

```sh
CARGO_PROFILE_RELEASE_DEBUG=1 CARGO_PROFILE_RELEASE_STRIP=none rbenv exec gem pristine tantiny --version 0.4.2
```

RustのmacOS向けビルドに関する問題は [rust-lang/rust#157750](https://github.com/rust-lang/rust/issues/157750) を参照。

## 本番デプロイ時のバッチ用Dockerイメージ

本番の `app` ユーザーが Docker Hub からイメージを取得できるようになったら、デプロイ対象のコミットからビルドして公開したイメージのダイジェストを `published_digest` に入れて実行する。

```sh
BATCH_IMAGE_DIGEST="$published_digest" rbenv exec bundle exec cap production deploy
```

Capistrano は新しいリリースを公開する前に、イメージを取得し、リリースの `Gemfile.lock` と本番の MySQL 接続を検証する。cron はリリースに記録されたイメージを使う。ロールバックに備えて、旧リリースが参照するイメージも本番サーバーに保持する。

`BATCH_IMAGE_DIGEST` を省略したデプロイでは、サーバーにある従来の `morygonzalez/portalshit:ruby-4.0.10` を使う。

デプロイでは、新しいリリースを公開する前にテーマの Haml と SCSS から静的な 404 ページを生成する。手元で生成する場合は `rbenv exec bundle exec rake assets:build_404` を実行する。

# Copyright

Copyright (c) 2010 Masaki Komagata. See LICENSE for details.
