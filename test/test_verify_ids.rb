require_relative 'test_helper'

class TestVerifyIds < Minitest::Test
  def write_ndjson(dir, features)
    path = File.join(dir, '01', '01638', '01638.ndjson')
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, features.map { |f| "\x1e#{JSON.dump(f)}\n" }.join)
  end

  def feature(gid, id)
    { 'type' => 'Feature', 'id' => id, 'properties' => { 'global_id' => gid }, 'geometry' => nil }
  end

  def test_passes_when_unique
    Dir.mktmpdir do |dir|
      write_ndjson(dir, [feature('01_a_1', 1), feature('01_b_1', 2)])
      out, _, st = run_script('verify_ids.rb', File.join(dir, '01'))
      assert st.success?, out
      assert_match 'OK', out
    end
  end

  def test_fails_on_duplicate_global_id
    Dir.mktmpdir do |dir|
      write_ndjson(dir, [feature('01_01638_1', 1), feature('01_01638_1', 1)])
      out, _, st = run_script('verify_ids.rb', File.join(dir, '01'))
      refute st.success?
      assert_match '重複 01_01638_1: 2 件', out
    end
  end

  def test_fails_on_numeric_id_clash
    Dir.mktmpdir do |dir|
      write_ndjson(dir, [feature('01_a_1', 7), feature('01_b_1', 7)])
      out, _, st = run_script('verify_ids.rb', File.join(dir, '01'))
      refute st.success?
      assert_match '数値 id の衝突: 1 件', out
    end
  end

  def test_fails_when_no_ndjson
    Dir.mktmpdir do |dir|
      _, _, st = run_script('verify_ids.rb', dir)
      refute st.success?
    end
  end
end
