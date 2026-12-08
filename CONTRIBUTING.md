# 開発への参加

## PR のタイトル

PR のタイトルは [Conventional Commits](https://www.conventionalcommits.org/ja/v1.0.0/) の形式で書いてください。PR は squash merge で取り込み、タイトルがそのままコミットメッセージになります。CI がタイトルの形式を検査します。

```
feat: 吹き出しツールを追加する
fix: Retina 画像を貼り付けると矢印の位置がずれる問題を直す
feat!: オブジェクトのコピー形式を変える      ← 互換性のない変更は ! を付ける
```

| 種類 | 使う場面 | リリースノート | バージョン |
|---|---|---|---|
| `feat` | 機能の追加 | 新機能 | minor を上げる |
| `fix` | 不具合の修正 | 不具合の修正 | patch を上げる |
| `perf` | 性能の改善 | 性能の改善 | patch を上げる |
| `revert` | 変更の取り消し | 取り消し | patch を上げる |
| `docs` `refactor` `test` `build` `ci` `chore` | 利用者に見えない変更 | 載せない | 上げない |

1.0.0 に達するまでは、`!` を付けた変更でも minor を上げます。

ブランチ名と、ブランチ内のコミットメッセージには形式の決まりはありません。

## バージョンとリリース

- 改修の PR では、バージョン（`Resources/Info.plist` の `CFBundleShortVersionString`）、`CHANGELOG.md`、`.release-please-manifest.json` を**編集しないでください**
- `Resources/Info.plist` のバージョンの行末にある `<!-- x-release-please-version -->` は release-please の目印です。消さないでください
- main にマージされるたびに、[release-please](https://github.com/googleapis/release-please) が「次のリリース PR」を自動で作成・更新します。この PR に、バージョンの更新と `CHANGELOG.md` の追記が含まれます
- メンテナーがリリース PR をマージすると、タグ `vX.Y.Z` と GitHub Release が作られます
- 続けて、ワークフロー（`.github/workflows/release-zip.yml`）がタグからアプリをビルドし、`Shirushi-X.Y.Z.zip` をリリースに添付します。リリースノートにはインストール手順と zip の SHA-256 を追記します
- zip の添付に失敗した時や作り直す時は、Actions の「release-zip」をタグを指定して手動で実行します
