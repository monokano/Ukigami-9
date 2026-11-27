![浮紙９ icon](img/icon.png)

# 浮紙９

macOS用デスクトップアプリ

## ダウンロード

[Ukigami-900.zip](https://github.com/monokano/Ukigami-9/releases/download/9.0.0/Ukigami-900.zip)
<br>[更新内容](https://github.com/monokano/Ukigami-9/releases)

## 用途

浮紙は、DTPの作業に特化したプレーンテキストエディタです。InDesignなどでの制作時に原稿を整えたり、各種アプリから書き出したテキストを確かめたりする作業を想定しています。

扱うのは書式を持たないプレーンテキストだけです。そのかわり、文字そのものを正確に扱うための機能をそろえています。

- **整形**：検索置換などの処理を登録しておき、ひとまとめに実行します。毎回同じ手順で原稿を整えられます。
- **チェック**：異体字セレクタや紛らわしい文字など、目で見ただけでは気づきにくい文字を検出します。
- **エンコーディングと改行コード**：ファイルのエンコーディングと改行コードを判定して表示し、保存時に変わる場合は事前に知らせます。
- **DTPアプリとの往復**：選択するだけでコピーする機能や、ほかのアプリの上に浮かせておく機能で、組版アプリとの行き来を楽にします。

## 主な機能

| パネル | ショートカット | 内容 |
| --- | --- | --- |
| 検索パネル | ⌘F | 検索と置換を行います。正規表現が使えます。 |
| 整形パネル | ⌘0 | 登録した処理をまとめて実行します。 |
| チェックパネル | ⌘1 | 目で見つけにくい文字を検出します。 |
| ストックパネル | ⌘2 | 自作の整形項目とチェック項目を保管します。 |
| コードポイントパネル | ⌘U | 文字のコードポイントを調べます。 |
| エンコーディング互換性パネル | — | CP932などのエンコーディングで保存できない文字を探します。 |

詳細は、浮紙９のヘルプメニュー「浮紙９ヘルプ」を選択してください。

## 浮紙８からの移行

浮紙８で作った整形セット、ストック、チェック項目を、浮紙９に取り込めます。「浮紙９」メニューの「浮紙８の設定を取り込む...」を選び、取り込みたい項目を選んでください。

## 動作環境

macOS 13.5 Ventura以降（Universal Binary）

## ライセンス

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

浮紙９は次のソフトウェアを同梱しています。

- [PCRE2](https://github.com/PCRE2Project/pcre2) — BSD License（`Sources/Ukigami/Vendor/pcre2/LICENCE.md`）
- [Source Han Code JP](https://github.com/adobe-fonts/source-han-code-jp) — SIL Open Font License 1.1（`Sources/Ukigami/SourceHanCodeJP-LICENSE.txt`）
