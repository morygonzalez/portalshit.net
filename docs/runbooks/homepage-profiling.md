# トップページの計測と Hatena ランキング更新

## 計測

本番の GET / のオリジン処理を全件計測し、Puma の標準出力ログ
`/var/www/app/portalshit/log/puma_access.log` に、`event` が `page_profile`、
`page_type` が `homepage`、`path` が `/` のJSONを1行出力する。
Cookie、IP、SQL 本文、クエリパラメータの値は記録しない。

- `total_ms`: Rack アプリ呼び出しの経過時間（レスポンスボディ送信、Nginx の待ち時間、Cloudflare は含まない）。
- `sql_count` / `sql_ms`: 同じスレッド・Fiber での SQL 呼び出し件数・時間（クエリキャッシュと SCHEMA を除外）。
- `phases_ms`: 記事ロード、On This Day 検索、HTML 全体、記事カード、人気記事・検索モーダルの描画。
- `cache`: `popular_articles` と `search_modal` のキャッシュ参照結果（hit/miss）。
  `popular_articles_stale` と `search_modal_stale` は、ヒットしたファイルの更新から
  1時間以上経過していれば `true`。古いキャッシュもヒット件数に含める。
- `format` / `status` / `query`: HTML・Markdown、レスポンスステータス、クエリ文字列有無。

描画全体と部分描画、SQL 時間は重複するので合算しない。
通常のトップページは status=200、format=html、query=false に絞って比較する。
Cloudflare のキャッシュヒットはオリジンに到達せず計測対象外。

```sh
rbenv exec bundle exec ruby bin/analyze_page_profiles.rb --path / \
  /var/www/app/portalshit/log/puma_access.log
```

集計スクリプトは、切り替え前の `homepage_profile ` 接頭辞付きログもトップページの記録として集計する。

## Hatena ランキング

Web リクエストは共有キャッシュ `tmp/popular_entries/hatena-bookmark.cache` のみを参照。
cron は毎時13分に RSS を取得し、成功時にファイルをアトミックに置き換える。
失敗時は古いキャッシュを維持する。ログは
`/var/www/app/portalshit/log/hatena_bookmarks.log`。
既存キャッシュは互換形式のため移行不要。新規環境やキャッシュがない場合は
人気記事のフラグメントが生成される前に次のコマンドで初期化する。

```sh
cd /var/www/deploys/portalshit/current
bin/refresh_hatena_bookmarks
```

キャッシュがない場合、Web の Hatena ランキングは空になる。人気記事の事前生成は失敗を
記録し、生成済みの HTML を保持する。Hatena の更新結果は次回の人気記事キャッシュ更新時に反映する。
Dify の同期時もランキングが空ならエラーとし、既存ドキュメントを上書きしない。
cron の設定はデプロイ時に `bin/install_crontab` が反映する。

## 人気記事と検索キーワードの初期化・更新

デプロイ後、初回や手動更新が必要なときに `app` ユーザーで実行する。
アクセスランキングと検索キーワードランキングの集計ファイル、Hatena キャッシュ、
Tantiny インデックスが生成済みであることを確認する。

```sh
cd /var/www/deploys/portalshit/current
bin/refresh_homepage_caches
```

Capistrano が共有する `tmp/generated_fragments` にロケール別の HTML と共通の
キーワード一覧を保存する。デプロイ時も前回のファイルを引き続き使う。
初期化前に人気記事キャッシュがなければ通常の描画を試みる。キーワード一覧が
なければ、全ページの検索モーダルを人気キーワードなしで表示する。

cron は毎時18分に、1コンテナで人気記事、検索キーワードの順に処理する。
メモリ上限・メモリと Swap の合計上限は384 MB。実行枠は既存ジョブの開始時刻と
ずらしている。検索インデックスの再構築中はキーワード集計をスキップする。
更新中・失敗時は対象ファイルの前回の内容を配信する。

cron のログは `/var/www/app/portalshit/log/homepage_caches.log`。
ロケール別の `popular_articles[ロケール] refreshed` と
`popular_keywords refreshed` を確認する。`failed` が続く場合はログの例外、
元データ・共有ディレクトリの有無と権限、コンテナの終了コードを確認し、
原因を解消してから手動で再実行する。終了コード137のときはメモリ上限による
強制終了の有無を確認する。

カテゴリー・タグ・個別記事とまとめて集計する場合は [記事一覧・個別記事のプロファイリング](page-profiling.md) を参照。
