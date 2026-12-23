# AGENTS.md

## 作業フロー

### ユーザーが作業ツリーを直接確認できる場合

1. 修正方針を提示し、ユーザーの承認を得る。
2. 実装し、確認結果を添えてユーザーにレビュー・動作確認を依頼する。
3. 承認後にコミットする。プッシュ・デプロイは依頼の範囲に応じて行う。

端末上で Ruby のコマンドを実行するときは、`rbenv exec bundle exec` を使う（例 `rbenv exec bundle exec rake`）。

### ユーザーの確認にリモートブランチが必要な場合

作業ブランチを作成し、実装・確認後にコミットしてプッシュする。プッシュ後にブランチ名を伝え、レビュー・動作確認を依頼する。

プルリクエストは、いずれの環境でもユーザーから明示的に依頼された場合に作成する。

## システム構成

- **OS**: Ubuntu (プロダクションサーバー)
- **Web サーバー**: Nginx
- **言語**: Ruby
- **フレームワーク**: Sinatra（CMS [Lokka](https://github.com/lokka/lokka) ベース）
- **ORM**: ActiveRecord
- **アプリケーションサーバー**: Puma
- **全文検索**: tantiny
- **フロントエンド**: 主に Sinatra + Haml だが、一部で Node.js + React を利用
    - public/plugin/lokka-archives
    - public/plugin/lokka-activity_tracker
    - public/theme/portalshit
    - public/admin

## プロジェクト構成

- `public/plugin/lokka-*` — プラグイン
- `public/theme/portalshit` — テーマ
- `bin/` — シェルスクリプト系バッチ処理
- `lib/tasks/` — rake タスク

## 開発・運用手順

- [ローカル開発環境と翻訳の確認](docs/development/local-development.md)
- [テーマの CSS と JavaScript のビルド](docs/development/theme-assets.md)
- [本番環境と cron の設定](docs/runbooks/production-environment.md)
- [本番デプロイ](docs/runbooks/deploy.md)
- [ローカル MySQL へのバックアップ復元](docs/runbooks/data-import.md)
- [アプリ・CI 用 Docker イメージの公開](docs/runbooks/docker-images.md)

## コード内のコメント

- コードを読めば分かる処理内容を、コメントで繰り返さない。
- 過去の実装や、現在の実装に至った経緯をコード内のコメントに書かない。記録が必要な場合は、コミットメッセージに残す。

## 公開サイトのデザイン

- 公開サイト用テーマと公開プラグインの UI 実装前に `docs/design-system/README.md` と関連文書、対象画面・類似画面の既存実装を確認する。文書は現状の記録であり、詳細や例外はコードを確認する。
- 既存のコンポーネントや CSS クラスを優先して再利用し、新しい色、フォント、余白、装飾を独自に導入しない。異なる既存スタイルは勝手に統一しない。
- 新規 UI は類似画面の実装を参考にする。該当する既存パターンがなく、デザインの判断が必要な場合は勝手に決めずユーザーに確認する。
- UI 変更後は対象と既存画面を比較し、関連する画面幅、ライト・ダークモード、操作状態で視覚的な一貫性を確認する。確認できなかった範囲は報告する。
