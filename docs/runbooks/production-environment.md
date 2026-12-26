# 本番環境

アプリケーションは `portalshit.net` の `app` ユーザー（ホームディレクトリ `/var/www/app`）で稼働する。Capistrano のデプロイ先は `/var/www/deploys/portalshit`。

## cron

ジョブを追加・変更するときは [config/crontab](../../config/crontab) を編集する。デプロイ時に `bin/install_crontab` が `app` ユーザーの crontab 内の portalshit 用ブロックを更新する。ジョブは `$BIN`（`/var/www/deploys/portalshit/current/bin`）を基準にスクリプトを呼び出す。

検索インデックスや類似記事の更新などは Docker で実行する。`bin/batch_container` はデプロイ済みリリースのコードと `.batch-image` に記録されたイメージを組み合わせる。記録がない場合は、サーバー上の `morygonzalez/portalshit:ruby-4.0.10` を使う。DB 設定、環境変数ファイル、検索インデックスはサーバーの共有ディレクトリからマウントする。

## 4xx 詳細集計

`bin/client_error_ranking` は従来の 404 / Other 4xx の URI ランキングに加え、`public/log-aggregation/client-error-detail-ranking-{today,yesterday,30-days}.txt` を生成する（30 日分は `bin/daily_stats_all` が公開する）。

詳細 TSV は `Status / Method / Path / Count` の順で、4xx の全件をステータスコード・HTTP メソッド・クエリ文字列を除いた URI 別に集計する。欠損したメソッド・パスは `(unknown)` として数える。従来のランキングと同様に静的ファイルや imageproxy を含むため、これらを除く Nginx Status Codes の合計とは一致しないことがある。同じ集計処理で `public/log-aggregation/client-error-summary-{today,yesterday,30-days}.txt` も生成する。サマリー TSV は `Status / Method / Count / Top Path (count)` の順で、ステータス・メソッド別の全件数と最多パス（同数なら C ロケールのパス順で先頭）を記録する。管理画面はサマリー TSV を取得してそのまま表示し、見出しのリンク先の詳細 TSV で全パスを確認できる。

デプロイ直後にサマリーがない期間は、対応する定期集計が実行されるまで管理画面の当該欄に集計結果が表示されない。

reCAPTCHA 検証に失敗した POST は 402 を返す。402 POST を閲覧エラーと区別して確認するために、この詳細集計を利用する。
