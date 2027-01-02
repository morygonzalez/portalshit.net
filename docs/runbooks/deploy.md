# 本番デプロイ

本番デプロイの依頼を受け、対象の変更が承認されたら実行する。

1. `git status` で作業ツリーとブランチを確認する。Capistrano は [config/deploy.rb](../../config/deploy.rb) でチェックアウト中のブランチ名を取得し、設定されたリモートからそのブランチをデプロイする。
2. デプロイするコミットがリモートの対象ブランチにあることを確認する。未プッシュの場合は対象ブランチをプッシュする。
3. [更新の基準](docker-images.md)に該当するときだけイメージをビルドして公開する。既存のイメージを再利用する場合も、対象リリースに合うダイジェストを確認する。
4. 以下の手順でデプロイし、Capistrano の結果と公開サイトの変更箇所を確認する。

## 現行のデプロイ手順

本番の `app` ユーザーが Docker Hub から取得できる場合は、公開時のダイジェストを使う。現在のタグが指すイメージを使う場合は次のコマンドで確認できる。

```sh
docker buildx imagetools inspect morygonzalez/portalshit:ruby-4.1.0
```

`Digest` 欄の値（`sha256:` から始まる文字列）を `published_digest` に設定して実行する。

```sh
BATCH_IMAGE_DIGEST="$published_digest" rbenv exec bundle exec cap production deploy
```

Capistrano は指定されたイメージを取得し、MeCab のユーザー辞書を取り出す。公開前に `bundle check` と本番 MySQL への接続を確認し、成功したらリリースの `.batch-image` にダイジェスト付きの参照を記録する。

現行実装で `BATCH_IMAGE_DIGEST` を省略すると、これらの検証と記録を省略し、サーバー上の `ruby-4.1.0` タグを使う。同じタグを Docker Hub で更新しても、サーバーのイメージは自動更新されない。

## 自動化後の運用方針（未実装）

`BATCH_IMAGE_DIGEST` の手動指定を廃止し、通常の `rbenv exec bundle exec cap production deploy` で Capistrano が対象の `ruby-<Ruby バージョン>` を取得する。取得時にダイジェストを確定し、同じイメージで辞書の取り出しと検証を行う。成功したら `.batch-image` に記録する。ロールバック時は戻し先の記録を使う。

## Webmention の初回デプロイ

1. 本番 DB の復元コピーにマイグレーションを適用し、`mentions:rebuild` と `mentions:compare` を実行する。再構築の所要時間を測り、差分に有効な被リンクの取りこぼしがないか確認する。送信キューの件数が増えないことも確認する。
2. 本番 DB のバックアップと現行リリースの `REVISION` を確認する。Nginx で `/webmention` を一時的に閉じ、検証・送信ジョブの有効化ファイルがないことを確認する。記事編集と記事を書き換えるバッチを一時停止する。
3. `REBUILD_INTERNAL_MENTIONS=1 BATCH_IMAGE_DIGEST="$published_digest" rbenv exec bundle exec cap production deploy` を実行する。新リリースのマイグレーションと被リンクの再構築が成功してから `current` が切り替わる。Puma、トップページ、既存の被リンクがある記事、管理画面を確認して記事編集を再開する。
4. Nginx の受信制限を `nginx -t` で検証してから反映し、受信を開ける。検証ジョブだけを有効にし、管理下の外部ページから通知して受信、検証、著者メール、承認後の表示を確認する。再通知で著者メールが重複しないことも確認する。
5. 管理画面で待機中の送信先を確認してから送信ジョブを有効にする。管理下の受信先で通知とリンク削除時の再通知を確認する。各キューの待機時間、失敗件数、SES のエラー、`referrers_lookup` を観測する。

ロールバック時は送信ジョブ、検証ジョブ、公開受信の順に停止し、旧リリースへ戻す。追加した DB テーブルと既存のキューは保持する。再開前にキューの内容を確認する。初回リリース確認後に Capistrano の再構築フックを削除する。公開前のマイグレーションと手動の再構築タスクは残す。

## Puma の再起動

通常のデプロイには DB マイグレーションと Puma の再起動が含まれる。本番でマイグレーションだけを手動実行した後に Puma を再起動する場合は、次を実行する。

```sh
ssh app@portalshit.net '/bin/systemctl --user restart portalshit_puma_production'
```
