# ローカル MySQL へのバックアップ復元

`bin/data_import` は、実行日の日付に対応する本番 DB バックアップをローカルの Compose 環境へ取り込む。取り込み前に、対象がローカルの `db` サービス内の `portalshit` データベースであることを確認する。

1. Docker Compose の `db` サービスを起動し、インポート先の `portalshit` データベースを用意する。S3 からダウンロードする場合は AWS CLI の `personal` プロファイルを設定しておく。
2. リポジトリのルートで `bin/data_import` を実行する。
3. 実行ログを確認し、ローカル DB で取り込んだデータを確認する。

`db/YYYY-MM-DD-portalshit.sql` が手元にある場合は再利用する。なければ S3 の `s3://backup.portalshit.net/database/` から実行日分の `.sql.gz` を取得し、展開する。インポートには `docker compose run` で起動した一時アプリコンテナの MySQL クライアントを使う。処理の最後に実行日と異なる日付のローカルバックアップを削除する。
