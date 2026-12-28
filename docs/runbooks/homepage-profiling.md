# トップページの計測と Hatena ランキング更新

## 計測

本番の GET / のオリジン処理を全件計測し、Puma の標準出力ログ
`/var/www/app/portalshit/log/puma_access.log` に `homepage_profile ` で始まる
JSON 1 行を出力する。Cookie、IP、SQL 本文、クエリパラメータの値は記録しない。

- `total_ms`: Rack アプリ呼び出しの経過時間（レスポンスボディ送信、Nginx の待ち時間、Cloudflare は含まない）。
- `sql_count` / `sql_ms`: 同じスレッド・Fiber での SQL 呼び出し件数・時間（クエリキャッシュと SCHEMA を除外）。
- `phases_ms`: 記事ロード、On This Day 検索、HTML 全体、記事カード、人気記事・検索モーダルの描画。
- `cache`: フラグメントのブロック実行有無（miss/hit）。
- `format` / `status` / `query`: HTML・Markdown、レスポンスステータス、クエリ文字列有無。

描画全体と部分描画、SQL 時間は重複するので合算しない。
通常のトップページは status=200、format=html、query=false に絞って比較する。
Cloudflare のキャッシュヒットはオリジンに到達せず計測対象外。

```sh
grep '^homepage_profile ' /var/www/app/portalshit/log/puma_access.log | sed 's/^homepage_profile //'
```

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

キャッシュがない場合、Hatena ランキングは空になる。他のコンテンツは通常通り表示する。
既存の人気記事フラグメントの TTL は1時間なので、ランキング更新の反映には最大約1時間かかる。
Dify の同期時もランキングが空ならエラーとし、既存ドキュメントを上書きしない。
cron の設定はデプロイ時に `bin/install_crontab` が反映する。
