# 本番環境

アプリケーションは `portalshit.net` の `app` ユーザー（ホームディレクトリ `/var/www/app`）で稼働する。Capistrano のデプロイ先は `/var/www/deploys/portalshit`。

## cron

ジョブを追加・変更するときは [config/crontab](../../config/crontab) を編集する。デプロイ時に `bin/install_crontab` が `app` ユーザーの crontab 内の portalshit 用ブロックを更新する。ジョブは `$BIN`（`/var/www/deploys/portalshit/current/bin`）を基準にスクリプトを呼び出す。

検索インデックスや類似記事の更新などは Docker で実行する。`bin/batch_container` はデプロイ済みリリースのコードと `.batch-image` に記録されたイメージを組み合わせる。記録がない場合は、サーバー上の `morygonzalez/portalshit:ruby-4.1.0` を使う。DB 設定、環境変数ファイル、検索インデックスはサーバーの共有ディレクトリからマウントする。

### Webmention ジョブの有効化

`/var/www/deploys/portalshit/shared` に `webmention-verification.enabled` があると検証と著者メールが動く。`webmention-delivery.enabled` があると外部への送信が動く。各ファイルを削除すると次回以降の cron 実行を停止できる。すでに実行中のジョブは完了まで待つ。手動の Rake タスクにはこの制御が適用されない。

### Webmention の受信と検証

公開記事の `rel="webmention"` が示す `POST /webmention` は通知を DB に保存する。cron は5分ごとに最大20件を検証し、取得できなかった通知は間隔を空けて再試行する。手動実行にはリリースディレクトリで `rbenv exec bundle exec rake mentions:verify` を使う。検証済みの通知は管理画面のコメントメニュー内にある Webmentions で承認できる。 初めてリンクを確認した承認待ちの通知は記事の著者へ SES でメール送信する。送信失敗は `webmentions.log` に記録し、他の通知の検証は続行する。

公開前に [Webmention 用の Nginx 設定例](../../config/nginx-webmention.conf.example)を参考に、リクエスト頻度と本文サイズの上限を設定する。転送先を既存の Puma 設定に合わせ、`nginx -t` の成功後にリロードする。設定例の全体上限は毎分1件。初回と最大3回の再試行を含め、5分あたり20件の検証枠に収める。送信元サイトは公開 IPv4 アドレスを持つ必要がある。

### Webmention の送信

公開記事の保存時に外部リンクへの送信をキューへ積む。送信済みのリンクを削除した際も再通知する。cron は5分ごとに最大10件を処理し、受信先が対応していれば通知する。既存の送信失敗は Webmentions の「送信履歴」から再送できる。手動実行にはリリースディレクトリで `rbenv exec bundle exec rake mentions:deliver` を使う。

## 4xx 詳細集計

`bin/client_error_ranking` は従来の 404 / Other 4xx の URI ランキングに加え、`public/log-aggregation/client-error-detail-ranking-{today,yesterday,30-days}.txt` を生成する（30 日分は `bin/daily_stats_all` が公開する）。

詳細 TSV は `Status / Method / Path / Count` の順で、4xx の全件をステータスコード・HTTP メソッド・クエリ文字列を除いた URI 別に集計する。欠損したメソッド・パスは `(unknown)` として数える。従来のランキングと同様に静的ファイルや imageproxy を含むため、これらを除く Nginx Status Codes の合計とは一致しないことがある。同じ集計処理で `public/log-aggregation/client-error-summary-{today,yesterday,30-days}.txt` も生成する。サマリー TSV は `Status / Method / Count / Top Path (count)` の順で、ステータス・メソッド別の全件数と最多パス（同数なら C ロケールのパス順で先頭）を記録する。管理画面はサマリー TSV を取得してそのまま表示し、見出しのリンク先の詳細 TSV で全パスを確認できる。

デプロイ直後にサマリーがない期間は、対応する定期集計が実行されるまで管理画面の当該欄に集計結果が表示されない。

reCAPTCHA 検証に失敗した POST は 402 を返す。402 POST を閲覧エラーと区別して確認するために、この詳細集計を利用する。

## サーバーメトリクスと遅延・5xx集計

公開サイトの応答時間・遅延集計の仕様と運用手順は [Nginx 応答時間と Slow Requests](upstream-response-time.md) を参照する。

新しいサーバーメトリクスは `log/server-metrics/YYYY-MM-v3.tsv` に保存する。既存の月別ファイルと v2 は変更せず、管理画面/API は3形式を読み込む。CPU I/O Wait (`cpu_iowait`) と Steal (`cpu_steal`) は sysstat の直近サンプルから取得する百分率。旧ファイルや取得不能の値は `NA` として扱い、平均計算でゼロにしない。既存の 100-Idle には I/O Wait や Steal も含まれる。

`nginx-slow-requests-{today,yesterday,30-days}.txt` は Upstream Response Time が500ms以上のリクエストを同じログ抽出条件（管理画面、静的ファイルの既存除外パターン、imageproxy、チャット API を除外）で集計する。単一の数値として解析できる upstream_response_time のみ対象とし、再試行などの複数値は除外する。列は Status / Method / Path / Count / Avg(ms) / Max(ms)。件数の降順（同数なら最大値の降順）で上位100組を公開する。平均・最大は500ms以上の該当リクエストのみを対象とする。

`server-error-detail-ranking-{today,yesterday,30-days}.txt` はすべての5xxをステータス・メソッド・パス別に集計する（upstream_response_time の有無を問わない）。既存の4xx詳細と同じく静的ファイルや imageproxy も含む。どちらの詳細集計もクエリ文字列は除去し、欠損値は (unknown) とする。30日分は既存の夜間集計が期間ヘッダー付きで公開する。ヘッダーだけのファイルは該当リクエストなしを示す。

## 例外と 5xx の通知

Puma の Rack エントリーポイントでは、ExceptionNotifier → BadRequest → Sinatra の順にミドルウェアを配置する。Rack::BadRequest に該当するリクエスト解析例外は 400 に変換し、それ以外の未捕捉例外は SES に通知して再送出する。例外通知の本文ではリクエストを再解析せず、パス、メソッド、接続元、User-Agent、例外とバックトレースを記録する。クエリ、フォームパラメーター、Referer は記録しない。

例外通知の AWS 認証は Ruby SDK の標準認証情報チェーン（環境変数、共有 AWS 設定/認証情報、IAM ロール等）を使う。Option テーブルからの SES 認証情報取得は行わない。**デプロイ前に Puma の実行ユーザー・環境で SDK が有効な認証情報を取得できることと SES の送信権限を確認する。** cron の AWS CLI での送信実績だけでは Puma の環境での成功を保証しない。必要な場合は既存の共有 AWS 設定を参照できるようにするか、Puma のサービス環境で認証情報を設定する（秘密値はリポジトリに含めない）。

送信成功時は Puma エラーログに SES の message_id を、失敗時は例外クラスとエラーメッセージを記録する。SES の受付成功は受信箱への配信成功を保証しない。

bin/notify_errors はアプリケーションとは独立して、Nginx のアクセスログに記録されたすべての 5xx（静的ファイルも含む）を5分ごとにまとめて通知する。例外通知と重複する場合がある。Cloudflare のみが返したエラーなど、オリジンのログに記録されないエラーは対象外。--dry-run と --test はメール送信や読み取り位置の更新をしない。通知送信失敗時は読み取り位置を進めない。
