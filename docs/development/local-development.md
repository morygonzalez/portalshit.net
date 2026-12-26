# ローカル開発環境

リポジトリのルートで `docker compose up -d` を実行し、`http://localhost:3000/` を開く。

- `app` は `morygonzalez/portalshit:ruby-4.1.0` を使い、`bundle exec puma` で起動する。作業ツリーはコンテナ内の `/app` にマウントされる。
- `db` は MySQL 9 を使う。データは Compose の名前付きボリュームに保存される。
- Sinatra のリローダーは開発モードで有効になる。変更が反映されない場合は `docker compose restart app` で Puma を再起動する。

[本番バッチと共用するイメージ](../runbooks/docker-images.md)の更新を取り込むには、`docker compose pull app` の後に `docker compose up -d app` を実行する。手元の依存関係を試す場合は `docker compose build app` で同じローカルタグを更新できる。

## 翻訳を確認する

アプリ・プラグイン・テーマの `i18n/*.yml` を編集したら、Puma を再起動して I18n のキャッシュを更新する。

```sh
docker compose restart app
docker compose ps
```

変更した画面を対象言語で開き、該当する文言を確認する。トップページの日本語レスポンスで翻訳エラーを探す例を示す。

```sh
curl -fsS -H 'Accept-Language: ja' http://localhost:3000/ |
  rg -o 'translation missing[^<]*'
```
