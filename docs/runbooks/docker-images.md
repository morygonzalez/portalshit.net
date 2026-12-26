# Docker イメージの公開

## アプリ・本番バッチ用

Dockerfile の最終ステージがアプリ用イメージを作る。ルートの `Gemfile` と `Gemfile.lock`、プラグインの `Gemfile` に基づいて gem をインストールし、MeCab のユーザー辞書を同梱する。本番ではデプロイ時の辞書取り出しと cron のバッチ処理に使う。

リリース用のイメージを公開する場合は、デプロイ対象のコミットをチェックアウトし、Docker Hub にログインした状態で実行する。例ではコミット ID をタグにする。Compose や本番バッチの既定タグも更新する場合は、同じビルドに `--tag morygonzalez/portalshit:ruby-4.1.0` を追加する。

```sh
release_tag="$(git rev-parse --short HEAD)"
docker buildx build --platform linux/amd64 \
  --tag "morygonzalez/portalshit:$release_tag" --push .
```

公開されたイメージのダイジェストは、[本番デプロイ](deploy.md)の `BATCH_IMAGE_DIGEST` に使う。ローカル開発で Compose のアプリイメージを作り直す場合は `docker compose build app` を使う。

## CircleCI 用

CircleCI は Dockerfile の `ci` ステージを使う。このイメージには Ruby、Bundler、ネイティブ拡張のビルドに必要なツールが入る。アプリの gem は各ジョブで `Gemfile.lock` に従ってインストールするため、gem の更新だけなら CI イメージの再ビルドは不要。

CI イメージを更新するときは、[.circleci/config.yml](../../.circleci/config.yml) が新しいタグを参照する前に、そのタグのイメージを公開する。現行タグでのコマンドを示す。

```sh
docker buildx build --platform linux/amd64 --target ci \
  --tag morygonzalez/portalshit:ci-ruby-4.1.0 --push .
```
