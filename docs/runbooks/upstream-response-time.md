# Nginx 応答時間と Slow Requests

`bin/request_time` はローテーション済みのファイルを含む Nginx のアクセスログを読み、公開サイトの応答時間と500ms以上のリクエストを集計する。`/admin` とその配下（AI生成APIを含む）、静的ファイル、imageproxy、Dify チャット API、upstream が `-` の行は対象外。Status Codes と5xx監視はそれぞれの収集経路を使う。

管理画面の表示と見出しのリンクは以下の TSV を参照する。更新日時はファイルの HTTP `Last-Modified` を表示する。Muse も同じ URL を参照できる。

- `/log-aggregation/nginx-request-time-{period}.txt`
- `/log-aggregation/nginx-slow-requests-{period}.txt`

`{period}` は `today`、`yesterday`、`30-days`。Today は5分ごと、Yesterday は0:05、Last 30 Days は0:06に更新する。30日分は Asia/Tokyo の昨日までの30日を対象にし、先頭行に開始日と終了日を記録する。

応答時間の列は Hour / Avg(ms) / Med(ms) / P95(ms) / P99(ms) / Max(ms) / Count。30日分の先頭列は Date。行名 `ALL` は表示期間内の公開リクエストの合計。応答時間の度数分布から中央値と分位点を求める。複数の upstream 値がある場合は先頭の数値を使う。

Slow Requests の列は Status / Method / Path / Count / Avg(ms) / Max(ms)。単一の upstream 値が500ms以上のリクエストを対象に、クエリ文字列を除いたパスで集計する。件数、最大値の降順で上位100組を公開する。

同じ URL でも切り替え前のファイルには管理画面のリクエストが含まれる。各期間の次回更新後に公開サイトの数値へ切り替わる。切り替え前後の数値を比較する際は対象範囲を確認する。以前の `*-by-scope-*.txt` は定期更新を終了する。

通常の [本番デプロイ手順](deploy.md) に従う。次の定期実行後に、見出しの URL、更新日時、公開サイトの件数を確認する。ロールバックで旧リリースに戻す場合も、定期実行後に TSV の集計対象とファイル更新日時を確認する。
