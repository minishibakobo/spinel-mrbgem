require "open3"
require "rbconfig"

module SpinelMrbgem
  # An installed rubygem as spinel compiles it: the directories its `require`s resolve in, the
  # feature that loads it and its RBS signatures, with those of its runtime dependencies.
  class Rubygem
    ENTRIES = <<~'RUBY'.freeze
      feature, *roots = ARGV
      before = Object.constants
      require feature
      (Object.constants - before).sort.each do |c|
        mod = Object.const_get(c)
        next unless mod.is_a?(Module)
        mod.singleton_class.public_instance_methods(false).sort.each do |name|
          method = mod.method(name)
          file = method.source_location&.first
          next unless file && File.file?(file) && roots.any? { File.realpath(file).start_with?("#{_1}/") }
          puts "#{c}.#{name}" if name.match?(/\A\w+[?!]?\z/) && method.parameters.all? { |kind, _| kind == :req }
        end
      end
    RUBY

    WALK = <<~'RUBY'.freeze
      feature, autoload, *roots = ARGV
      own = ->(loc) { loc && loc[0] && File.file?(loc[0]) && roots.any? { File.realpath(loc[0]).start_with?("#{_1}/") } }
      before = Object.constants
      require feature
      found = {}
      seen = {}
      walk = lambda do |mod, kept|
        seen[mod] = true
        found[mod] = true
        mod.constants(false).sort.each do |c|
          loc = mod.const_source_location(c)
          next if mod.autoload?(c) && !(autoload == "autoload" && own.(loc))
          begin
            value = mod.const_get(c, false)
          rescue LoadError, NameError
            next
          end
          next unless value.is_a?(Module) && value.name == "#{mod.name}::#{c}" && !seen[value]
          kept = true if walk.(value, own.(mod.const_source_location(c)))
        end
        found.delete(mod) unless kept
        kept
      end
      (Object.constants - before).sort.each do |c|
        value = Object.const_get(c)
        walk.(value, own.(Object.const_source_location(c))) if value.is_a?(Module) && value.name == c.to_s && !seen[value]
      end
    RUBY

    CLASSES = (WALK + <<~'RUBY').freeze
      found.each_key do |mod|
        kind = !mod.is_a?(Class) ? "module" : mod <= Exception ? "exception" : "class"
        sup = mod.is_a?(Class) && (found.key?(mod.superclass) || kind == "exception" || mod.superclass == String) ? mod.superclass.name : "-"
        puts [mod.name, kind, sup].join(" ")
      end
    RUBY

    LOADED = (WALK + <<~'RUBY').freeze
      puts $LOADED_FEATURES.select { File.extname(_1) == ".rb" }
    RUBY

    UNLISTED = (WALK + <<~'RUBY').freeze
      kind = roots.shift
      plain_name = %r{\A[A-Za-z_]\w*[?!=]?\z|\A(?:\[\]=?|<=>|===?|=~|!~|<<|>>|<=|>=|\*\*|[-+*/%<>~^&|]|[+-]@)\z}
      lines = Hash.new { |h, file| h[file] = File.readlines(file) }
      found.each_key do |mod|
        next if mod.is_a?(Class) && mod <= Exception
        next if kind == "instance" && !mod.is_a?(Class)
        holder = kind == "instance" ? mod : mod.singleton_class
        holder.public_instance_methods(false).sort.each do |name|
          method = holder.instance_method(name)
          file, line = method.source_location
          text = kind == "instance" && mod <= String
          next unless name.match?(text ? plain_name : /\A[A-Za-z_]\w*[?!]?\z/) && (file.nil? || own.([file]))
          plain = file && lines[file][line - 1].match?(/\bdef\s+#{Regexp.escape(name.to_s)}/)
          plain &&= !((mod.method_defined?(name) || mod.private_method_defined?(name)) && mod.instance_method(name).source_location == method.source_location)
          plain &&= method.parameters.any? { |k, _| k != :req } || RubyVM::InstructionSequence.of(method)&.disasm&.include?("invokeblock")
          puts [mod.name, name, *method.parameters.map(&:first)].join(" ") if text || file.nil? || method.original_name != name || (kind == "singleton" && plain)
        end
      end
    RUBY

    REOPENED = <<~'RUBY'.freeze
      feature, *roots = ARGV
      own = ->(file) { file && File.file?(file) && roots.any? { File.realpath(file).start_with?("#{_1}/") } }
      values = [Array, FalseClass, Float, Hash, Integer, NilClass, String, Symbol, TrueClass]
      builtin = ObjectSpace.each_object(Module).select(&:name)
      methods = -> { builtin.flat_map { |k| k.public_instance_methods(false).map { [k, _1, k.instance_method(_1)] } } }
      native = []
      Kernel.prepend(Module.new do
        define_method(:require) do |name|
          held = methods.()
          loaded = super(name)
          file = $LOADED_FEATURES.last
          native.concat(methods.() - held) if loaded && File.extname(file) != ".rb" && own.(file)
          loaded
        end
      end)
      held = methods.()
      require feature
      (methods.() - held).each do |k, name, method|
        next unless native.include?([k, name, method]) || own.(method.source_location&.first)
        crosses = values.include?(k) && name.match?(/\A[A-Za-z_]\w*[?!]?\z/)
        puts [crosses ? "+" : "-", k.name, name, *method.parameters.map(&:first)].join(" ")
      end
    RUBY

    MEMBERS = (WALK + <<~'RUBY').freeze
      plain = %r{\A[A-Za-z_]\w*[?!=]?\z|\A(?:\[\]=?|<=>|===?|=~|!=|!~|<<|>>|<=|>=|\*\*|[-+*/%<>!~^&|]|[+-]@)\z}
      universal = [Object, Kernel, BasicObject]
      left = %i[method_missing respond_to_missing? initialize initialize_copy new allocate]
      found.each_key do |mod|
        next if mod.is_a?(Class) && mod <= Exception
        inst = mod.is_a?(Class) ? mod.public_instance_methods(true).reject { universal.include?(mod.instance_method(_1).owner) } : []
        sing = mod.singleton_class.public_instance_methods(true).reject { (universal + [Class, Module]).include?(mod.method(_1).owner) }
        { "i" => inst, "s" => sing }.each do |kind, names|
          (names - left).sort.each { puts [mod.name, kind, _1].join(" ") if _1.match?(plain) }
        end
      end
    RUBY

    attr_reader :spec

    # Takes the gem's Gem::Specification and refuses a default gem.
    #: (Gem::Specification) -> void
    def initialize(spec)
      raise Error, "#{spec.full_name} is a default gem of Ruby; spinel-mrbgem compiles a gem installed in its own directory" if spec.default_gem?
      @spec = spec
    end

    # The gem's require paths, then those of its runtime dependencies that are not default gems.
    #: () -> Array[String]
    def includes = specs.flat_map(&:full_require_paths).select { File.directory?(_1) }.uniq

    # The feature `require` loads the gem by: its name, or its name with each `-` as `/`, whichever has a
    # Ruby file or else a C extension.
    #: () -> String
    def feature
      names = [spec.name, spec.name.tr("-", "/")].uniq
      paths = spec.full_require_paths
      files = ["rb", *(RbConfig::CONFIG["DLEXT"] unless spec.extensions.empty?)].flat_map { |ext| names.map { [_1, "#{_1}.#{ext}"] } }
      files.find { |_, file| paths.any? { File.file?(File.join(_1, file)) } }&.first or
        raise Error, "#{spec.full_name} has none of #{files.map(&:last).join(', ')} in #{paths.join(', ')}"
    end

    # The directory of the gem and of each dependency that has a C extension to build.
    #: () -> Array[String]
    def extensions
      specs.reject { _1.extensions.empty? }.map(&:full_gem_path)
    end

    # The `sig/` directory of the gem and of each dependency that has one.
    #: () -> Array[String]
    def sigs = specs.map { File.join(_1.full_gem_path, "sig") }.select { File.directory?(_1) }

    # The gem's module methods (`Mod.method`) as CRuby has them once it requires the gem: the public
    # singleton methods, defined in the gem's own files, of each top-level module the require
    # defines, whose names C can carry and whose parameters are required positional ones.
    #: () -> Array[String]
    def entries = ruby(ENTRIES)

    # The classes and modules, defined in the gem's own files, that CRuby reaches by constant from
    # each top-level module the require defines; each namespace and superclass comes before what
    # it holds or derives. An exception class names its superclass whether or not the gem defines it, and so
    # does a class of String. A module the gem shares with a dependency is among them when it holds one of the
    # gem's. With +autoload+, CRuby also loads each constant the gem autoloads.
    #: (?autoload: bool) -> Array[Klass]
    def classes(autoload: false)
      list = ruby(CLASSES, autoload ? "autoload" : "-").map { |l| path, kind, sup = l.split(" "); Klass.new(path:, kind:, superclass: sup == "-" ? nil : sup) }
      ordered = []
      place = lambda do |k|
        return if ordered.include?(k)
        ns = k.path.rpartition("::").first
        [ns, k.superclass].each { |p| list.find { _1.path == p }&.then(&place) }
        ordered << k
      end
      list.each(&place)
      ordered
    end

    # The feature of each Ruby file in +includes+ that CRuby loads for the gem and for each constant that it or a
    # dependency autoloads, in the order in which CRuby finishes them, each with the file's path.
    #: () -> Array[[String, String]]
    def loaded
      paths = includes.map { File.realpath(_1) }
      roots = paths.map { "#{_1}/" }
      ruby(LOADED, "autoload", own: paths).filter_map do |file|
        path = File.realpath(file) if File.file?(file)
        root = path && roots.find { path.start_with?(_1) }
        [path.delete_prefix(root).delete_suffix(".rb"), path] if root
      end
    end

    # The public methods the gem's own files, in Ruby or C, define on the builtin classes whose values cross to
    # the VM: for each class, the name of each method and the kinds of its parameters as Method#parameters
    # gives them.
    #: () -> Hash[String, Array[[String, Array[String]]]]
    def reopened
      table(added.filter_map { _1.delete_prefix("+ ") if _1.start_with?("+") })
    end

    # The public methods the gem's own files define on any other class or module of Ruby, and those named by
    # an operator, as `Object#name`. The VM does not get them.
    #: () -> Array[String]
    def uncarried
      added.filter_map { _1.split.then { |_, owner, name| "#{owner}##{name}" } if _1.start_with?("-") }.sort
    end

    # The public methods of the gem's classes and modules, their singleton methods or their instance methods by
    # +kind+, that spinel's table may leave out: the ones C defines, each alias, the singleton methods of a
    # `def` in `class << self` with a parameter that is not required or a block, and all
    # instance methods of a class under String. For each class or module, as for #reopened.
    #: (String) -> Hash[String, Array[[String, Array[String]]]]
    def unlisted(kind)
      table(ruby(UNLISTED, "autoload", kind))
    end

    #: () -> Hash[String, Array[Array[String]]]
    def members
      table = Hash.new { |h, k| h[k] = [[], []] }
      ruby(MEMBERS, "-").each do |line|
        path, kind, name = line.split(" ", 3)
        table[path][kind == "i" ? 0 : 1] << name
      end
      table
    end

    #: (String) -> Array[[String, Array[String]]]
    def dynamic_gems(packages)
      specs.reject { File.directory?(File.join(packages, _1.name)) }.map do |s|
        root = "#{s.full_gem_path}/"
        [s.full_gem_path, s.full_require_paths.select { File.directory?(_1) && "#{_1}/".start_with?(root) }.map { _1.delete_prefix(root) }]
      end
    end

    private

    #: () -> Array[String]
    def added = @added ||= ruby(REOPENED)

    #: (Array[String]) -> Hash[String, Array[[String, Array[String]]]]
    def table(lines)
      lines.map(&:split).group_by(&:first).transform_values { |rows| rows.map { |_, name, *kinds| [name, kinds] } }
    end

    # The lines +script+ prints when CRuby runs it on the gem's feature, +args+ and +own+, the require
    # paths whose files it takes as the gem's: its own ones unless given.
    #: (String, *String, ?own: Array[String]) -> Array[String]
    def ruby(script, *args, own: spec.full_require_paths.select { File.directory?(_1) }.map { File.realpath(_1) })
      out, err, status = Open3.capture3(RbConfig.ruby, *includes.flat_map { ["-I", _1] }, "-e", script, feature, *args, *own)
      raise Error, "ruby could not require #{feature}:\n#{err}" unless status.success?
      out.lines(chomp: true)
    end

    #: (?Gem::Specification, ?Hash[String, bool]) -> Array[Gem::Specification]
    def specs(from = spec, seen = {})
      return [] if seen[from.name] || from.default_gem?
      seen[from.name] = true
      [from, *from.runtime_dependencies.flat_map { specs(_1.to_spec, seen) }]
    end
  end
end
