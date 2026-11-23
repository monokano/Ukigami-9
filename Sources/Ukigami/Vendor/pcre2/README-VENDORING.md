# PCRE2 同梱メモ（浮紙）

- 由来: PCRE2 10.47（2025-10-21）
  https://github.com/PCRE2Project/pcre2/releases/tag/pcre2-10.47
- ライセンス: BSD系（同梱の LICENCE.md 参照）
- UTF-16 版（pcre2-16）としてビルドする。ビルド定義はターゲットの
  `GCC_PREPROCESSOR_DEFINITIONS`（project.pbxproj）:
  `HAVE_CONFIG_H` / `PCRE2_CODE_UNIT_WIDTH=16` / `PCRE2_STATIC` / `SUPPORT_UNICODE`
- JIT は無効（SUPPORT_JIT を定義しない。pcre2_jit_compile.c はスタブになる）。

## 配布 tarball からの取り込み手順（バージョン更新時）

1. `src/` から本フォルダの `pcre2_*.c`（31個）と内部ヘッダを同名で上書きコピー。
   （`pcre2_dftables.c`・`pcre2_fuzzsupport.c`・`pcre2demo/grep/posix/test` 系は**入れない**）
2. 生成済みヘッダをコピーして改名:
   - `src/pcre2.h.generic` → `pcre2.h`
   - `src/config.h.generic` → `config.h`
   - `src/pcre2_chartables.c.dist` → `pcre2_chartables.c`
3. 新バージョンで .c ファイルが増減していたらフォルダ内を合わせる
   （このフォルダは Xcode の同期フォルダ＝置いたファイルがそのままビルド対象になる）。
4. `LICENCE.md` を更新し、このメモのバージョン表記を書き換える。

Swift からは `pcre2_compile_16` など `_16` サフィックス付き関数を直接呼ぶ
（幅選択マクロは Swift に取り込まれない）。入口は `Ukigami-Bridging-Header.h`、
ラッパーは `PCRE2Regex.swift`。
