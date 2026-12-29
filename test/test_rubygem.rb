require "test_helper"

class TestRubygem < Test::Unit::TestCase
  def setup
    @gem = SpinelMrbgem::Rubygem.new(Fixtures.tiny_text_spec)
  end

  def test_reads_where_the_gem_s_requires_resolve_and_its_signatures
    assert_equal [File.join(Fixtures::TINY_TEXT, "lib")], @gem.includes
    assert_equal "tiny/text", @gem.feature
    assert_equal [File.join(Fixtures::TINY_TEXT, "sig")], @gem.sigs
  end

  def test_the_entries_are_the_public_module_methods_of_required_arguments
    assert_equal %w[TinyText.plain TinyText.ratio TinyText.shout TinyText.squeeze TinyText.vowels], @gem.entries
  end

  def test_the_classes_come_namespace_and_superclass_first
    assert_equal Fixtures.tally_classes, SpinelMrbgem::Rubygem.new(Fixtures.tally_spec).classes
    assert_equal %w[TinyText TinyText::Count], @gem.classes.map(&:path)
  end

  def gem_of(files, name: "slab", extensions: [])
    dir = Dir.mktmpdir
    root = File.join(dir, "gems/#{name}-1.0")
    files.each do |file, body|
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      File.write(File.join(root, file), body)
    end
    spec = Gem::Specification.new { |s| s.name = name; s.version = "1.0"; s.extensions = extensions }
    spec.loaded_from = File.join(dir, "specifications/#{name}-1.0.gemspec")
    yield SpinelMrbgem::Rubygem.new(spec), root
  ensure
    FileUtils.remove_entry(dir)
  end

  def test_names_the_methods_the_gem_adds_to_the_builtin_classes
    ruby = "class String\n  def cut(a, b = 1, k: 2, &c) = self\n  def +(o) = o\n  private def hid = 1\nend\nclass NilClass\n  def blank? = true\nend\nclass Object\n  def shown = 1\nend\n"
    gem_of({ "lib/slab.rb" => ruby }) do |gem, _|
      assert_equal({ "NilClass" => [["blank?", []]], "String" => [["cut", %w[req opt key block]]] }, gem.reopened)
      assert_equal %w[Object#shown String#+], gem.uncarried
      assert_empty gem.classes
    end
  end

  def test_names_the_methods_spinel_s_table_may_leave_out
    ruby = "module Slab\n  class << self\n    def cut(a, b = 1) = a\n    def each_edge(a) = yield(a)\n    def full(a) = a\n    private def hid = 1\n  end\n  def self.own(a = 1) = a\n  class Name < String\n    def ==(o) = true\n    attr_accessor :n\n  end\n  class Edge\n    def ==(o) = true\n    alias same? ==\n    def len = 1\n  end\nend\n"
    gem_of({ "lib/slab.rb" => ruby }) do |gem, _|
      assert_equal({ "Slab" => [["cut", %w[req opt]], ["each_edge", ["req"]]] }, gem.unlisted("singleton"))
      assert_equal({ "Slab::Edge" => [["same?", ["req"]]], "Slab::Name" => [["==", ["req"]], ["n", []], ["n=", ["req"]]] }, gem.unlisted("instance"))
    end
  end

  def test_a_class_of_string_names_it
    gem_of({ "lib/slab.rb" => "class Slab < String; end\n" }) { |gem, _| assert_equal [["Slab", "String"]], gem.classes.map(&:superclass).zip(gem.classes.map(&:path)).map(&:reverse) }
  end

  def test_a_gem_with_an_extension_names_its_directory_and_can_have_the_extension_as_its_feature
    library = "lib/slab.#{RbConfig::CONFIG["DLEXT"]}"
    gem_of({ library => "", "ext/slab/extconf.rb" => "" }, extensions: ["ext/slab/extconf.rb"]) do |gem, root|
      assert_equal ["slab", [root]], [gem.feature, gem.extensions]
    end
  end

  def test_refuses_a_default_gem
    spec = Gem::Specification.new { |s| s.name = "kit"; s.version = "1.0" }
    spec.loaded_from = File.join(Gem.default_specifications_dir, "kit-1.0.gemspec")
    error = assert_raise(SpinelMrbgem::Error) { SpinelMrbgem::Rubygem.new(spec) }
    assert_equal "kit-1.0 is a default gem of Ruby; spinel-mrbgem compiles a gem installed in its own directory", error.message
  end

  def test_names_the_files_it_looked_for_when_the_gem_has_no_feature
    spec = Fixtures.tiny_text_spec.dup
    spec.name = "tiny-word"
    error = assert_raise(SpinelMrbgem::Error) { SpinelMrbgem::Rubygem.new(spec).feature }
    assert_include error.message, "has none of tiny-word.rb, tiny/word.rb in "
  end
end

class TestRubygemDynamic < Test::Unit::TestCase
  def setup
    @gem = SpinelMrbgem::Rubygem.new(Fixtures.lively_spec)
  end

  def test_the_classes_leave_out_a_module_that_is_still_to_autoload
    assert_equal %w[Lively Lively::Error Lively::Greeter], @gem.classes.map(&:path)
  end

  def test_the_classes_and_the_loaded_files_take_in_what_the_gem_autoloads
    assert_equal %w[Lively Lively::Error Lively::Format Lively::Greeter], @gem.classes(autoload: true).map(&:path)
    assert_equal %w[lively lively/format], @gem.loaded.map(&:first).sort
  end

  def test_the_members_name_the_methods_each_class_defines_once_the_gem_is_required
    members = @gem.members
    assert_equal %w[copies each_char_of fail! label name note recite say_bye say_hello table tidy twin], members["Lively::Greeter"][0]
    assert_equal [], members["Lively::Greeter"][1]
    assert_equal [[], []], members["Lively"]
    assert_not_include members.keys, "Lively::Error"
  end

  def test_the_gems_to_load_are_whole_gems_less_those_spinel_has_a_package_of
    Dir.mktmpdir do |packages|
      assert_equal [[Fixtures::LIVELY, ["lib"]]], @gem.dynamic_gems(packages)
      FileUtils.mkdir_p(File.join(packages, "lively"))
      assert_equal [], @gem.dynamic_gems(packages)
    end
  end
end
