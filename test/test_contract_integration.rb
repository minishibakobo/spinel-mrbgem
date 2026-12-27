require "test_helper"

class TestContractIntegration < Test::Unit::TestCase
  Compiler = Struct.new(:command, :flags)
  Build = Struct.new(:cc)

  HOST = <<~CPP
    #include <cstdio>
    #include <vector>
    extern "C" {
    #include "spinel_mrbgem/one.h"
    #include "spinel_mrbgem/two.h"
    }
    int main() {
      std::vector<int> own;
      for (int i = 0; i < 4; i++) own.push_back(i);
      intptr_t a = 0, b = 0;
      one_init();
      two_init();
      int failed = two_Two_sum(-1, &b);
      std::printf("%zu %d %s %s\\n", own.size(), failed, two_error_class(), one_error_class());
      one_One_sum(5, &a);
      two_Two_sum(6, &b);
      std::printf("%d %d\\n", (int)a, (int)b);
    }
  CPP

  # A C++ static library whose function and template have the same names in each gem.
  ARCHIVE = <<~CPP
    #include <vector>
    extern "C" int total(int n) {
      std::vector<int> all;
      for (int i = 0; i < n; i++) all.push_back(i);
      int sum = 0;
      for (int each : all) sum += each;
      return sum;
    }
  CPP

  def setup
    omit("cc and c++ are required") unless %w[cc c++].all? { |c| system(c, "--version", out: File::NULL, err: File::NULL) }
    @tmp = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.remove_entry(@tmp) if @tmp
  end

  def sh(*cmd)
    out, status = Open3.capture2e(*cmd, chdir: @tmp)
    assert status.success?, "#{cmd.join(' ')}\n#{out}"
    out
  end

  def library(name, mod) = Fixtures.library([Fixtures.entry("sum", "sp_int", "sp_int", mod:)]).with(name:)

  # The entries of a library that no kernel is behind.
  def entries(name, mod) = <<~C
    #include "spinel_mrbgem/#{name}.h"
    int total(int n);
    static const char *failed = "";
    void #{name}_init(void) {}
    const char *#{name}_error_class(void) { return failed; }
    const char *#{name}_error_message(void) { return "negative"; }
    int #{name}_#{mod}_sum(#{SpinelMrbgem::Glue.params(library(name, mod).entries.first)}) {
      if (a0 < 0) { failed = "ArgumentError"; return 1; }
      *ret = total((int)a0);
      return 0;
    }
  C

  def test_two_sealed_objects_of_one_static_library_link_into_one_program
    FileUtils.mkdir_p("#{@tmp}/spinel_mrbgem")
    File.write("#{@tmp}/total.cpp", ARCHIVE)
    sh("c++", "-c", "total.cpp", "-o", "total.o")
    sh("ar", "rcs", "libtotal.a", "total.o")
    build = Build.new(Compiler.new("cc", []))
    { "one" => "One", "two" => "Two" }.each do |name, mod|
      lib = library(name, mod)
      File.write("#{@tmp}/spinel_mrbgem/#{name}.h", SpinelMrbgem::Glue.header(lib))
      File.write("#{@tmp}/#{name}.c", entries(name, mod))
      sh("cc", "-I.", "-c", "#{name}.c", "-o", "#{name}.o")
      names = SpinelMrbgem::Mrbgem.exports(lib, mrubyc: false).grep_v(/\Amrb_/)
      Rake::FileUtilsExt.verbose(false) { SpinelMrbgem::Mrbgem.seal(build, "#{@tmp}/#{name}_sealed.o", ["#{@tmp}/#{name}.o", "#{@tmp}/libtotal.a"], names) }
      defined = sh("nm", "-g", "#{name}_sealed.o").lines.filter_map { _1.split.last.delete_prefix("_") if _1.match?(/\h+ T /) }
      assert_equal names.sort, defined.sort
    end
    File.write("#{@tmp}/host.cpp", HOST)
    sh("c++", "-I.", "host.cpp", "one_sealed.o", "two_sealed.o", "-o", "host")
    assert_equal "4 1 ArgumentError \n10 15\n", sh("./host")
  end
end
