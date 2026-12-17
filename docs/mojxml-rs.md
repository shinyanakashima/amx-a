# mojxml-rs 導入による前段処理の Rust 化（構成メモ）

地図XML → GeoJSON/NDJSON 変換の前段を [`KotobaMedia/mojxml-rs`](https://github.com/KotobaMedia/mojxml-rs)
（Rust 実装・MIT License）へ置き換えた構成。`rake mbtiles` が mojxml-rs 方式（既定）で、
旧方式（`mojxml2geojson` + `fude.rb` / `daihyo.rb`）は `rake mbtiles_legacy` としてフォールバック・比較用に残している。

## 構成

| 役割 | 旧方式（legacy） | mojxml-rs 方式（既定） |
| --- | --- | --- |
| XML → GeoJSON | `mojxml2geojson`（Python, zip ごと） | `mojxml-rs`（Rust, 地図XMLごと・並列。`mojxml_rs_by_xml.rb` から呼ぶ） |
| fude 後処理 | `fude.rb` | `fude_from_mojxml_rs.rb` |
| daihyo 後処理 | `daihyo.rb` | `daihyo_from_mojxml_rs.rb` |
| Rake task | `rake mbtiles_legacy` | `rake mbtiles` |

`rake pmtiles` / `rake style` は両方式で共通（成果物は `output/{pref}.mbtiles` に揃える）。

## mojxml-rs 方式の流れ

```text
mojxml_rs_by_xml.rb で地図XMLごとに mojxml-rs を実行し、pref 単位の raw NDJSON にまとめる（output/{pref}.raw.geojson）
→ raw から daihyo レイヤー生成（daihyo_from_mojxml_rs.rb）
→ raw から fude レイヤー生成（fude_from_mojxml_rs.rb）
→ tippecanoe
→ tile-join → output/{pref}.mbtiles
→ verify_ids.rb で global_id / id の重複を確認（重複があれば止まる）
```

XML パースは pref あたり 1 回のみ。既存方式は daihyo / fude で `stream.rb` を 2 回走らせ、XML を
二重パースしていたが、その重複を解消している。

## FGB 生成パイプライン（geo-ditto-fgb）との連携

表示用の PMTiles とは別に、地物選択→エクスポートのために
[`geo-ditto-fgb`](https://github.com/shinyanakashima/geo-ditto-fgb) が FlatGeobuf を生成する。
PMTiles と FGB は**同一の `global_id` で突合**するため、両者は同じ NDJSON 由来である必要がある。

`mbtiles` タスクでは `fude_from_mojxml_rs.rb` に `NDJSON_OUT=tmp` を渡し、tippecanoe へ流すのと
同じ NDJSON を、市区町村コード単位で次の場所に保存する。

```text
tmp/{pref}/{市区町村コード}/{市区町村コード}.ndjson
```

`geo-ditto-fgb` はこの階層を走査して市区町村コード単位の FGB を作り、`merged.fgb` に統合する。

- `global_id` を持つ地物のみ書き出す（マッチング不能な地物は除外）。
- 市区町村コード単位に分割するのは、FGB 1 ファイルあたりのサイズ・メモリを抑えるため。
- 可視化アプリは `merged.fgb` を読み、`global_id` で PMTiles の選択地物と突合する。
  そのため FGB の個別ファイル名は内部的な詳細で、アプリには影響しない。

## 出力フォーマットの差分（mojxml2geojson との比較）

- `mojxml-rs` は newline-delimited GeoJSON を出力する（`tippecanoe-json-tool` での分割は不要）。
- 任意座標系・地区外・別図はデフォルトで除外される（`grep -v 任意座標` 相当）。
  含める場合は `-a` / `-A` / `-c` オプションを使う。
- 筆IDの属性名が `筆id`（小文字）。`version` 属性は出力されない。
  - `fude_from_mojxml_rs.rb` で `筆id` を `筆ID` へ正規化し、既存成果物と属性名を揃える。
- `代表点緯度` / `代表点経度` は出力されるため、daihyo の代表点生成は既存と同じ方針で行える。
- `global_id` は `{pref}_{地図XMLファイル名}_{筆ID}`（例: `01_01638-4601-1_H000000002`）で、旧方式と同じ形。
  筆ID は1つの地図XMLの中でしか一意にならないため、ファイル名を含めないと重複する（#2, #16）。

## global_id とファイル名

`mojxml-rs` に zip をまとめて渡すと、出力からどの地図XML由来かがわからなくなる。
そのため `mojxml_rs_by_xml.rb` で地図XMLごとに `mojxml-rs` を実行し、元のファイル名
（G空間情報センターの市区町村 zip に入っている `{市区町村}-{法務局}-{連番}.zip` の名前）を
各地物の `properties._source` に入れてから後段に渡す。

- `fude_from_mojxml_rs.rb` は `_source` を使って `global_id` を作り、出力からは `_source` を消す。
  `_source` が無い地物に筆ID があると、重複した ID を作らないよう処理を止める。
- 同時実行数は `MOJXML_JOBS`（既定は CPU 数）で変えられる。
- 地図XMLごとに実行するため、一括変換より少し遅くなるが、メモリは減る。
  帯広市（地図XML 94件・142,000筆）で `rake mbtiles` が 27.0 秒 → 32.6 秒、最大メモリ 979MB → 537MB（3回の中央値）。

### 経緯

| 時期 | global_id の作り方 | 状況 |
| --- | --- | --- |
| #2 | `{pref}_{地図XMLファイル名}_{筆ID}` | 筆ID は地図XML内でしか一意でないため、ファイル名をキーに入れた |
| #4 | 数値 `id` を SHA256 の53bit に縮めた | MVT・OGR・JavaScript のどれでも扱える範囲に収めるため |
| #11, #12 | `{pref}_{市区町村コード}_{筆ID}` に変更 | mojxml-rs の一括変換でファイル名が取れなくなったため。筆ID の一意性は未確認のままだった |
| #16 | `{pref}_{地図XMLファイル名}_{筆ID}` に戻した | 中札内村で 19,796筆に対し 5,860種類しかなく、選択・エクスポートで別の筆が混ざっていた |

## ID の確認とテスト

- `rake mbtiles` の最後に `verify_ids.rb` が `tmp/{pref}` の NDJSON を読み、
  `global_id` と数値 `id` の重複を数える。1件でもあれば止まる。単体では `rake verify_ids START_PREF=1 END_PREF=1`。
- `rake test` でスクリプトのテストを実行する（mojxml-rs は偽物に置き換えるので不要）。
  別の地図XMLにある同じ筆ID が別の `global_id` になることを確かめている。

## 1 zip での差分確認（Step 2）

```bash
# 既存方式
TYPE=fude   PREF=01 ruby to_geojson.rb src/path/to/01101-4300-1.zip > old-fude.ndjson
TYPE=daihyo PREF=01 ruby to_geojson.rb src/path/to/01101-4300-1.zip > old-daihyo.ndjson

# mojxml-rs 方式
ruby mojxml_rs_by_xml.rb output/01.raw.geojson src/path/to/01101-4300-1.zip
cat output/01.raw.geojson | PREF=01 ruby fude_from_mojxml_rs.rb   > new-fude.ndjson
cat output/01.raw.geojson | PREF=01 ruby daihyo_from_mojxml_rs.rb > new-daihyo.ndjson

# 件数・属性差分の確認例
wc -l old-fude.ndjson new-fude.ndjson
```

## ベンチマーク

```bash
START_PREF=1 END_PREF=1 /usr/bin/time -v rake mbtiles_legacy   # 旧方式
START_PREF=1 END_PREF=1 /usr/bin/time -v rake mbtiles          # mojxml-rs 方式（既定）
/usr/bin/time -v rake pmtiles
```

比較対象：1 zip / 1 市区町村 / 北海道全体（pref=01）で、旧方式と mojxml-rs 方式の処理時間・メモリ使用量・
成果物（件数・属性・ID・見た目）を確認する。

> 大規模データで `/tmp` の容量が足りない場合は、環境変数 `TMPDIR` で展開先を変える（`mojxml_rs_by_xml.rb` が使う）。

## 切り替え

- 既定は `rake mbtiles`（mojxml-rs 方式）。`docker-compose.yaml` もこれを呼ぶ。
- 旧方式に戻す場合は `rake mbtiles_legacy` を使う。
- どちらも `output/{pref}.mbtiles` を生成するため、比較する際は出力先を分けるか、片方ずつ実行する。
- `mojxml-rs` バイナリのバージョンは Dockerfile の `MOJXML_RS_VERSION`（既定 `v0.3.0`）で固定している。
