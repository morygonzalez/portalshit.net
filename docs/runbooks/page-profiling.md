# 記事一覧・個別記事のプロファイリング

## 本番での取得

本番の共有設定 `/var/www/deploys/portalshit/shared/.env` で `PAGE_PROFILE_SAMPLE_RATE` に `0`〜`1` の割合を設定する。既定値と無効値は `0`。反映にはPumaの再起動が必要。GET のサンプリングは処理の開始時に行うため、高速な応答も比較対象に入る。トップページはこの設定にかかわらず全件を記録する。 [Puma の再起動手順](deploy.md#puma-の再起動) [トップページの集計手順](homepage-profiling.md)

対象はオリジンに到達したトップ、カテゴリー、タグ、個別記事の GET。Cloudflare のエッジキャッシュヒットは対象外。追加計測は有限の観測窓から始める。監視日報の対象3種では500ms以上が72件/日なので、10%のサンプリングでは同じ分布でも約7件/日しか見込めない。まず通常トラフィックで1時間、`1` で記録し、その間のCPU、PumaのRSS、ディスク使用量、Nginxの上流応答時間を前後の同等時間帯と確認する。余裕があれば通常トラフィックの時間帯を含めて24時間まで取得する。継続観測でログ量を抑える必要があれば `0.1` に下げ、少数のページや遅延が再発する時間帯は観測日数を延ばす。観測後は `0` に戻す。

ローカルの44行は平均658 B、最大809 B。1万件あたり約6.6 MB（非圧縮、トップページ分を除く）。Rubyの模擬計測では、通知購読を有効にした同じプロセスで、SQL通知30件、計測ブロック12回のリクエストを比較した。サンプルを計測してJSONを生成する差は約4〜10 µs/件だった。実ファイルへの出力、ログの競合、本番同時実行時の差はこの値に含まれない。

- 全ページ種別のプロファイルログは `/var/www/app/portalshit/log/puma_access.log` に `event: page_profile` のJSON Linesとして出力する。ローテーションで観測期間が分割されたら、期間をカバーするログをまとめて分析する。
- `timestamp` はUTC。 `page_type`、`status`、`format`、公開モデルから取った `path`、クエリ有無だけを示す `query` を記録する。未解決・非公開記事・一部リダイレクトのパスは `null`。汎用記事ルートで処理した404は `entry` に含まれる。Rackの外まで伝播した例外は `status: null`、`format: other` で比較する。例外の再送出前にSES通知が走る場合、通知時間も `total_ms` に含まれ得る。
- Cookie、IP、クエリ値、SQL本文、外部URL、記事本文、コメント内容は記録しない。公開パス以外の識別が必要な場合は集計値を用いる。
- `total_ms` はRackアプリ内の時間。Rackがレスポンスを返した後のボディ送信やNginx/Pumaの待ち時間は含まない。平均100ms以下、P95 250ms以下、P99 500ms以下はNginxの `upstream_response_time` で同時間帯に判定する。

## 集計

分析スクリプトには Puma のログをそのまま渡せる。旧形式の `homepage_profile ` 接頭辞付きレコードと、新しい `page_type: homepage` のJSON Linesを同じログ内で集計できる。別ホストで集計する場合は、対象期間のプロファイル行だけを抽出する。

```sh
grep -E '^(homepage_profile |\{.*"event"[[:space:]]*:[[:space:]]*"page_profile")' \
  /var/www/app/portalshit/log/puma_access.log > page-profiles.log
```

以下の日付は例。 `--path` はログ上の公開パスを使い、日本語タグはデコード後の表記で指定する。

```sh
rbenv exec bundle exec ruby bin/analyze_page_profiles.rb \
  --since 2026-12-30T15:00:00Z --until 2026-12-31T15:00:00Z \
  /var/www/app/portalshit/log/puma_access.log > page-profile-summary.jsonl

rbenv exec bundle exec ruby bin/analyze_page_profiles.rb \
  --path '/tags/プロダクトマネジメント' /var/www/app/portalshit/log/puma_access.log
```

- ページ種別・レスポンス形式・ステータス・クエリ有無ごとに集計する。 `speed` と `cache_name` が `null` の行が全体で、件数、平均、中央値、P95、P99、最大、500ms以上の件数・率が出る。パーセンタイルには nearest-rank を使う。サンプル率が1未満の場合、件数は記録された標本数。率を比較する際も標本数を確認する。
- `speed` の行で500ms未満と以上を比較する。キャッシュ別の行では一つのキャッシュの `hit`、`miss`、`hit+miss` を比較する。同じリクエストが複数行に入る。 `cache` のヒット率は参照件数に対する割合で、参照しなかったリクエストは分母に入らない。
- `metrics` には実SQLの件数・時間、ActiveRecordクエリキャッシュのヒット数、各フェーズの観測数・合計・平均が出る。SCHEMAイベントは除外。フェーズを通らなかったリクエストはその平均に入らない。
- `load_posts` は記事と関連の実ロードおよび `prepare_excerpts` を含む。 `prepare_excerpts` は本文メソッドの切替で、実際の加工は `list_excerpts` に現れる。KaminariのCOUNTは `pagination` に入り得る。 `layout` は描画ヘルパーが共通レイアウトをレンダリングする区間で、事前に描画済みの本文は `render_total` に含まれる。 `render_total`、レイアウト、カード、本文、メタデータ、SQL時間には重複がある。子フェーズやSQL時間を親に足さない。
- `search_modal` と `popular_articles` のキャッシュ状態は生成済みファイル参照の結果。関連・類似記事のフラグメント状態は、ブロックが実行された場合をmissとする。被リンクフラグメントは空結果も1時間キャッシュし、`referrers_lookup` はミス時にだけ記録する。`similar_entries_lookup` は類似記事のフラグメントを参照する前に実行する。
- `ogp_local_cards` は自サイトのカード解決。 `ogp_remote_cards` はリクエスト内キャッシュ確認、ワーカーの完了待ち、差し替えを含む経過時間。 `ogp_disk` はファイル参照、`ogp_request` はリクエスト内キャッシュの参照件数。 `ogp_network_attempts` は同期パスがURLの名前解決・公開先確認に進んだ件数で、HTTP通信の実行数や成功数とは異なる。期限切れカードのバックグラウンド更新はリクエストに計上しない。
- 実行計画は、ローカルMySQLに復元したデータで実際のSELECTに `EXPLAIN` を付けて確認する。カテゴリー一覧とCOUNT、タグ結合とCOUNT、被リンク、隣接記事、コメント件数と返信を対象に、キー、推定行数、`Using filesort` を比較する。本番での負荷試験や大規模DB操作は行わない。

調査結果と改善候補は [記事ページのパフォーマンス調査](../page-performance-investigation.md) を参照。
