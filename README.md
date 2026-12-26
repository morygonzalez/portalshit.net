# portal shit! (source code of https://portalshit.net)

[![CircleCI](https://circleci.com/gh/morygonzalez/portalshit.net/tree/portalshit.svg?style=svg)](https://circleci.com/gh/morygonzalez/portalshit.net/tree/portalshit)

## macOSでtantinyを読み込めない場合

`mis-aligned LINKEDIT string pool` エラーが発生する場合は、デバッグ情報を残してtantinyを再ビルドする。

```sh
CARGO_PROFILE_RELEASE_DEBUG=1 CARGO_PROFILE_RELEASE_STRIP=none rbenv exec gem pristine tantiny --version 0.4.2
```

RustのmacOS向けビルドに関する問題は [rust-lang/rust#157750](https://github.com/rust-lang/rust/issues/157750) を参照。

## 本番デプロイ時のバッチ用Dockerイメージ

本番バッチと Compose は `ruby-<Ruby バージョン>`、CircleCI は `ci-ruby-<Ruby バージョン>` を使う。実行環境に変更がなければ、デプロイ時に既存のイメージを再利用する。

[イメージの更新・公開・削除の基準](docs/runbooks/docker-images.md)と[本番デプロイ時のダイジェスト指定](docs/runbooks/deploy.md)を参照。

デプロイでは、新しいリリースを公開する前にテーマの Haml と SCSS から静的な 404 ページを生成する。手元で生成する場合は `rbenv exec bundle exec rake assets:build_404` を実行する。

# Copyright

Copyright (c) 2010 Masaki Komagata. See LICENSE for details.
