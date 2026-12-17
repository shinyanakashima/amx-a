require 'minitest/autorun'
require 'json'
require 'open3'
require 'tmpdir'
require 'fileutils'

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path('..', __dir__)

# リポジトリ直下のスクリプトを実行する。戻り値は [標準出力, 標準エラー, 終了ステータス]
def run_script(script, *args, env: {}, stdin: '')
  Open3.capture3(env, RbConfig.ruby, File.join(ROOT, script), *args, stdin_data: stdin)
end

# mojxml-rs が出力する形の地物（1行）を作る
def raw_feature(fude_id:, city: '01638', source: nil, chiban: '1')
  props = { '筆id' => fude_id, '市区町村コード' => city, '地番' => chiban,
            '代表点緯度' => 42.7, '代表点経度' => 143.1 }
  props['_source'] = source if source
  JSON.dump('type' => 'Feature', 'properties' => props,
            'geometry' => { 'type' => 'Polygon',
                            'coordinates' => [[[143.1, 42.7], [143.2, 42.7], [143.2, 42.8], [143.1, 42.7]]] })
end

def parse_rs(text)
  text.each_line.map { |l| JSON.parse(l.delete_prefix("\x1e")) }
end
