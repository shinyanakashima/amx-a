require 'json'
require 'digest'
require 'fileutils'

# mojxml-rs（Rust 実装）が出力する newline-delimited GeoJSON を受け取り、
# 既存 fude.rb と同等の fude レイヤー（ポリゴン）NDJSON に変換する。
# 既存方式（mojxml2geojson + fude.rb）と並行して検証できるよう別スクリプトにしている。
#
# mojxml2geojson との主な差分
# - 筆ID の属性名が mojxml-rs では「筆id」（小文字）になる
# - version 属性は出力されない
# - 任意座標系・地区外・別図はデフォルトで出力されない（grep -v 任意座標 が不要）
# 既存成果物と属性名をそろえるため、出力時に「筆id」を「筆ID」へ正規化する。
#
# global_id は {pref}_{地図XMLファイル名}_{筆ID}（例: 01_01638-4601-1_252-2）とする。
# 筆ID は1つの地図XMLの中でしか一意にならないため、ファイル名を含めないと重複する（#2, #16）。
# ファイル名は mojxml_rs_by_xml.rb が properties._source に入れて渡す。
# _source が無い地物に筆ID があれば、重複した ID を作らないよう処理を止める。
#
# NDJSON_OUT が設定されている場合は、tippecanoe へ流す stdout に加えて、
# FGB 生成パイプライン（geo-ditto-fgb）が読む中間 NDJSON を
# {NDJSON_OUT}/{pref}/{市区町村コード}/{市区町村コード}.ndjson に書き出す。
# PMTiles と FGB は同一の NDJSON（同一 global_id）由来となり、
# 地物選択→エクスポート時の global_id マッチングが保証される。

pref = ENV['PREF']
ndjson_out = ENV['NDJSON_OUT']

# SHA256由来のハッシュ値を、53bit符号なし整数（JavaScriptで安全に扱える範囲）に縮小する。
# 詳細な意図は fude.rb の同名関数を参照。
MAX_SAFE_INTEGER = (1 << 53) - 1  # => 9_007_199_254_740_991
def safe_id(str)
  Digest::SHA256.hexdigest(str)[0, 16].to_i(16) % MAX_SAFE_INTEGER
end

# 市区町村コード単位の出力ファイルを開いて使い回す（FGB のファイルサイズ・メモリ対策）
writers = {}
def writer_for(writers, ndjson_out, pref, city)
  writers[city] ||= begin
    dir = File.join(ndjson_out, pref.to_s, city.to_s)
    FileUtils.mkdir_p(dir)
    File.open(File.join(dir, "#{city}.ndjson"), 'w')
  end
end

begin
  while gets
    f = JSON.parse($_)
    props = f['properties']
    fude_id = nil
    city = nil
    if props
      # mojxml-rs は「筆id」、mojxml2geojson は「筆ID」。両対応とし「筆ID」へ寄せる。
      fude_id = props['筆ID'] || props['筆id']
      city = props['市区町村コード']
      source = props.delete('_source')
      if fude_id
        props.delete('筆id')
        props['筆ID'] = fude_id

        if source.nil? || source.to_s.empty?
          abort '地図XMLのファイル名（properties._source）がありません。' \
                'mojxml-rs の出力は mojxml_rs_by_xml.rb を通してから渡してください。'
        end
        uid_str = "#{pref}_#{source}_#{fude_id}"
        props['global_id'] = uid_str
        f['id'] = safe_id(uid_str)
      end
    end
    f[:tippecanoe] = {
      :layer => 'fude',
      :minzoom => 12,
      :maxzoom => 16
    }
    line = "\x1e#{JSON.dump(f)}\n"
    print line

    # global_id を持つ地物のみ FGB 用 NDJSON に残す（マッチング不能な地物は除外）
    if ndjson_out && fude_id && city
      writer_for(writers, ndjson_out, pref, city).print line
    end
  end
ensure
  writers.each_value(&:close)
end
