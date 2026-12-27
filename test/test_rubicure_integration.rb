require "test_helper"
require "bundler"
require "picoruby_build"

class TestRubicureIntegration < Test::Unit::TestCase
  EXAMPLE = File.expand_path("../examples/rubicure", __dir__)
  GEM_HOME = File.join(EXAMPLE, "gem_home")

  def setup
    installed = File.file?(File.join(GEM_HOME, "specifications/rubicure-4.2.3.gemspec"))
    return if PicoRubyBuild.available? && Fixtures.fluxpinel? && installed
    omit("SPINEL (a built spinel with fluxpinel), cc, PICORUBY_ROOT and the gems of examples/rubicure in gem_home are required")
  end

  { mruby: [%(conf.gem gemdir: #{PicoRubyBuild::ENUM_EXT.inspect})], mrubyc: [] }.each do |vm, lines|
    define_method("test_rubicure_runs_on_#{vm}") do
      dir = PicoRubyBuild.build(PicoRubyBuild.host_config(vm, %w[rubicure], dynamic: true, lines:)) { generate(_1) }
      out = PicoRubyBuild.run(vm, dir, %w[rubicure], File.read("#{EXAMPLE}/prog.rb"), stderr: false)
      assert_equal File.read("#{EXAMPLE}/prog.out"), out
    end
  end

  #: (String) -> void
  def generate(dir)
    env = Bundler.unbundled_env.merge("GEM_HOME" => GEM_HOME, "GEM_PATH" => GEM_HOME, "SPINEL" => Fixtures.spinel)
    out, status = Open3.capture2e(env, RbConfig.ruby, File.expand_path("../spinel-mrbgem.rb", __dir__), "--gem", "rubicure", "--dynamic", "-d", dir,
                                  unsetenv_others: true)
    assert status.success?, out
  end
end
