# テーマのアセット

`public/theme/portalshit` の通常ページの SCSS は、アプリが SassC で CSS に変換する。SCSS だけを変更した場合、Webpack のビルドは不要。

テーマの JavaScript を変更したときは、リポジトリのルートから `npm run build:theme` を実行する。

静的な 404 ページの Haml や SCSS を変更したときは、`rbenv exec bundle exec rake assets:build_404` で HTML と CSS を生成できる。デプロイ時にも生成される。
