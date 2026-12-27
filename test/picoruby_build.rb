require "build_cache"

# Builds PicoRuby with the gems of a test and runs a program on it.
module PicoRubyBuild
  ROOT = ENV.fetch("PICORUBY_ROOT", "")
  ENUM_EXT = File.join(ROOT, "mrbgems/picoruby-mruby/lib/mruby/mrbgems/mruby-enum-ext")
  # What a build writes into the checkouts of PicoRuby and spinel, and what no build reads there.
  GENERATED = %r{\A(\.git|bin|build|lib/pch|fluxpinel/build|test|docs|benchmark)/|\Asrc/version\.c\z|/_autogen_|\.(o|d|a|log)\z}

  BINARIES = { mruby: "picoruby", mrubyc: "femtoruby" }.freeze

  module_function

  #: () -> bool
  def available? = !Fixtures.spinel.empty? && !Fixtures.which("cc").empty? && File.file?(File.join(ROOT, "Rakefile"))

  # The build config of the host for +vm+ with the gems named +gems+ beside it. With +dynamic+, the VM leaves libc's
  # allocation to Fluxpinel. +lines+ go before the gems.
  #: (Symbol, Array[String], ?dynamic: bool, ?lines: Array[String]) -> String
  def host_config(vm, gems, dynamic: false, lines: [])
    settings = {
      mruby: <<~RUBY,
        conf.cc.defines.concat(%w[MRB_INT64 MRB_NO_BOXING MRB_UTF8_STRING])
        conf.picoruby(alloc_estalloc: false)
        conf.gembox "minimum"
        conf.gem core: "picoruby-bin-picoruby"
      RUBY
      mrubyc: <<~RUBY,
        conf.cc.defines.concat(%w[PICORB_INT64 MRBC_TICK_UNIT=4 MRBC_TIMESLICE_TICK_COUNT=3 MRBC_USE_STRING_UTF8])
        conf.femtoruby#{"(alloc_libc: false)" if dynamic}
        conf.gembox "minimum"
        conf.gem core: "picoruby-require"
      RUBY
    }.fetch(vm)
    <<~RUBY
      MRuby::Build.new do |conf|
        conf.toolchain
        conf.cc.defines << "PICORB_PLATFORM_POSIX"
        conf.linker.library_paths << __dir__
      #{[*settings.lines(chomp: true), *lines, *gems.map { gem_line(_1) }].map { "  #{_1}\n" }.join}end
    RUBY
  end

  #: (String) -> String
  def gem_line(name) = %(conf.gem gemdir: File.join(__dir__, "picoruby-#{name}"))

  # Builds PicoRuby with +config+ beside the files the block writes into the directory it gets, and returns the
  # directory that holds those files and the build in `build/`.
  #: (String) { (String) -> void } -> String
  def build(config)
    BuildCache.build(method(:make), reads: tools) do |tmp|
      yield tmp
      File.write(File.join(tmp, "build.rb"), config)
    end
  end

  # What the program +source+ prints on +vm+ of the host build in +dir+, after a `require` of each of +names+ on mruby/c:
  # to stdout and stderr, or with +stderr+ false to stdout only.
  #: (Symbol, String, Array[String], String, ?stderr: bool) -> String
  def run(vm, dir, names, source, stderr: true)
    Dir.mktmpdir do |tmp|
      program = File.join(tmp, "prog.rb")
      File.write(program, (vm == :mrubyc ? names.map { %(require "#{_1}"\n) }.join : "") + source)
      IO.popen([File.join(dir, "build/host/bin", BINARIES.fetch(vm)), program, err: stderr ? %i[child out] : File::NULL], &:read)
    end
  end

  # Builds PicoRuby from the build config in +dir+. One build runs at a time, because each writes `src/version.c` in
  # the PicoRuby checkout.
  #: (String) -> void
  def make(dir)
    env = { "MRUBY_CONFIG" => "#{dir}/build.rb", "MRUBY_BUILD_DIR" => "#{dir}/build", "SPINEL" => Fixtures.spinel }
    BuildCache.lock(File.join(BuildCache::DIR, "picoruby")) do
      BuildCache.run(env, RbConfig.ruby, Gem.bin_path("rake", "rake"), chdir: ROOT)
    end
  end

  # The digest of PicoRuby and of spinel. The workers of a run take it from the process that starts them.
  #: () -> String
  def tools
    ENV["PICORUBY_BUILD_TOOLS"] ||= begin
      trees = [ROOT, SpinelMrbgem::Spinel.new(bin: Fixtures.spinel).root].map { BuildCache.digest(_1, less: GENERATED) }
      [*trees, Digest::SHA256.file(Fixtures.spinel).hexdigest].join
    end
  end
end

PicoRubyBuild.tools if PicoRubyBuild.available?
