require 'json'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'etc'

Encoding.default_external = Encoding::UTF_8

# 地図XMLを1ファイルずつ mojxml-rs で変換し、1つの newline-delimited GeoJSON にまとめる。
#
# 筆ID は1つの地図XMLの中でしか一意にならない（#2）。mojxml-rs に zip をまとめて渡すと、
# 出力からどのXML由来かがわからなくなり、global_id が重複する（#16）。
# そこでXMLごとに変換し、元のファイル名（例: 01638-4601-1）を各地物の
# properties._source に入れて後段（fude_from_mojxml_rs.rb）に渡す。
#
# 使い方: ruby mojxml_rs_by_xml.rb 出力.geojson 入力.zip...
#   入力は G空間情報センターの市区町村 zip（中に {市区町村}-{法務局}-{連番}.zip が入っている）か、
#   その中の zip・XML をそのまま渡してもよい。
#   MOJXML_RS で実行ファイル、MOJXML_JOBS で同時実行数を変えられる。

MOJXML_RS = ENV.fetch('MOJXML_RS', 'mojxml-rs')
JOBS = ENV.fetch('MOJXML_JOBS', Etc.nprocessors.to_s).to_i.clamp(1, 64)

def run!(*cmd)
  out, status = Open3.capture2e(*cmd)
  abort "実行に失敗しました: #{cmd.join(' ')}\n#{out}" unless status.success?
  out
end

# 入力ファイルを「1つの地図XML」単位に分ける。戻り値は [ファイル名(拡張子なし), パス] の配列。
def expand_sources(paths, workdir)
  sources = []
  paths.each_with_index do |path, i|
    case File.extname(path).downcase
    when '.xml'
      sources << [File.basename(path, '.*'), path]
    when '.zip'
      entries = run!('unzip', '-Z1', path).split("\n")
      inner_zips = entries.select { |e| e.downcase.end_with?('.zip') }
      if inner_zips.empty?
        # 地図XMLが直接入った zip（中身は1つのXML）
        sources << [File.basename(path, '.*'), path]
      else
        dir = File.join(workdir, 'src', i.to_s)
        FileUtils.mkdir_p(dir)
        run!('unzip', '-qq', '-o', '-d', dir, path, *inner_zips)
        inner_zips.each do |e|
          sources << [File.basename(e, '.*'), File.join(dir, e)]
        end
      end
    else
      abort "対応していない入力です: #{path}"
    end
  end

  dup = sources.group_by(&:first).select { |_, v| v.size > 1 }.keys
  abort "同じファイル名の地図XMLが複数あります: #{dup.join(', ')}" unless dup.empty?
  sources.sort_by(&:first)
end

dst = ARGV.shift
abort '使い方: ruby mojxml_rs_by_xml.rb 出力.geojson 入力.zip...' if dst.nil? || ARGV.empty?

Dir.mktmpdir('mojxml') do |workdir|
  sources = expand_sources(ARGV, workdir)
  outdir = File.join(workdir, 'out')
  FileUtils.mkdir_p(outdir)

  queue = Queue.new
  sources.each { |s| queue << s }
  JOBS.times { queue << nil }
  errors = Queue.new
  threads = Array.new(JOBS) do
    Thread.new do
      while (s = queue.pop)
        name, path = s
        tmp = File.join(workdir, 'tmp', name)
        FileUtils.mkdir_p(tmp)
        out, status = Open3.capture2e(MOJXML_RS, '-t', tmp, File.join(outdir, "#{name}.geojson"), path)
        errors << "#{name}: #{out}" unless status.success?
        FileUtils.rm_rf(tmp)
      end
    end
  end
  threads.each(&:join)
  abort "mojxml-rs の変換に失敗しました\n#{Array.new(errors.size) { errors.pop }.join("\n")}" unless errors.empty?

  # ファイル名順につなげ、各地物に _source を付ける（出力順を毎回同じにするため）
  File.open(dst, 'w') do |w|
    sources.each do |name, _|
      path = File.join(outdir, "#{name}.geojson")
      next unless File.exist?(path) # 任意座標系だけのXMLなどは出力が無いことがある
      tag = %Q(,"_source":#{JSON.dump(name)}}})
      File.foreach(path) do |line|
        line = line.rstrip
        next if line.empty?
        # mojxml-rs は properties を geometry の後ろ（行の最後）に置くので、
        # 末尾の }} の直前に足せば済む。全行を JSON として読み直すと遅いため、
        # その形になっていない行だけ読み直す。
        g = line.index('"geometry":')
        pr = line.rindex('"properties":{"')
        if g && pr && pr > g && line.end_with?('}}')
          w.print line[0..-3], tag, "\n"
        else
          f = JSON.parse(line)
          (f['properties'] ||= {})['_source'] = name
          w.print JSON.dump(f), "\n"
        end
      end
    end
  end
  $stderr.print "#{Time.now}: #{sources.size} 件の地図XMLを変換しました\n"
end
