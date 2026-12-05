# Shirushi

スクリーンショットに、しるしを。

クリップボードのスクリーンショットを貼り付けて、矢印・文字・図形・直線・モザイクを描き込み、
クリップボードに戻すか PNG で保存する macOS アプリです。Skitch の代わりとして作っています。

A macOS app to mark up screenshots pasted from the clipboard — arrows, text, shapes and pixelation.

## 動作環境

- macOS 26 以降（Apple Silicon）
- ビルドには Xcode（Swift 6）が必要

## ビルド

```sh
scripts/build-app.sh      # build/Shirushi.app ができる（アドホック署名）
swift test                # テスト
```

## 主な操作

| キー | 動作 |
|---|---|
| Cmd+V | 画像を貼り付け（描き込み中は確認のうえ置き換え。取り消し可） |
| Cmd+Shift+C | 描き込みを含む画像全体をコピー |
| Cmd+C / Cmd+X | 選択した描き込みをコピー / カット |
| Cmd+S / Cmd+Shift+S | PNG で保存 / 別名で保存 |
| Cmd+N | 新しいウィンドウ |

詳しい仕様は [SPEC.md](SPEC.md) を参照してください。

## ライセンス

[MIT](LICENSE)

Skitch は Evernote Corporation の商標です。Shirushi は Evernote とは関係ありません。
