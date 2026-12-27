# 本番環境

アプリケーションは `portalshit.net` の `app` ユーザー（ホームディレクトリ `/var/www/app`）で稼働する。Capistrano のデプロイ先は `/var/www/deploys/portalshit`。

## cron

ジョブを追加・変更するときは [config/crontab](../../config/crontab) を編集する。デプロイ時に `bin/install_crontab` が `app` ユーザーの crontab 内の portalshit 用ブロックを更新する。ジョブは `$BIN`（`/var/www/deploys/portalshit/current/bin`）を基準にスクリプトを呼び出す。

検索インデックスや類似記事の更新などは Docker で実行する。`bin/batch_container` はデプロイ済みリリースのコードと `.batch-image` に記録されたイメージを組み合わせる。記録がない場合は、サーバー上の `morygonzalez/portalshit:ruby-4.1.0` を使う。DB 設定、環境変数ファイル、検索インデックスはサーバーの共有ディレクトリからマウントする。

## 4xx 詳細集計

`bin/client_error_ranking` は従来の 404 / Other 4xx の URI ランキングに加え、`public/log-aggregation/client-error-detail-ranking-{today,yesterday,30-days}.txt` を生成する（30 日分は `bin/daily_stats_all` が公開する）。

詳細 TSV は `Status / Method / Path / Count` の順で、4xx の全件をステータスコード・HTTP メソッド・クエリ文字列を除いた URI 別に集計する。欠損したメソッド・パスは `(unknown)` として数える。従来のランキングと同様に静的ファイルや imageproxy を含むため、これらを除く Nginx Status Codes の合計とは一致しないことがある。同じ集計処理で `public/log-aggregation/client-error-summary-{today,yesterday,30-days}.txt` も生成する。サマリー TSV は `Status / Method / Count / Top Path (count)` の順で、ステータス・メソッド別の全件数と最多パス（同数なら C ロケールのパス順で先頭）を記録する。管理画面はサマリー TSV を取得してそのまま表示し、見出しのリンク先の詳細 TSV で全パスを確認できる。

デプロイ直後にサマリーがない期間は、対応する定期集計が実行されるまで管理画面の当該欄に集計結果が表示されない。

reCAPTCHA 検証に失敗した POST は 402 を返す。402 POST を閲覧エラーと区別して確認するために、この詳細集計を利用する。

## サーバーメトリクスと遅延・5xx集計

新しいサーバーメトリクスは `log/server-metrics/YYYY-MM-v3.tsv` に保存する。既存の月別ファイルと v2 は変更せず、管理画面/API は3形式を読み込む。CPU I/O Wait (`cpu_iowait`) と Steal (`cpu_steal`) は sysstat の直近サンプルから取得する百分率。旧ファイルや取得不能の値は `NA` として扱い、平均計算でゼロにしない。既存の 100-Idle には I/O Wait や Steal も含まれる。

`nginx-slow-requests-{today,yesterday,30-days}.txt` は Upstream Response Time が500ms以上のリクエストを同じログ抽出条件（静的ファイルの既存除外パターン、imageproxy、チャット API を除外）で集計する。単一の数値として解析できる upstream_response_time のみ対象とし、再試行などの複数値は除外する。列は Status / Method / Path / Count / Avg(ms) / Max(ms)。件数の降順（同数なら最大値の降順）で上位100組を公開する。平均・最大は500ms以上の該当リクエストのみを対象とする。

`server-error-detail-ranking-{today,yesterday,30-days}.txt` はすべての5xxをステータス・メソッド・パス別に集計する（upstream_response_time の有無を問わない）。既存の4xx詳細と同じく静的ファイルや imageproxy も含む。どちらの詳細集計もクエリ文字列は除去し、欠損値は (unknown) とする。30日分は既存の夜間集計が期間ヘッダー付きで公開する。ヘッダーだけのファイルは該当リクエストなしを示す。

`bin/notify_errors` は502/504を通知し、500はアプリ側の例外通知に委ねている。したがって、5xx詳細に500が記録されても通知メールが必ず発生するわけではない。
