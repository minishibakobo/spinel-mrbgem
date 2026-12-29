require "test_helper"
require "bundler"
require "picoruby_build"

class TestCextIntegration < Test::Unit::TestCase
  EXAMPLE = File.expand_path("../examples/cext", __dir__)
  GEM_HOME = File.join(EXAMPLE, "gem_home")
  GEMS = %w[bcrypt fast_blank reckon parley].freeze

  def setup
    omit("the gems of examples/cext in gem_home are required") unless File.file?(File.join(GEM_HOME, "specifications/bcrypt-3.1.22.gemspec"))
  end

  %i[mruby mrubyc].each do |vm|
    define_method("test_rubygems_with_c_extensions_run_on_#{vm}") do
      omit("spinel, cc and PICORUBY_ROOT are required") unless PicoRubyBuild.available?
      dir = PicoRubyBuild.build(PicoRubyBuild.host_config(vm, GEMS, libc: true)) { |tmp| GEMS.each { generate(_1, tmp) } }
      assert_equal File.read("#{EXAMPLE}/prog.out"), PicoRubyBuild.run(vm, dir, GEMS, File.read("#{EXAMPLE}/prog.rb"))
    end
  end

  def test_the_program_answers_as_in_cruby
    out, status = Open3.capture2e(env, RbConfig.ruby, *GEMS.map { "-r#{_1}" }, "#{EXAMPLE}/prog.rb", unsetenv_others: true)
    assert_equal [true, File.read("#{EXAMPLE}/prog.out")], [status.success?, out]
  end

  def test_a_gem_of_the_driver_itself_is_written
    omit("spinel is required") if Fixtures.spinel.empty?
    Dir.mktmpdir do |dir|
      generate("websocket-driver", dir)
      assert_match(/"WebSocket::Driver::Client", "class", "WebSocket::Driver::Hybi"/, File.read(File.join(dir, "picoruby-websocket_driver/mrbgem.rake")))
    end
  end

  def env = Bundler.unbundled_env.merge("GEM_HOME" => GEM_HOME, "GEM_PATH" => "#{GEM_HOME}:#{Fixtures::GEM_HOME}", "SPINEL" => Fixtures.spinel)

  #: (String, String) -> void
  def generate(name, dir)
    out, status = Open3.capture2e(env, RbConfig.ruby, File.expand_path("../spinel-mrbgem.rb", __dir__), "--gem", name, "-d", dir, unsetenv_others: true)
    assert status.success?, out
  end
end
