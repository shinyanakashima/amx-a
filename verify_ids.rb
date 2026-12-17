require 'json'

Encoding.default_external = Encoding::UTF_8

# FGB 用に保存した NDJSON（NDJSON_OUT）を読み、ID の重複を確かめる。
# 重複が1件でもあれば終了コード 1 で止める。
#
# 可視化アプリは PMTiles で選んだ地物の global_id で FGB を引き、
# 数値 id でハイライト（feature-state）する。どちらかが重複すると、
# 別の筆まで選ばれたりエクスポートされたりする（#16）。
#
# 使い方: ruby verify_ids.rb tmp/01 [tmp/02 ...]

dirs = ARGV
abort '使い方: ruby verify_ids.rb NDJSONのディレクトリ...' if dirs.empty?

files = dirs.flat_map { |d| Dir.glob(File.join(d, '**', '*.ndjson')) }.sort
abort "NDJSON が見つかりません: #{dirs.join(' ')}" if files.empty?

count = Hash.new(0)  # global_id => 件数
id_of = {}           # 数値 id => 最初に見つけた global_id
id_clash = []        # 異なる global_id で数値 id が同じもの
missing = 0
total = 0

files.each do |path|
  File.foreach(path) do |line|
    line = line.delete_prefix("\x1e").strip
    next if line.empty?
    f = JSON.parse(line)
    total += 1
    gid = f.dig('properties', 'global_id')
    id = f['id']
    if gid.nil? || id.nil?
      missing += 1
      next
    end
    count[gid] += 1
    if (seen = id_of[id])
      id_clash << [id, seen, gid] if seen != gid
    else
      id_of[id] = gid
    end
  end
end

dups = count.select { |_, n| n > 1 }
puts "対象ファイル: #{files.size}"
puts "地物数: #{total}"
puts "global_id の種類: #{count.size}"
puts "global_id の重複: #{dups.size} 種類（#{dups.values.sum} 件）"
puts "数値 id の衝突: #{id_clash.size} 件"
puts "ID が無い地物: #{missing} 件"

dups.sort_by { |_, n| -n }.first(10).each { |gid, n| puts "  重複 #{gid}: #{n} 件" }
id_clash.first(10).each { |id, a, b| puts "  衝突 id=#{id}: #{a} / #{b}" }

exit 1 unless dups.empty? && id_clash.empty? && missing.zero?
puts 'OK'
