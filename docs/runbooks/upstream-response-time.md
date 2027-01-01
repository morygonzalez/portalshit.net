# Nginx 応答時間と Slow Requests

## データの流れ

`bin/request_time` は Nginx の LTSV アクセスログをローテーション済みのファイルも含めて読み、期間で抽出する。各行の LTSV フィールドを GNU awk で一度解析する。5分ごとに Today、0:05 に Yesterday、0:06 に Last 30 Days を更新する。Today と Yesterday は既存のシステム日付、30日集計は Asia/Tokyo の昨日までの完了済み30日を使い、時刻の区切りにはログに記録されたローカル時刻を使う。

`/admin/` は `public/_dashboard_snippet.html` を読み、ブラウザーが `/log-aggregation/` の集計済み TSV を取得する。Status Codes、5xx 詳細、通知、サーバーメトリクスはそれぞれの収集経路を持つ。

## Muse が取得するファイル

期間ごとに以下の URL を取得する。`{period}` は `today`、`yesterday`、`30-days` のいずれか。

- `/log-aggregation/nginx-request-time-by-scope-{period}.txt`
- `/log-aggregation/nginx-slow-requests-by-scope-{period}.txt`

どちらもタブ区切り。先頭行は `Period / 期間名 / 開始日 / 終了日 / 集計開始時刻（UTC、ISO 8601）`。次の行が列見出し。失敗時は前回のファイルが残るため、期間と時刻を確認する。複数のファイルを突き合わせる場合は期間と開始時刻が一致する組を使う。既存の `nginx-request-time-*.txt` と `nginx-slow-requests-*.txt` も引き続き提供する。

| 列 | 意味 |
|---|---|
| Scope | `public`、`admin`、`ai_generation`、`all` |
| Bucket | 時間帯 `HH:00`、日付 `YYYY-MM-DD`、期間累計 `ALL` |
| Coverage | `observed` は元ログ行を確認、`missing` はその枠の元ログ行がない、`partial` は元ログ行のない枠が含まれる期間累計 |
| Count | 計測対象件数 |
| Avg(ms), Med(ms), P95(ms), P99(ms), Max(ms) | ミリ秒。中央値は中央の1件または中央2件の平均。P95・P99 は nearest rank |
| SlowCount | 単一の応答時間が500ms以上の件数 |
| SlowRate(%) | SlowCount ÷ Count × 100。小数6桁 |
| SlowSum(ms), SlowAvg(ms), SlowMax(ms) | 遅延リクエストの合計・平均・最大 |

`NA` は欠測または算出不能。元ログを確認した枠で該当区分が0件なら Count と SlowCount は0、応答時間と発生率は NA。ログ行のない枠は0件と判断できないため欠測とする。ログ行の存在で記録の連続性までは保証できない。`partial` の数値は取得できたサンプルに限る。新しいファイルが未生成の場合は HTTP 404 になる。

Slow Requests は Scope、Status、Method、Path、Count、Avg(ms)、Max(ms) の順。Path からクエリを除去する。件数、最大の降順で区分ごとに最大100組。遅延の集計値はこの上限を適用する前に算出する。

## 分類と互換性

- upstream が `-` の行、既存パターンに一致する静的ファイル、`/imageproxy/`、`/api/chat/` を除外する。旧パターンでは検索クエリの末尾が `.js` などの場合も除外される。
- クエリを除いたパスが `/admin/generated_tags` または `/admin/summaries` の POST は AI Generation。そのほかの `/admin` と配下は Admin。残りは Public。`POST /admin/activities` はタイトル生成を含むアップロード処理として Admin に入る。
- upstream に複数値がある場合は、従来の数値変換と同じく先頭の数値を応答時間集計に使う。Slow Requests は単一数値の行を数える。解析不能な計測行があれば件数のみ標準エラーに記録し、その実行の公開を中止する。
- 区分・枠ごとに実測値の度数を持つ。累計の分位点は結合した度数から求める。Public の目標は平均200ms以下、P95 250ms以下、P99 500ms以下。P99 が1,000msを超える場合が異常基準。

## デプロイ・確認・ロールバック

通常のデプロイ手順に従う。次の定期実行後に、3期間の新旧 TSV、期間・時刻、All と3区分の件数の一致、管理画面の Public 初期表示と切り替えを確認する。30日分の日次ジョブを手動実行する場合は、ほかの夜間集計も動く点を考慮する。

保存済みアクセスログからの日別再集計は `LOG_AGGREGATION_OUTPUT_DIR` を新規作業ディレクトリに設定し、`bin/request_time YYYY-MM-DD` で行える。期間指定の再集計には `REPORT_30_DAY_START_DATE` と `REPORT_30_DAY_END_DATE` を設定して `bin/request_time all` を実行する。ステージング出力を検証してから公開する。元ログがない期間は欠測とする。本番での大規模な再集計は、ログ量・CPU・メモリ・I/Oを確認して別途承認を得る。

問題があれば通常のデプロイ手順で前のリリースへ戻し、管理画面と次回の定期集計を確認する。集計先は共有ディレクトリなので、旧版へ戻したあとも前回生成の区分別 TSV が残る。公開状態を戻す必要があれば、新規 TSV を退避し、旧 TSV と元ログを保持する。

- [本番デプロイ](deploy.md)
- [本番環境と cron](production-environment.md)

## ローカルでの検証

`bash bin/test_monitoring_metrics` で分類、旧応答時間 TSV との比較、欠測、遅延指標、日付境界と5xx件数を確認する。

900,000行・30日分の合成LTSVを使い、ローカルの GNU awk 5.3.2 で旧版の応答時間・遅延集計と新版の区分別集計を比較した。集計部分の実行時間は旧版4.18〜4.48秒、新版4.38〜4.42秒。追加計測での最大RSSは旧版228.9 MiB、新版13.7 MiB。旧形式の応答時間TSVは一致した。この測定にはログの展開、公開ファイルへの書き込み処理、ランキングの外部ソートを含めていない。度数分布のメモリ使用量は、時間枠ごとの異なる応答時間の数に依存する。
