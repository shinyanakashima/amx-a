require_relative 'test_helper'

class TestFudeFromMojxmlRs < Minitest::Test
  # 別の地図XMLにある同じ筆ID。中札内村などで実際に起きている形（#16）
  def test_same_fude_id_in_different_xml_gets_different_ids
    input = [raw_feature(fude_id: 'H000000123', source: '01638-4601-1'),
             raw_feature(fude_id: 'H000000123', source: '01638-4601-2')].join("\n") + "\n"
    out, err, st = run_script('fude_from_mojxml_rs.rb', env: { 'PREF' => '01' }, stdin: input)
    assert st.success?, err
    a, b = parse_rs(out)
    assert_equal '01_01638-4601-1_H000000123', a['properties']['global_id']
    assert_equal '01_01638-4601-2_H000000123', b['properties']['global_id']
    refute_equal a['id'], b['id']
  end

  def test_attributes_are_normalized_and_source_removed
    out, err, st = run_script('fude_from_mojxml_rs.rb', env: { 'PREF' => '01' },
                              stdin: raw_feature(fude_id: 'H1', source: '01638-4601-1') + "\n")
    assert st.success?, err
    f = parse_rs(out).first
    assert_equal 'H1', f['properties']['筆ID']
    refute f['properties'].key?('筆id')
    refute f['properties'].key?('_source')
  end

  # 数値 id は JavaScript で安全に扱える範囲に収まり、同じ入力なら毎回同じ値になる（#4）
  def test_numeric_id_is_safe_and_deterministic
    input = raw_feature(fude_id: 'H1', source: '01638-4601-1') + "\n"
    ids = 2.times.map do
      out, = run_script('fude_from_mojxml_rs.rb', env: { 'PREF' => '01' }, stdin: input)
      parse_rs(out).first['id']
    end
    assert_equal ids[0], ids[1]
    assert_operator ids[0], :<=, (1 << 53) - 1
    assert_operator ids[0], :>=, 0
  end

  # ファイル名が無いと重複した ID を作ってしまうので止める
  def test_aborts_without_source
    _, err, st = run_script('fude_from_mojxml_rs.rb', env: { 'PREF' => '01' },
                            stdin: raw_feature(fude_id: 'H1') + "\n")
    refute st.success?
    assert_match '_source', err
  end

  def test_ndjson_out_matches_stdout
    Dir.mktmpdir do |dir|
      input = [raw_feature(fude_id: 'H1', source: '01638-4601-1'),
               raw_feature(fude_id: 'H1', source: '01207-4601-1', city: '01207')].join("\n") + "\n"
      out, err, st = run_script('fude_from_mojxml_rs.rb',
                                env: { 'PREF' => '01', 'NDJSON_OUT' => dir }, stdin: input)
      assert st.success?, err
      saved = File.read(File.join(dir, '01', '01638', '01638.ndjson')) +
              File.read(File.join(dir, '01', '01207', '01207.ndjson'))
      assert_equal out.lines.sort, saved.lines.sort
    end
  end
end
