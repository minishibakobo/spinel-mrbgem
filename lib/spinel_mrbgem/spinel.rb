require "json"
require "open3"
require "rbconfig"
require "tmpdir"

module SpinelMrbgem
  # One exported module method: its Ruby name, its C name and the C signature spinel's header states.
  Entry = Data.define(:mod, :name, :cname, :ret, :params) do
    # The suffix of every C function spinel-mrbgem generates for this entry (`K.even?` is `K_even_p`).
    #: () -> String
    def func = "#{mod}_#{cname.delete_prefix("sp_#{mod}_s_")}"
  end

  # A class or module of a rubygem that the VM gets a class or module for: its constant path, its
  # kind (class, module or exception) and the path of its superclass. The kind reopened is a builtin class
  # of the VM that gets the methods the gem adds to it, and the kinds singleton and
  # instance stand beside a class or module of the gem for methods that spinel exports through the bridge only.
  Klass = Data.define(:path, :kind, :superclass) do
    # The constant spinel exports for it: the bridge's module of the methods for the kinds reopened,
    # singleton and instance, and none for an exception.
    #: () -> String?
    def export
      case kind
      when "exception" then nil
      when "reopened", "singleton", "instance" then "SpinelMrbgem#{kind.capitalize}#{path.gsub("::", "_")}"
      else path
      end
    end
  end

  # What spinel's library output gives for one kernel. +newlib+ is true when spinel built it for a
  # board whose C library is newlib, and then +runtime_dir+ holds spinel's `newlib/` header layer.
  # +classes+ are the classes the kernel's bridge exports (Proxy), and +archives+ the static libraries
  # of the C extensions the kernel loads.
  Library = Data.define(:name, :kernel_c, :kernel_h, :entries, :runtime_dir, :defines, :cflags, :libs, :ldflags, :sources, :newlib, :classes, :archives) do
    #: (?archives: Array[String], **untyped) -> void
    def initialize(archives: [], **rest) = super

    # Whether the kernel loads a C extension, which spinel's runtime then carries the C API for.
    #: () -> bool
    def cext? = defines.include?("SP_CEXT")
  end

  # The C extensions spinel built: the directories of the gems that hold them, the directories a
  # `require` finds them in, and what a kernel that loads them links (`--link`).
  Extensions = Data.define(:dirs, :includes, :links) do
    # The search paths of the libraries they link.
    #: () -> Array[String]
    def ldflags = links.grep(/\A-L/)

    # Whether +path+ is the static library of one of them, or its variant for a library with threads.
    #: (String) -> bool
    def archive?(path) = links.include?(path) || links.include?(path.sub(/_mt\.a\z/, ".a"))
  end
  Extensions::NONE = Extensions.new(dirs: [], includes: [], links: [])

  # Drives the spinel compiler and reads its library contract.
  class Spinel
    #: (?bin: String) -> void
    def initialize(bin: ENV.fetch("SPINEL", "spinel"))
      @bin = bin
    end

    #: () -> String
    def root
      path = @bin.include?("/") ? File.expand_path(@bin) : ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).map { File.join(_1, @bin) }.find { File.executable?(_1) }
      raise Error, "spinel not found: #{@bin}" unless path
      [File.dirname(path), File.expand_path("..", File.dirname(path))].find { File.file?(File.join(_1, "lib", "spinel_rt.h")) } or
        raise Error, "#{path} has no lib/spinel_rt.h beside it or in its parent directory"
    end

    # Has spinel build the C extensions of the gem in each of +dirs+ for the C compiler +cc+, from the gem's
    # `extconf.rb`, and keeps them in the directory +cache+. A gem that spinel cannot build is named in the
    # error with spinel's reason.
    #: (Array[String], cache: String, ?cc: String?) -> Extensions
    def extensions(dirs, cache:, cc: nil)
      return Extensions::NONE if dirs.empty?
      lines = dirs.flat_map { |dir| build_extensions(dir, cache, cc) }
      values = ->(kind) { lines.filter_map { |k, v| v if k == kind }.uniq }
      Extensions.new(dirs:, includes: values.("include"), links: values.("link"))
    end

    # Compiles +kernel+ into a library named +name+ exporting +entries+ (`Mod.method`). +cc+ is the
    # build's C compiler; every spinel run gets it as `--cc=<cc>`, so spinel sizes Integer to that target.
    # A `require` also resolves in each directory of +includes+, and +rbs+ is a directory of RBS
    # signatures for the kernel's methods. With +classes+, the kernel holds Proxy.bridge for them:
    # spinel exports the bridge and each class and module of +classes+ through `--ext-class`. The kernel's
    # `require`s find +extensions+, built for the same +cc+.
    #: (String, Array[String], name: String, ?cc: String?, ?includes: Array[String], ?rbs: String?, ?classes: Array[Klass], ?extensions: Extensions) -> Library
    def compile(kernel, entries, name:, cc: nil, includes: [], rbs: nil, classes: [], extensions: Extensions::NONE)
      kernel = File.expand_path(kernel)
      flags = [*(cc ? ["--cc=#{cc}"] : []), *roots(includes, rbs, extensions)]
      ext = ext(name, entries, classes)
      Dir.mktmpdir do |dir|
        c_path = File.join(dir, "#{name}_spinel.c")
        run(dir, kernel, *flags, "-c", "--no-line-map", *ext, "-o", c_path)
        run(dir, kernel, *flags, *ext, "--emit-symbol-map")
        cnames = symbol_map(Dir[File.join(dir, "*.symbols.json")].first)
        header = File.read(c_path.sub(/\.c\z/, ".h"))
        build = build_report(run(dir, kernel, *flags, "--print-build"), extensions)
        Library.new(name:, kernel_c: File.read(c_path), kernel_h: header,
                    entries: entries.map { |e| entry(e, cnames, header) }, classes:, **build)
      end
    end

    # Whether the library of +kernel+ that exports +classes+ starts threads: spinel builds it with
    # `SP_THREADS`. +name+, +includes+, +rbs+ and +extensions+ are as for #compile.
    #: (String, name: String, classes: Array[Klass], ?includes: Array[String], ?rbs: String?, ?extensions: Extensions) -> bool
    def threads?(kernel, name:, classes:, includes: [], rbs: nil, extensions: Extensions::NONE)
      Dir.mktmpdir do |dir|
        report = run(dir, File.expand_path(kernel), *roots(includes, rbs, extensions), "-c", *ext(name, [], classes), "-o", File.join(dir, "probe.c"), "--print-build")
        build_report(report, extensions)[:defines].include?("SP_THREADS")
      end
    end

    # The absolute path of each file spinel loads for +kernel+, the kernel first, with a `require`
    # also resolving in each directory of +includes+.
    #: (String, ?includes: Array[String]) -> Array[String]
    def load_files(kernel, includes: [])
      Dir.mktmpdir do |dir|
        run(dir, File.expand_path(kernel), *roots(includes, nil, Extensions::NONE), "--dump-load-graph").lines.filter_map { |l| l.chomp.split(" ", 3)[2] if l.start_with?("file ") }
      end
    end

    private

    # The flags of the library +name+ that exports +entries+ and, through the bridge, +classes+.
    #: (String, Array[String], Array[Klass]) -> Array[String]
    def ext(name, entries, classes)
      exported = classes.filter_map(&:export)
      bridge = classes.empty? ? [] : ["#{Proxy::BRIDGE}.it"]
      flags = ["--ext-init", "#{name}_spinel", "--ext-entry", [*entries, *bridge].join(",")]
      flags + (classes.empty? ? [] : ["--ext-class", [Proxy::BRIDGE, *exported].join(",")])
    end

    #: (Array[String], String?, Extensions) -> Array[String]
    def roots(includes, rbs, extensions)
      [*[*includes, *extensions.includes].flat_map { ["-I", _1] }, *(rbs ? ["--rbs", rbs] : []), *extensions.links.flat_map { ["--link", _1] }]
    end

    # The `[kind, value]` lines that spinel's extension builder reports for the gem in +dir+.
    #: (String, String, String?) -> Array[[String, String]]
    def build_extensions(dir, cache, cc)
      gem = File.basename(dir)
      tool = [root, File.join(root, "bin")].map { File.join(_1, "spinel-cext-build") }.find { File.executable?(_1) } or
        raise Error, "#{gem} has a C extension, and the spinel in #{root} has no spinel-cext-build to build it"
      ruby = { "SPIN_CEXT_RUBY" => ENV.fetch("SPIN_CEXT_RUBY", RbConfig.ruby) }
      out, err, status = Open3.capture3(ruby, tool, "--flags", dir, cache, *cc)
      raise Error, "spinel cannot build the C extension of #{gem}#{" for #{cc}" if cc}:\n#{err}" unless status.success?
      raise Error, "spinel cannot build the C extension of #{gem}: it has no ext/**/extconf.rb" if out.empty?
      out.lines.map { _1.chomp.split("\t", 2) }
    end

    #: (String, *String) -> String
    def run(dir, *args)
      out, status = Open3.capture2e(@bin, *args, chdir: dir)
      raise Error, "spinel #{args.join(' ')} failed:\n#{out}" unless status.success?
      out
    end

    #: (String?) -> Hash[String, String]
    def symbol_map(path)
      raise Error, "spinel wrote no symbol map" unless path
      JSON.parse(File.read(path)).fetch("symbols").to_h { |s| [s["ruby"], s["c"]] }
    end

    # Reads `--print-build` into the build settings. A report that lists the runtime's `newlib/`
    # directory sets +newlib+, and its `-include` of `newlib/sp_newlib_config.h` stays out of +cflags+.
    # A library directory that spinel names adds the `include` beside it to +cflags+. A runtime that carries
    # +extensions+ (`libspinel_cext_rt.a`) adds the define `SP_CEXT`.
    #: (String, Extensions) -> { runtime_dir: String, defines: Array[String], cflags: Array[String], libs: Array[String], ldflags: Array[String], sources: Array[String], newlib: bool, archives: Array[String] }
    def build_report(text, extensions)
      lines = text.lines.map { |l| l.chomp.split(" ", 2) }
      values = ->(kind) { lines.filter_map { |k, v| v if k == kind } }
      runtime = values.("runtime").first or raise Error, "spinel did not report its runtime"
      runtime_dir = File.dirname(runtime)
      newlib = File.join(runtime_dir, "newlib")
      libs, ldflags = values.("lib").partition { _1.start_with?("-l") }
      headers = ldflags.grep(/\A-L.*\/lib\z/).map { File.join(File.dirname(_1.delete_prefix("-L")), "include") }.select { File.directory?(_1) }
      archives, objects = values.("link").partition { extensions.archive?(_1) }
      cext = File.basename(runtime).start_with?("libspinel_cext_rt")
      { runtime_dir:,
        defines: values.("define").map { _1.delete_prefix("-D") } + (cext ? ["SP_CEXT"] : []),
        cflags: values.("cflag") - ["-include #{newlib}/sp_newlib_config.h"] + headers.map { "-I#{_1}" },
        libs: libs.map { _1.delete_prefix("-l") },
        ldflags: ldflags + extensions.ldflags,
        sources: objects.map { source_of(_1) },
        archives:,
        newlib: values.("include").include?(newlib) }
    end

    # The C source of an object spinel links: a package's `sp_<name>.o`, or its `_mt` variant.
    #: (String) -> String
    def source_of(object)
      source = object.sub(/(_mt)?\.[oa]\z/, ".c")
      raise Error, "spinel links #{object}, which has no C source beside it to build into the gem" unless File.file?(source)
      source
    end

    #: (String, Hash[String, String], String) -> Entry
    def entry(ruby_name, cnames, header)
      mod, name = ruby_name.split(".", 2)
      cname = cnames.fetch(ruby_name) { raise Error, "spinel did not export #{ruby_name}" }
      m = header.match(/^(.+?)\s*\b#{cname}\((.*)\);$/) or raise Error, "#{cname} is missing from spinel's header"
      params = m[2] == "void" ? [] : m[2].split(",").map { |p| p.strip.sub(/\s*\b\w+\z/, "") }
      Entry.new(mod:, name:, cname:, ret: m[1].strip, params:)
    end
  end
end
