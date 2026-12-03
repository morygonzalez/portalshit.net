# Cloudflare プロキシへの移行

サイトと管理画面・チャット API・imageproxy を確認できる時間帯に作業する。
Cloudflare の設定を確認するまでは、既存の IP 単位の制限を本番から外さない。
Cloudflare Free のレート制限ルール数には限りがあり、チャットと通常ページの
制限を現在と同じ条件で再現できるとは限らない。

## Cloudflare 移行時の Nginx 変更（履歴）

以下は移行時に行った変更の記録。Puma 向けの IP 制限を復活させる場合は
「Puma 向けの IP レート制限」の手順を使う。

- `/etc/nginx/sites-available/portalshit.conf` の `if ($blocked_ips) { return 444; }` を削除する。
- 同ファイルの `limit_req zone=puma_flood`、`limit_req zone=chat_messages`、
  `limit_req zone=chat_api`、`limit_conn chat_conn` の行を削除する。
- `limit_conn chat_conn_global 4;` と `limit_req zone=crawler_rate_limit` は残す。
  不審なパスや User-Agent の遮断と既存の proxy 設定も残す。
- `/etc/nginx/conf.d/puma_rate_limit.conf` の `puma_flood` の定義を削除する。
- `/etc/nginx/conf.d/chat-rate-limit.conf` の `chat_api`、`chat_messages`、
  `chat_conn` の定義を削除し、`chat_conn_global` と `limit_conn_status` を残す。
- `/etc/nginx/conf.d/nginx-abuse-block.conf` の `$blocked_ips` 定義を削除する。
  他に利用している server がないことを事前に確認する。
- `sudo nginx -t` に成功したら `sudo systemctl reload nginx` を実行する。
  失敗した場合はバックアップを戻し、再度テストする。

デプロイ前に現行 cron の `update_abuse_blocks` を無効化する。新しいリリースの
`config/crontab` は同ジョブを含まない。既存の `/etc/nginx/blocked_ips.conf` や
共有ディレクトリの履歴、公開済み集計ファイルは自動削除されない。必要に応じて
バックアップ・保管方針を決めた上で別途整理する。

## 検証

- Cloudflare の DNS レコード・TLS、オリジンへの直接アクセスの扱いを確認する。
- 記事、管理画面、Atom、imageproxy、チャットのストリーミングを確認する。
- 通常ページとチャットの制限が期待どおりに働くこと、正常な利用が遮断されないことを確認する。
- CDN のキャッシュや遮断により、Nginx のログ集計には届かないリクエストがある。
  IP 復元を設定しない場合、Cloudflare 経由の行の `remote_addr` は Cloudflare 側の IP になる。

## Puma 向けの IP レート制限

`location @puma` で、送信元 IP ごとの平均を毎秒3件に制限する。短時間の超過は
`burst=12 delay=6` で最大2秒待たせ、バースト枠を超えたリクエストには 429 を返す。
この経路には動的な記事や検索が含まれる。静的ファイル、Atom、imageproxy、
チャットなどの専用 location にもそれぞれの処理があるため、この制限は `@puma` に置く。

1. `/etc/nginx/conf.d/puma_rate_limit.conf`、`/etc/nginx/sites-available/portalshit.conf`、
   `/etc/nginx/conf.d/log_format.conf` を退避する。
2. リポジトリのルートから、Cloudflare の IP 範囲を Nginx の2種類の設定に変換する。
   生成したファイルと設定例を root 所有で配置する。

   ```sh
   config_dir=$(mktemp -d)
   awk 'NF && $1 !~ /^#/ {print "set_real_ip_from " $1 ";"}' bin/conf/cloudflare_ips.txt \
     > "$config_dir/portalshit-cloudflare-realip.conf"
   awk 'NF && $1 !~ /^#/ {print $1 " 1;"}' bin/conf/cloudflare_ips.txt \
     > "$config_dir/portalshit-cloudflare-geo.conf"
   sudo install -o root -g root -m 0644 "$config_dir"/portalshit-cloudflare-*.conf /etc/nginx/snippets/
   sudo install -o root -g root -m 0644 config/nginx-puma-rate-limit.conf.example \
     /etc/nginx/conf.d/puma_rate_limit.conf
   rm -r "$config_dir"
   ```

3. `portalshit.net` の HTTPS `server` に次の2行を追加する。直接接続では接続元 IP を
   使う。Cloudflare を経由して実 IP を復元できなかった場合は、この IP 制限の対象から外れる。

   ```nginx
   include /etc/nginx/snippets/portalshit-cloudflare-realip.conf;
   real_ip_header CF-Connecting-IP;
   ```

4. 同じ `server` の `location @puma` に `limit_req zone=puma_flood burst=12 delay=6;` を
   追加する。既存の `limit_req zone=crawler_rate_limit burst=8;` と
   `limit_req_status 429;` は同じ location に置く。
5. `log_format.conf` の LTSV で `'remote_addr:$remote_addr\t'` を
   `'remote_addr:$realip_remote_addr\t'` に差し替える。ランキングとの互換性のため
   `forwardedfor` と各フィールドの順序を維持する。`cache_status` から始まる末尾を
   次の2行にして、制限に使った IP と制限結果を記録する。

   ```nginx
   'cache_status:$upstream_cache_status\t'
   'client_ip:$remote_addr\tlimit_req_status:$limit_req_status';
   ```

6. `sudo nginx -t` が成功したら `sudo systemctl reload nginx` を実行する。
   Cloudflare 経由のキャッシュされていないページを開き、LTSV の `remote_addr` が
   Cloudflare 側の IP、`client_ip` がアクセス元の IP になっていることを確認する。
   直接接続では2つの値が同じになる。反映後は Nginx のログで 429 の件数と
   `limit_req_status` を確認し、拒否したゾーンはエラーログで確認する。

切り戻す場合は、手順1で退避した3ファイルを復元し、`nginx -t` の成功後にリロードする。

## ランキングの IP 除外

毎日 00:06 の `bin/daily_stats_all` で、Nginx のアクセスログから送信元 IP ごとの
リクエスト件数を数える。既存の User-Agent、リファラー、パスの除外条件を通った
リクエストを対象とし、上位200件の IP で
`/var/www/deploys/portalshit/shared/ignore_ips.auto.txt` を更新する。
初回の生成や臨時の更新は、本番のアプリユーザーで `bin/ip_to_ignore --update` を実行する。
集計に失敗した場合は前回のリストを使う。`bin/ip_to_ignore` は件数と IP を標準出力に表示する。

自宅の回線など、件数にかかわらず除外したい IP は
`/var/www/deploys/portalshit/shared/ignore_ips.txt` に IPv4 または IPv6 を1行に1件ずつ
登録できる。空行と `#` 以降のコメントを使用できる。ファイルの所有者はアプリユーザー、
権限は `0600` とする。手動実行時は `IGNORE_IPS` にも空白またはカンマ区切りで指定できる。
記事アクセスと検索キーワードのランキングは、次回の集計から自動・手動の両方のリストを使う。

LTSV の `remote_addr` が Cloudflare の公開 IP 範囲に含まれる場合は、
`forwardedfor`（`$http_x_forwarded_for`）の末尾の IP を利用する。直接接続には
`remote_addr` を使い、送信元を特定できない行はランキングに残す。Cloudflare の
[公開 IP 範囲](https://www.cloudflare.com/ips/)が変更された場合は、
`bin/conf/cloudflare_ips.txt` を更新し、Puma 向けの手順2で Nginx 用の2ファイルも再生成する。
`nginx -t` の成功後にリロードする。
