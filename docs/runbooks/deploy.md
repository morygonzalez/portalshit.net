# 本番デプロイ

本番デプロイの依頼を受け、対象の変更が承認されたら実行する。

1. `git status` で作業ツリーとブランチを確認する。Capistrano は [config/deploy.rb](../../config/deploy.rb) でチェックアウト中のブランチ名を取得し、設定されたリモートからそのブランチをデプロイする。
2. デプロイするコミットがリモートの対象ブランチにあることを確認する。未プッシュの場合は対象ブランチをプッシュする。
3. バッチ用イメージをリリースに固定する場合は、デプロイするコミットから[イメージを公開](docker-images.md)し、[README の手順](../../README.md#本番デプロイ時のバッチ用dockerイメージ)に従って `BATCH_IMAGE_DIGEST` を指定する。既存の本番タグを使う場合は `rbenv exec bundle exec cap production deploy` を実行する。
4. Capistrano の結果を確認し、公開サイトの変更箇所を確認する。

通常のデプロイには DB マイグレーションと Puma の再起動が含まれる。本番でマイグレーションだけを手動実行した後に Puma を再起動する場合は、次を実行する。

```sh
ssh app@portalshit.net '/bin/systemctl --user restart portalshit_puma_production'
```
