# spinel-mrbgem

spinel-mrbgem = spinelのライブラリ出力（`--ext-init` / `--ext-entry`）でcompileしたRuby kernelを、
PicoRuby mrbgem（mruby VM / mruby/c VM両対応）に包む外部ツール。
installed rubygemも`--gem`でkernelにでき、そのclassとmoduleがVMのclassとmoduleになる（spinelの`--ext-class`契約とkernelのbridge class越し）。
kernelのplain C契約（型付きentry）も同じgemに入る。typed entryの契約、`Binding`、`Mrbgem.seal`は公開APIで、picoruby-multicoreとc-mrbgemが使う。変える時は両方で確かめる。
別のtoolは`lib/spinel_mrbgem`をRuby APIとして使い、
同じkernelの上に自分のCを組む（READMEの「The Ruby API」）。
使い方とpicoruby-aotとの使い分けは`README.md`。

1つのfileは1つの関心だけを持ち、testも同じ区切りにする。

- `test/test_{glue,binding,proxy,mrbgem,rubygem,dynamic,cli}.rb` — 同じ名前の`lib/spinel_mrbgem/`のfileのunit test。外部toolを使わない
- `test/test_*_integration.rb` — 生成したgemを実際に組み、走らせる。必要なtoolはREADMEの「Development」
- `test/test_helper.rb` — 共有のfixture。`test/fixtures/gem_home/`はfixtureのrubygemで、GEM_HOMEと同じ配置
- `test/build_cache.rb`、`test/picoruby_build.rb` — integration testのbuildのcacheと、PicoRubyのbuild

## このrepoの規約

- **コミットメッセージは英語で書く**（本文・subjectともに）。
- **実装はRuby**（No Python）。
- **コメントはrbs-inlineの型（`#:`）と、class・module・methodの説明だけを書く**。
  - 説明は、それが何をするか、つまり受け取るもの、返すもの、書き出すものを現在形で書く。
  - 理由、経緯、他repoのcodeへの言及は、commit messageの本文に書く。
  - Ruby以外のfile（C source、設定file）と、file名だけの見出しには、コメントを書かない。

  ```ruby
  # Writes `picoruby-<name>/` under +out_dir+ and returns its path. +newlib+ adds spinel's
  # lib/newlib layer for a board whose C library is newlib.
  #: (Library, String, ?newlib: bool) -> String
  def write(lib, out_dir, newlib: false)
  ```
- **spinelへの依存は「外部ツール参照」に限る** — git submodule / vendoring / subtreeは禁止。
  spinelバイナリは`SPINEL` / `PATH`で発見し、runtimeの場所は`spinel --print-build`から得る。
  spinelソースはテスト時のephemeralなpinned cloneでのみ用意する。
- **gemはkernelとspinel-mrbgemを同梱し、buildのときにspinel（`SPINEL` / `PATH`）でそのbuildのC compiler向けに生成する** — spinelの出力はtargetごとに違い、targetが分かるのはbuildのときだけ。
- **spinelのVM非依存な仕事はspinelに任せる** — spinel-mrbgemはPicoRuby向けのbinding、C契約、
  build設定の受け渡しのみ持つ。ボード向けruntime層はspinelの`lib/newlib`。
- **spinelは常に1コミットへpinする**（`spinel.pin`）。pin先はmatz/spinelのコミット。追従は`spinel:latest` / `spinel:check_pin` /
  `spinel:bump_pin`（`rakelib/spinel.rake`）で行う — `check_pin`は検証のみ、`bump_pin`は
  検証green時のみ`spinel.pin`を書く。手順は`spinel-tracking` skill。
  downstream consumerへのpin伝播はconsumer側の責務。

## 開発

- `rake lint test`を通す。`picorake lint test`でも同じく動く。
- toolが無いtestはomissionになり、合格ではない。`lib/`を変えた時は、toolを揃えて`0 omissions`まで見る（`spinel-mrbgem-dev` skill）。
- 作業ごとに従うskill（`.claude/skills/`）:
  - このrepoを変える、テストを回す: `spinel-mrbgem-dev`
  - `spinel.pin`を動かす: `spinel-tracking`
  - PicoRuby projectでkernelをspinelで速くする: `spinel-mrbgem-aot`
  - PicoRuby projectでinstalled rubygemのclassを動かす: `spinel-mrbgem-gem`
  - 既存のrubygemや標準ライブラリがPicoRubyで動くかを確かめ、mrbgem repoへ切り出す: `spinel-mrbgem-port`
