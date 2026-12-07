# 画像配信 URL の移行計画

公開ページと記事本文の画像参照を `images.portalshit.net` に移し、元のパスと拡張子を保ったまま配信形式を指定する。

| 元の拡張子（大文字・小文字を区別しない） | 移行先 |
| --- | --- |
| `.jpg` / `.jpeg` | `https://images.portalshit.net/avif/<元のパス>` |
| `.png` / `.gif` | `https://images.portalshit.net/webp/<元のパス>` |

## 確認済みの事項

- コード内の旧ホストは `resources.portalshit.net`。本文の棚卸しでは依頼にあった `resources.portlashit.net` も検索し、該当する画像があれば実在するパスを確認する。
- [確認に使った PNG の URL](https://images.portalshit.net/webp/50393b93bca02fdf2887a5bba790a011.png) は、サンドボックス外から HTTP 200 と `Content-Type: image/webp` を返した。実体は 1522 × 2074 の VP8 WebP。可逆 WebP の配信、AVIF、アニメーション GIF、リサイズの挙動は未確認。

## 実装手順

1. 新ホストの実際の配信設定を確認する。JPEG、透過 PNG、スクリーンショット、アニメーション GIF を使い、応答ステータス、MIME タイプとバイト列、寸法、画質、GIF のフレーム・表示時間・ループ、初回と再取得時のキャッシュ挙動を確かめる。文字の多い PNG と透過 PNG には可逆 WebP を使う。必要な品質や機能を保てない画像は元の URL にフォールバックする。
2. `lib/lokka/image_proxy.rb` に旧リソース URL から配信用 URL を作る処理を集約する。パスのエンコード、クエリ、フラグメントを維持する。既存の `/imageproxy/` を経由する参照は、既存の幅、高さ、切り抜き等の変換オプションを維持できる経路で移す。既存 URL の解決や原本の取得に使う設定も維持する。
3. Ruby、Haml、SCSS、静的 HTML、JavaScript の参照と URL の生成元を調べる。ヘッダー背景（ライト・ダーク）、404、記事カード、ギャラリー、OGP、チャットの `OgpCard.js` と Ruby 側のレスポンスを確認する。JavaScript が受け取る URL も移行し、必要な場合は既存のビルド手順で生成物を更新する。SVG、原本のダウンロード、対応形式を保証できない OGP・RSS の参照には互換性のある URL を使う。新規投稿やギャラリーで保存する URL の生成経路にも適用する。
4. 保存済み記事は `entries.body` を対象に、既存のギャラリー移行処理を参考に再実行可能な移行タスクを作る。まず dry run で対象記事数、形式別の URL 件数、除外理由、変更前後の一覧を出す。HTML の画像属性・`srcset`、Markdown のインライン画像・参照形式、既存プロキシ経由の画像を棚卸しする。コードブロック内の例と原本リンクを保ち、本文の書式や更新日時を維持する。
5. 適用前に対象画像の配信と本文差分を確認し、変更対象の元の本文を復元用に保存する。適用時は dry run 時点から編集された記事を検出してスキップする。再実行時の差分がゼロであることを確認する。戻す場合は保存した本文を使い、適用後に編集された記事は手動確認に回す。

## 動作確認

- 既存の AVIF、OGP、ギャラリー関連テストを `rbenv exec` で実行する。既存テストで拾えない透過・アニメーション、URL のエンコード、`srcset`、移行タスクの再実行などを確認する。
- 公開テーマの変更前に `docs/design-system/README.md` と既存実装を読む。既存の画面幅とライト・ダークで、ヘッダー、404、記事、一覧、ギャラリーの表示を比較する。相対 URL や外部画像、フォールバック、画像クリック時のリンク先も確認する。
- 実装後にユーザーが差分と動作を確認する。承認後にコミット・デプロイし、本番の記事データへの適用は dry run の結果を確認してから行う。

## JPEG の適用手順

ヘッダー画像 30 点の AVIF 配信を確認した。代表 JPEG では既存プロキシと CDN で `200,avif` が 200 × 200、`400x400,fit,avif` が 400 × 133 になった。指定した PNG は `webp` と `webp,lossless` のどちらも非可逆 WebP だった。可逆配信を確認できるまで PNG を、フレーム・表示時間・ループの保持を確認できるまで GIF を移行対象から外す。

同じデータベースに対して次のコマンドを実行する。`PLAN` には公開ディレクトリ外の絶対パスを使う。計画ファイルには元の本文と移行後の本文が入る。

~~~sh
PLAN=/absolute/path/image-delivery.json rbenv exec bundle exec rake image_delivery:plan
PLAN=/absolute/path/image-delivery.json rbenv exec bundle exec rake image_delivery:apply
PLAN=/absolute/path/image-delivery.json rbenv exec bundle exec rake image_delivery:rollback
~~~

`plan` は画像 URL の差分と除外件数を出し、計画ファイルを新規作成する。配信先の応答と本文差分を確認してから `apply` を実行する。適用後に別のパスで `plan` を再実行し、適用済み記事に差分が出ないことを確認する。復元が必要な場合は適用に使った計画ファイルで `rollback` を実行する。適用・復元ともに、本文または更新日時が計画と一致しない記事は `edited` として出力する。
