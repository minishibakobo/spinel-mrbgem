require "test_helper"
require "picoruby_build"

class TestExampleIntegration < Test::Unit::TestCase
  EXAMPLE = File.expand_path("../examples/accumulator", __dir__)
  ENTRIES = %w[Acc.add Acc.at Acc.label Acc.reset].freeze
  PROG_OUT = "slot 0: 3.0|3.0|TypeError: can't convert nil into Float|0.0\n"
  MAIN_OUT = "sum 100000.0 bad 0\npast the end 1 TypeError\n"
  BOARD = %w[-mcpu=cortex-a9 -marm -ffunction-sections -fdata-sections].freeze

  BOARD_CONFIG = <<~RUBY.freeze
    MRuby::CrossBuild.new("board") do |conf|
      conf.toolchain("gcc")
      conf.cc.command = "arm-none-eabi-gcc"
      conf.linker.command = "arm-none-eabi-ld"
      conf.archiver.command = "arm-none-eabi-ar"
      conf.cc.host_command = "cc"
      conf.cc.flags.concat(#{BOARD.inspect})
      conf.cc.defines.concat(%w[MRB_INT32 MRB_WORD_BOXING MRB_32BIT MRB_UTF8_STRING])
      conf.picoruby(alloc_estalloc: false)
      #{PicoRubyBuild.gem_line("acc")}
    end
  RUBY

  def setup
    omit("spinel, cc and PICORUBY_ROOT are required") unless PicoRubyBuild.available?
  end

  %i[mruby mrubyc].each do |vm|
    define_method("test_the_example_runs_on_#{vm}") do
      dir = build(PicoRubyBuild.host_config(vm, %w[acc]))
      assert_equal PROG_OUT, PicoRubyBuild.run(vm, dir, %w[acc], File.read("#{EXAMPLE}/prog.rb"))
    end
  end

  def test_c_calls_the_example_through_its_typed_entries
    dir = build(PicoRubyBuild.host_config(:mruby, %w[acc]))
    libs = RbConfig::CONFIG["host_os"].include?("linux") ? %w[-lm -lcrypt] : %w[-lm]
    link("cc", "-O1", "-I#{dir}/build/host/mrbgems/picoruby-acc/gen/include", "#{EXAMPLE}/main.c", "#{dir}/build/host/lib/libmruby.a", *libs) do |main|
      assert_runs([main])
    end
  end

  def test_the_example_runs_on_a_newlib_board
    omit("arm-none-eabi-gcc is required") if Fixtures.which("arm-none-eabi-gcc").empty?
    dir = build(BOARD_CONFIG)
    link("arm-none-eabi-gcc", *BOARD, "-Wl,--gc-sections", "--specs=rdimon.specs", "-Wl,-z,max-page-size=0x1000",
         "-I#{dir}/build/board/mrbgems/picoruby-acc/gen/include", "#{EXAMPLE}/main.c", "#{dir}/build/board/lib/libmruby.a", "-lc", "-lm") do |main|
      omit("qemu-arm is required to run the board program") if Fixtures.which("qemu-arm").empty?
      assert_runs(["qemu-arm", main])
    end
  end

  # Builds PicoRuby with +config+ and the example's gem, and returns PicoRubyBuild.build's directory.
  #: (String) -> String
  def build(config)
    dir = nil
    capture_output do
      dir = PicoRubyBuild.build(config) do |tmp|
        SpinelMrbgem::CLI.run(["#{EXAMPLE}/kernel.rb", *ENTRIES, "-o", "acc", "-d", tmp], spinel: SpinelMrbgem::Spinel.new(bin: Fixtures.spinel))
      end
    end
    dir
  end

  # Links +cmd+ into a program and gives its path to the block.
  #: (*String) { (String) -> void } -> void
  def link(*cmd)
    Dir.mktmpdir do |tmp|
      main = File.join(tmp, "main")
      out, status = Open3.capture2e(*cmd, "-o", main)
      assert status.success?, out
      yield main
    end
  end

  # The C program calls the kernel through its typed entries and prints what it summed.
  #: (Array[String]) -> void
  def assert_runs(cmd)
    out, = Open3.capture2e(*cmd)
    assert_equal MAIN_OUT, out
  end
end
