require "test_helper"
require "build_cache"

class TestCallIntegration < Test::Unit::TestCase
  EXPECTED = <<~OUT
    add 0 42
    half 0 1.5
    greet 0 hi, world
    even? 0 1
    check raised 1 ArgumentError: negative
    check 0 7 [] []
    nully 0 3 0
    blen 0 4
    ignore 0
    big 1
    slot 0 0.5
    slot nil raised 1 TypeError: can't convert nil into Float
    count 0 7
    count nil raised 1 TypeError: no implicit conversion of nil into Integer
  OUT

  def test_the_typed_entries_answer_plain_c_callers
    omit("spinel and cc are required") if Fixtures.spinel.empty? || Fixtures.which("cc").empty?
    libs = RbConfig::CONFIG["host_os"].include?("linux") ? "-lm -lcrypt" : "-lm"
    dir = BuildCache.build(->(built) { BuildCache.run({}, "make", chdir: built) }) do |tmp|
      Fixtures.calc_tree(tmp)
      FileUtils.cp(Fixtures::CALL_HOST, tmp)
      File.write("#{tmp}/Makefile", <<~MAKE)
        CC = cc
        CFLAGS = -O1 -w -Igen/include -Igen/src -DSP_INT_OVERFLOW_MODE_RAISE
        host: call_host.o $(patsubst %.c,%.o,$(filter-out gen/src/binding.c,$(wildcard gen/src/*.c)))
        \t$(CC) $^ #{libs} -o $@
      MAKE
    end
    assert_equal EXPECTED, Open3.capture2e("#{dir}/host").first
  end
end
