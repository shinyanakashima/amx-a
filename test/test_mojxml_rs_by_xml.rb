require_relative 'test_helper'

class TestMojxmlRsByXml < Minitest::Test
  # mojxml-rs の代わりに、入力ごとに同じ筆ID の地物を2つ出すだけの偽物を使う。
  # 1行目は mojxml-rs と同じ並び（geometry の後に properties）、2行目は逆の並び。
  def fake_mojxml_rs(dir)
    path = File.join(dir, 'fake-mojxml-rs')
    File.write(path, <<~RUBY)
      #!#{RbConfig.ruby}
      args = ARGV.reject.with_index { |a, i| a == '-t' || ARGV[i - 1] == '-t' }
      dst, src = args
      File.write(dst, %Q({"type":"Feature","geometry":null,"properties":{"筆id":"H1","市区町村コード":"01638"}}\\n) +
                      %Q({"type":"Feature","properties":{"筆id":"H2","市区町村コード":"01638"},"geometry":null}\\n))
      File.write(dst + '.src', src)
    RUBY
    File.chmod(0o755, path)
    path
  end

  # G空間情報センターの配布形式: 市区町村 zip の中に XML ごとの zip が入っている
  def make_municipality_zip(dir)
    inner = File.join(dir, 'inner')
    FileUtils.mkdir_p(inner)
    %w[01638-4601-2 01638-4601-1 01638-4601-10].each do |name|
      File.write(File.join(inner, "#{name}.xml"), '<dummy/>')
      system('zip', '-qj', File.join(inner, "#{name}.zip"), File.join(inner, "#{name}.xml"), exception: true)
    end
    File.write(File.join(inner, '01638-4601-search-list.csv'), "x\n")
    outer = File.join(dir, '01638-4601-2026.zip')
    system('zip', '-qj', outer, *Dir.glob(File.join(inner, '*.{zip,csv}')), exception: true)
    outer
  end

  def test_tags_each_feature_with_xml_file_name
    Dir.mktmpdir do |dir|
      dst = File.join(dir, 'raw.geojson')
      _, err, st = run_script('mojxml_rs_by_xml.rb', dst, make_municipality_zip(dir),
                              env: { 'MOJXML_RS' => fake_mojxml_rs(dir), 'MOJXML_JOBS' => '2' })
      assert st.success?, err
      sources = File.readlines(dst).map { |l| JSON.parse(l)['properties']['_source'] }
      # ファイル名順で並び、XMLごとに1回ずつ変換されている
      assert_equal %w[01638-4601-1 01638-4601-1 01638-4601-10 01638-4601-10 01638-4601-2 01638-4601-2], sources
    end
  end

  def test_pipeline_gives_unique_global_ids
    Dir.mktmpdir do |dir|
      dst = File.join(dir, 'raw.geojson')
      _, err, st = run_script('mojxml_rs_by_xml.rb', dst, make_municipality_zip(dir),
                              env: { 'MOJXML_RS' => fake_mojxml_rs(dir) })
      assert st.success?, err
      out, err, st = run_script('fude_from_mojxml_rs.rb', env: { 'PREF' => '01' }, stdin: File.read(dst))
      assert st.success?, err
      gids = parse_rs(out).map { |f| f['properties']['global_id'] }
      assert_equal 6, gids.uniq.size
    end
  end

  def test_rejects_duplicate_file_names
    Dir.mktmpdir do |dir|
      a = File.join(dir, 'a'); b = File.join(dir, 'b')
      [a, b].each { |d| FileUtils.mkdir_p(d); File.write(File.join(d, '01638-4601-1.xml'), '<dummy/>') }
      _, err, st = run_script('mojxml_rs_by_xml.rb', File.join(dir, 'raw.geojson'),
                              File.join(a, '01638-4601-1.xml'), File.join(b, '01638-4601-1.xml'),
                              env: { 'MOJXML_RS' => fake_mojxml_rs(dir) })
      refute st.success?
      assert_match '01638-4601-1', err
    end
  end
end
