require "test_helper"
require "build_cache"
require "test_call_integration"

class TestNewlibIntegration < Test::Unit::TestCase
  def test_the_gem_runs_on_a_32_bit_newlib_board
    omit("spinel and arm-none-eabi-gcc are required") if [Fixtures.spinel, Fixtures.which("arm-none-eabi-gcc")].any?(&:empty?)
    dir = BuildCache.build(->(built) { BuildCache.run({}, "make", chdir: built) }) do |tmp|
      _, lib = Fixtures.calc_tree(tmp, cc: "arm-none-eabi-gcc")
      assert lib.newlib
      FileUtils.cp(Fixtures::CALL_HOST, tmp)
      File.write("#{tmp}/Makefile", <<~MAKE)
        CC = arm-none-eabi-gcc -mcpu=cortex-a9 -marm
        CFLAGS = -O2 -ffunction-sections -fdata-sections -Werror=implicit-function-declaration \\
          -include gen/src/newlib/sp_newlib_config.h -Igen/src/newlib -Igen/include -Igen/src #{[*lib.defines.map { "-D#{_1}" }, *lib.cflags].join(" ")}
        host.elf: call_host.o $(patsubst %.c,%.o,$(filter-out gen/src/binding.c,$(wildcard gen/src/*.c))) libspinel_newlib.a
        \t$(CC) --specs=rdimon.specs -Wl,-z,max-page-size=0x1000 -Wl,--gc-sections $(filter %.o,$^) \\
          -Wl,--start-group -lc -lrdimon -lgcc -Wl,--end-group libspinel_newlib.a -lm -o $@
        libspinel_newlib.a: gen/src/newlib/sp_newlib.o
        \tarm-none-eabi-ar rcs $@ $^
      MAKE
    end
    omit("qemu-arm is required to run the board program") if Fixtures.which("qemu-arm").empty?
    assert_equal TestCallIntegration::EXPECTED, Open3.capture2e("qemu-arm", "#{dir}/host.elf").first
  end
end
