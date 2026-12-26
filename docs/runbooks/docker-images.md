# Docker イメージの運用

`morygonzalez/portalshit` のアプリと CI で公開するタグは、Ruby のバージョンごとに次の 2 種類とする。同じ Ruby で依存関係を更新するときは、該当するタグを更新する。コミット ID や検証名を付けたタグ、`latest` は公開しない。

| タグ | 用途 | Dockerfile のステージ |
| --- | --- | --- |
| `ruby-4.1.0` | 本番バッチ、デプロイ時の辞書生成、ローカルの Compose | `runtime` |
| `ci-ruby-4.1.0` | CircleCI | `ci` |

## ビルドが必要な変更

本番バッチはデプロイ済みのコードを、Compose は作業ツリーを `/app` にマウントする。実行環境が同じなら、複数のリリースで同じイメージを使える。CircleCI はジョブごとに gem をインストールする。

| 変更内容 | 更新するイメージ |
| --- | --- |
| Ruby、Bundler、Rust、共通の OS パッケージ | アプリと CI |
| ルートやプラグインの gem 依存関係、`Gemfile.lock` の gem バージョン | アプリ |
| MeCab のユーザー辞書用 CSV、`docker-entrypoint.sh`、実行時専用の OS パッケージ | アプリ |
| マウントされる Ruby コード、Haml、CSS、JavaScript のみ | 原則不要 |

デプロイ時の辞書取り出しではイメージ内の CSV を使う。`userdic.dic` がなければ [docker-entrypoint.sh](../../docker-entrypoint.sh) が生成する。

## 公開手順

公開する変更をチェックアウトし、作業ツリーを確認して Docker Hub にログインする。リポジトリのルートで更新対象のコマンドだけを実行する。Ruby を更新するときは、[CircleCI の設定](../../.circleci/config.yml) が新しいタグを参照する前に CI イメージを公開する。

### アプリ・本番バッチ用

```sh
docker buildx build --platform linux/amd64 \
  --tag morygonzalez/portalshit:ruby-4.1.0 --push .
```

同じタグでも公開のたびに参照先が変わり得る。本番で使うダイジェストは[デプロイ手順](deploy.md)に従って固定する。

### CircleCI 用

```sh
docker buildx build --platform linux/amd64 --target ci \
  --tag morygonzalez/portalshit:ci-ruby-4.1.0 --push .
```

## 保持と削除

- **Mac** では開発中の Ruby 用イメージと、停止済みを含むコンテナが参照するイメージを残す。一時検証はローカルで行い、終了後に検証用タグを削除する。再取得が必要なものは Docker Hub に同じダイジェストがあることを確認する。
- **VPS** では現行とロールバック対象の各リリースの `.batch-image` を確認し、記録されたイメージを残す。記録がない旧リリースは、そのリリースの `bin/batch_container` が指定するタグも残す。cron は `--pull=never` で起動するため、タグや稼働中のコンテナがなくても必要なイメージがある。VPS での一括削除は避ける。
- **Docker Hub** では現行の 2 種類と移行・復旧に必要な旧バージョンを残す。タグを更新する前に、旧ダイジェストを使うリリースの復旧に必要なイメージが確保されているか確認する。ダイジェストの記録だけでは、レジストリから削除されたイメージを復元できない。
