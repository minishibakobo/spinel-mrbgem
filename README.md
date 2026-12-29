# spinel-mrbgem

spinel-mrbgem packs a Ruby kernel compiled by [spinel](https://github.com/matz/spinel) as a
PicoRuby mrbgem, so the kernel's methods run as native code. The gem runs on both PicoRuby VMs:
mruby (`conf.picoruby`) and mruby/c (`conf.femtoruby`).

spinel-mrbgem uses spinel's library output (`--ext-init`, `--ext-entry`, `--emit-symbol-map`,
`--print-build`) and adds what PicoRuby needs:

- **VM bindings**: each entry becomes a module method on the mruby and mruby/c VMs.
- **Typed C entries**: `int calc_Calc_add(intptr_t a0, intptr_t a1, intptr_t *ret)`, using plain C types only.
  The bindings call these, and so can C code in the same build.
- **Build settings**: the runtime defines, cflags and libraries spinel reports, plus the kernel's
  `ffi_lib` / `ffi_cflags`, go into the gem's build.

## Choosing between picoruby-aot and spinel-mrbgem

| Need | Use |
|---|---|
| Speed up a gem on the mruby VM | picoruby-aot (`spec.aot = true`, or `g.aot = true` in your build_config) |
| Run a kernel fully native, as spinel compiles it | spinel-mrbgem |
| Speed up code on the mruby/c VM | spinel-mrbgem |
| Call a kernel from C | spinel-mrbgem (typed entries) |
| Run a rubygem's classes and methods natively, its C extension included | spinel-mrbgem (`--gem`) |
| Run a rubygem that spinel refuses on the host build | spinel-mrbgem (`--gem --dynamic`) |
| Run a kernel on another core | picoruby-multicore (`spec.kernel`) |
| A CRuby extension | `spinel --ext cruby` / `spin ext` |

Start with picoruby-aot. Its methods stay ordinary VM methods that take and return VM
objects, and it needs no extra build step. Use spinel-mrbgem for a kernel whose picoruby-aot
time you have measured and found too slow.

## Requirements

- Ruby 3.2 or later.
- spinel from [matz/spinel](https://github.com/matz/spinel) at the commit in `spinel.pin`, built
  (`make deps && make`). spinel-mrbgem finds it through `SPINEL` or `PATH`, and so does the PicoRuby
  build of the gem.

## Usage

```sh
ruby spinel-mrbgem.rb kernel.rb Calc.add Calc.greet -o calc -d build
```

- **Arguments**: the kernel files, then each exported method as `Module.method`. Several kernel files
  compile as one program, each loaded by its file name, so their file names differ.
- **`-o NAME`**: the gem name (`picoruby-NAME`) and the C prefix. The default is the first kernel's basename.
- **`-d DIR`**: the output directory. The default is `.`.
- **`--rbs DIR`**: a directory of RBS signatures for the kernel's methods. Repeat it for more directories.
- **`--license ID`**: `spec.license`. The default is `MIT`.

### As a subcommand of pico

In a project made with [`pico`](https://github.com/minishibakobo/picoruby-selfhost), name this repository in `pico.yml`:

```yaml
plugins:
  spinel: minishibakobo/spinel-mrbgem
```

`pico lock` records its commit in `pico.lock`, and `pico spinel` takes the arguments above:

```sh
pico lock
pico spinel kernel.rb Calc.add Calc.greet -o calc -d build
```

Add the gem to `build_config/host.rb` with `gem gemdir: File.expand_path("../build/picoruby-calc", __dir__)`, then run
`pico lock`. `pico` does not install spinel: `SPINEL` or `PATH` names it, for `pico spinel` and for `pico build`.

### The kernel

A kernel is a module of `def self.` methods, each typed with an inline `#:` RBS comment:

```ruby
module Calc
  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (String) -> String
  def self.greet(name) = "hi, " + name
end
```

Entries cross the contract in these types:

| RBS | C contract | spinel |
|---|---|---|
| `Integer` | `intptr_t` | `sp_int` |
| `Float` | `double` | `sp_float` |
| `bool` | `bool` | `sp_bool` |
| `String` | `const char *s, size_t n` | `sp_String *` |
| `void` / `nil` (return) | none | `void` |

An entry typed `-> Integer` or `-> Float` may return a value spinel can only prove maybe-nil, such
as an Array element (`sp_oint` / `sp_ofloat`). It crosses as `intptr_t` / `double`, and a `nil`
raises `TypeError`. spinel gives `Integer?` and `Float?` the same C types, so a return typed
`Integer?` or `Float?` raises `TypeError` on `nil` too: the typed entries carry no `nil`.

The kernel calls C through spinel's FFI (`ffi_func`, see spinel's `docs/FFI.md`) and uses spin
packages through `require` (`base64`, `json`, `strscan`, ...). spinel-mrbgem carries what spinel's build
needs into the gem:

- **Compile flags** (`ffi_cflags` and spinel's own): `-I` and `-D` go to the gem's include paths
  and defines, and the rest to its flags.
- **Libraries** (`ffi_lib` and spinel's own): added to the build's linker libraries. Every binary
  the PicoRuby build links gets them, and they appear in `libmruby.flags.mak`.
- **Packages**: each package's C source is generated into `gen/src/` and built for the target.

```ruby
module Hw
  ffi_lib "hw"
  ffi_cflags "-I/opt/hw/include"
  ffi_cflags "-DHW_BOARD=3"
  ffi_func :hw_scale, [:long], :long
end

module Native
  #: (Integer) -> Integer
  def self.mag(n) = Hw.hw_scale(n)
end
```

Set the library's directory in your build_config with `conf.linker.library_paths << "/opt/hw/lib"`.
A firmware that links `libmruby.a` with its own build system links the library there.

The gem's `kernel/` holds the Ruby files spinel loads and each directory under the kernel's directory
that an `-I` or `-L` flag names, at the same relative path, so `File.expand_path("hw", __dir__)`
resolves in `kernel/` too. The `--rbs` directories go to `kernel/sig/`.

### A rubygem

```sh
ruby spinel-mrbgem.rb --gem base64 -d build
```

`--gem NAME` takes the place of the kernel file. The kernel is a `require` of the installed gem `NAME`
(`require "a/b"` for a gem named `a-b` without an `a-b.rb`), and spinel compiles the gem with its
runtime dependencies. A default gem of Ruby is refused.

When spinel refuses the gem's code, the result depends on the refusal. With no entries listed, a module
method that spinel refuses for changing its argument is left out with a warning, and the generation goes
on. Any other refusal stops spinel-mrbgem with the spinel command and its output.

The VM gets the gem's classes and modules, and a program uses them as it does in CRuby:

```ruby
c = Tally::Counter.new("c", start: 5)
c.bump(2).label(":")                 # => "c:7"
c.steps(3) { |x| x * 10 }            # mruby only
Tally::Util.pairs({ "a" => 1 })      # => ["a=1"]
```

- **Classes**: each class and module defined in the gem's files that a constant reaches from a
  top-level module the `require` defines, with the same name, namespace and superclass. Their methods
  are the public methods spinel's `--ext-class` table lists, singleton and instance, `new` and the
  `attr_*` methods among them, and through the bridge each alias, each method C defines and each singleton method of
  `class << self` with an optional argument, a keyword or a block; a method takes optional arguments and keywords as in the gem. Other constants of the gem
  are not in the VM.
- **Values**: `nil`, `true`, `false`, Integer, Float, Symbol and String cross as themselves, Array and
  Hash element by element, and an object of a class of the gem as that object. A String argument the
  method changes in place is changed in the caller too.
- **Exceptions**: a raise in the gem raises the gem's exception class. The superclass of its VM class is
  the gem's superclass when the gem defines it, else the VM's builtin class of the superclass's name, else
  `StandardError`. An exception the block raises reaches the gem with its message, as an exception of its
  class or of the nearest superclass that is a class of the gem or a builtin exception class. It reaches
  the caller as itself while it is among the last 64 that blocks raised, and after that as a new exception
  of its class and message.
- **Blocks**: on mruby, a method yields to the caller's block, and the gem can keep the block and call it
  later, from its threads too. Every block runs on the VM's thread:
  - In a gem that starts threads, each call from the VM runs on one thread of the gem that stands for the
    VM, and a call a block makes runs on the thread that called the block. The VM's thread waits for the
    call and meanwhile runs the blocks the gem's threads call.
  - A block that a thread calls while the VM is outside every call into the gem runs during the VM's next
    call into the gem.
  - A `break` or `return` in a block passes through the gem as an exception of class `Exception`, which
    the gem's `rescue Exception` catches.
  - A call whose thread ends before the call returns raises `ThreadError`.
  - An exception that a thread of the gem raises into the VM's thread while it waits reaches the VM once
    the call returns.

  On mruby/c, a call with a block raises `NotImplementedError`.
- **Typed entries**: the module methods whose arguments and return are Integer, Float, bool or String
  are typed entries too, which skip the conversion. List them as for a kernel, or list none to take
  the gem's: the public singleton methods of its top-level modules whose parameters are all required
  positional ones, less the ones spinel refuses for changing an argument and the ones that cross no
  contract. spinel types them from the `sig/` of the gem and of its dependencies, and from each
  `--rbs DIR`.
- **Defaults**: `-o` is the gem's name with each `-` as `_`, and `--license` is the gem's license.
- **Builtin classes**: a public method, of a name that is no operator, that the gem defines on `String`, `Symbol`, `Integer`, `Float`, `Array`, `Hash`,
  `NilClass`, `TrueClass` or `FalseClass` is a method of the VM's class too (`" ".blank?`). A String that
  the method changes in place is changed in the caller. A method on any other builtin class or module, `Object`
  and `Kernel` among them, stays inside the gem, and a warning names it.
- **Classes under String**: an object of such a class (`BCrypt::Password`) answers the methods of the gem and, for
  any other method, those of the VM's String on its text, so `to_s` gives a String. The VM's class is no
  subclass of String: `is_a?(String)` is false, and a method that takes a String takes `password.to_s`. On
  mruby/c such a String method takes no block or keyword, and up to three arguments.
- **`autoload`**: the gem's files that CRuby autoloads are compiled in, and their classes are among the VM's.

### A rubygem with a C extension

`--gem` takes a gem that has a C extension, or a dependency that has one, unmodified:

```sh
ruby spinel-mrbgem.rb --gem bcrypt -d build
```

```ruby
password = BCrypt::Password.create("secret", cost: 10)
password == "secret"                 # => true
password.to_s                        # => "$2a$10$..."
```

spinel's `spinel-cext-build` runs the gem's `extconf.rb` with CRuby and compiles the extension, once when the gem is
written and again in each build, for the build's C compiler. So the build needs a CRuby with its headers, and the
libraries the extension links. The written gem holds the source of each such gem in `kernel/ext/<gem>/`, without what
`gem install` built there.

The build config leaves libc's allocation alone, because the extension and the libraries it links use it:
`conf.picoruby(alloc_estalloc: false)` or `conf.femtoruby(alloc_libc: false)`.

An extension that spinel cannot build stops spinel-mrbgem, or the build, with the gem's name and spinel's reason:

```
spinel cannot build the C extension of stubborn-0.1.0:
spin cext: rb_to_id: runtime-computed method IDs are unsupported
```

`examples/cext` runs these on both VMs:

| Gem | Runs |
|---|---|
| bcrypt 3.1.22 | `BCrypt::Password`, `BCrypt::Engine` |
| fast_blank 1.0.1 | `String#blank?`, `String#blank_as?` |
| racc 1.8.1 | a parser that `racc` generated, inside a gem that depends on racc |
| websocket-driver 0.9.2 | the client's handshake and receiving messages, inside a gem that depends on websocket-driver |

Limits of these gems:

- `--gem racc`: spinel's analysis of the whole parser generator does not finish in a practical time. Depend on racc from
  the gem that holds the generated parser.
- websocket-driver raises `FrozenError` when it sends a message: its `hybi.rb` relies on `# frozen_string_literal: false`,
  and spinel freezes every string literal. The socket the driver writes to is an object of the gem, because the VM's
  own objects do not cross.

Install the gems into the directory that git ignores, then write a gem:

```sh
cd examples/cext
GEM_HOME=$PWD/gem_home GEM_PATH=$PWD/gem_home bundle install
GEM_HOME=$PWD/gem_home GEM_PATH=$PWD/gem_home SPINEL=/path/to/spinel ruby ../../spinel-mrbgem.rb --gem bcrypt -d build
```

### The files of a rubygem's kernel

The gem's `kernel/` holds `<name>.rb` with the `require` and the bridge class through which the VM
reaches the gem's classes, the gem's files that spinel loads in `load_path/<i>/` (one directory for
each require path of the gem and its dependencies), and the signatures in `sig/`. The build generates
`src/proxy.c`, which defines the VM's classes.

### A rubygem that spinel refuses

```sh
SPINEL=/path/to/spinel ruby spinel-mrbgem.rb --gem rubicure --dynamic -d build
```

`--gem NAME --dynamic` takes a gem whose code spinel refuses (`method_missing`,
`define_method`, ...). The gem runs unmodified under Fluxpinel, spinel's interpreter, which the gem
links into the PicoRuby host binary. The VM gets the same classes and modules as `--gem NAME`, and a
program uses them in the same way:

```ruby
Rubicure::Girl.sleep_sec = 0
p Cure.peace.name
```

- **Requirements**: `SPINEL` names a built spinel checkout, whose `fluxpinel` builds a host binary
  (`make host`, which links libffi). The PicoRuby build is a host build (POSIX) with
  `picoruby-bin-picoruby`.
- **Classes**: the VM's classes are those of `--gem NAME`. Each defines the public instance and singleton
  methods that CRuby has after it requires the gem, less the ones `Object`, `Kernel` and `BasicObject`
  own, so a method that `require` defines with `define_method` is among them. A call to any other method,
  and `respond_to?` of it, goes to the gem's own `method_missing` and `respond_to_missing?`.
- **Values**: as for `--gem NAME`; an object is converted by its class's name first, so an object of a
  gem's class derived from `Hash` or `Array` crosses as that object.
- **Blocks**: on mruby, a block runs on the VM's thread; one that a thread of the gem calls raises
  `ThreadError`. On mruby/c, a call with a block raises `NotImplementedError`, and `method_missing` works
  but `respond_to?` does not ask `respond_to_missing?`.
- **Output**: Fluxpinel's `$stdout` is flushed when a call into the gem returns and before a block runs, so
  the output of the gem and of the VM stay in order.
- **Methods Fluxpinel lacks**: before it requires the gem, the bridge defines `UnboundMethod#dup`,
  `Method#dup`, `Module#ruby2_keywords` and `Hash#compact!`, each one only when Fluxpinel lacks it. The
  `dup` of a method looks the method up again by its name, and `ruby2_keywords` does nothing.
- **No typed entries**: `Module.method` arguments and `--rbs` are refused.
- **PicoRuby build**: `conf.picoruby(alloc_estalloc: false)` and `conf.femtoruby(alloc_libc: false)`, so the
  VM leaves libc's allocation to Fluxpinel. Values cross as the VM's own classes, so a program that calls
  `Array#count` on a result needs `mruby-enum-ext` in the build.
- **One `--dynamic` gem**: a build links one `--dynamic` gem.

The gem's `kernel/load_path/<i>/` holds the whole directory of the gem and of each of its dependencies,
except a dependency of which spinel has a package (`packages/<name>`). The binary reads those directories,
and spinel's `packages/`, from where they are when the gem is built. `dynamic.json` holds the feature, the
require paths, the classes and their methods. The build writes `gen/<name>_kernel.rb`, the bridge class
through which the VM reaches the gem's objects, and generates `src/proxy.c` and `src/binding.c`. It builds
Fluxpinel's host binary with the bridge as its kernel (`make host` in spinel's `fluxpinel`) and PicoRuby's
`main` linked in, and that binary is the build's `picoruby` (`femtoruby`). The binary starts Fluxpinel with
`--disable=frozen-string-literal`, so a string literal is mutable unless its file's magic comment freezes
it, as in CRuby, and Fluxpinel calls the bridge's `main`, which runs PicoRuby with the command line. The gem's init adds each require path to
`$LOAD_PATH` and requires the gem.

`examples/rubicure` runs rubicure 4.2.3 this way. `Gemfile.lock` pins it and its dependencies; install them into
the directory that git ignores, then generate the gem:

```sh
cd examples/rubicure
GEM_HOME=$PWD/gem_home GEM_PATH=$PWD/gem_home bundle install
GEM_HOME=$PWD/gem_home GEM_PATH=$PWD/gem_home SPINEL=/path/to/spinel ruby ../../spinel-mrbgem.rb --gem rubicure --dynamic -d build
```

Build it into PicoRuby as above. `prog.rb` runs on mruby and, after `require "rubicure"`, on mruby/c; `prog.out` is its output.

### The gem

```
picoruby-calc/
  mrbgem.rake
  kernel/                 the kernel's files
  spinel_mrbgem/          a copy of spinel-mrbgem
  mrblib/calc.rb          the kernel's modules
  src/.keep               an empty file
```

The gem's build runs spinel with the build's C compiler and generates the C into
`build/<target>/mrbgems/picoruby-calc/gen/`:

```
include/spinel_mrbgem/calc.h  the C contract
src/binding.c                 mruby and mruby/c methods
src/calc_glue.c               typed entries
src/calc_spinel.c/.h          spinel's output
src/*.c, *.h                  spinel's runtime and the kernel's packages
lib/ext<i>.a                  the C extensions, for a rubygem that has them
```

A generated file is rewritten only when its bytes differ, so an unchanged kernel recompiles nothing.

Add it to your build_config:

```ruby
conf.gem gemdir: "/path/to/build/picoruby-calc"
```

On mruby, `Calc.add(2, 3)` works as soon as the VM starts. On mruby/c, call
`require "calc"` first; this needs `picoruby-require`.

The build links the gem's objects into one object, `build/<target>/mrbgems/picoruby-calc/calc_sealed.o`,
whose only global symbols are the VM's init of the gem and the C contract below. Each gem so holds its own
copy of spinel's runtime, and a build links several spinel-mrbgem gems. Each copy adds the runtime's size
to the image; kernels that ship together share one copy when they are one gem's kernel files.

`examples/accumulator` is a kernel with state, a PicoRuby program (`prog.rb`) and a C program
(`main.c`) that calls the kernel through its typed entries. `test_example_integration.rb` builds
them for both VMs and for a newlib board on `qemu-arm`, and checks their output.

### Errors

When the kernel raises, the VM raises the same class name if that class exists, and
`RuntimeError` otherwise. The message is the kernel's. Arguments of the wrong type raise
`TypeError`: an `Integer` parameter takes an Integer only, and a `Float` parameter takes a Float
or an Integer. An Integer that `intptr_t` or the VM's Integer cannot hold raises `RangeError`.

## The C contract

`include/spinel_mrbgem/calc.h` uses plain C types only. It includes only `<stdbool.h>`, `<stddef.h>` and
`<stdint.h>`, so it works next to any VM's headers. A C caller outside the VM adds
`build/<target>/mrbgems/picoruby-calc/gen/include` to its include path.

```c
void calc_init(void);                       /* call once before any entry */
const char *calc_error_class(void);         /* the class the last call raised, or "" */
const char *calc_error_message(void);       /* the message the last call raised, or "" */

int calc_Calc_add(intptr_t a0, intptr_t a1, intptr_t *ret);
int calc_Calc_greet(const char *s0, size_t n0, const char **ret, size_t *ret_len);
```

- **Names**: the C name is `<name>_<Module>_<method>`. A trailing `?` becomes `_p`.
- **Typed entries**: return `0` on success and `1` when the kernel raised. They write the result
  through `ret`. A returned string stays valid until the next call into the library.
- **One caller at a time**: the VM and C code call the gem's one copy of its kernel and spinel's runtime,
  which holds its heap, GC and exception state once.

## The Ruby API

Another tool builds its own C over a kernel with `lib/spinel_mrbgem`, or gives C of its own the binding that a
kernel gets.

A kernel:

| Call | Gives |
|---|---|
| `SpinelMrbgem::Spinel.new.compile(kernel, entries, name:, cc:, includes:, rbs:, classes:, extensions:)` | the `SpinelMrbgem::Library`: the kernel compiled for the C compiler `cc`, its entries and build settings; a `require` also resolves in each directory of `includes`, `rbs` is a directory of RBS signatures, and spinel exports `classes` (each a `SpinelMrbgem::Klass`) through the bridge the kernel holds; `extensions` is what the next call gives |
| `SpinelMrbgem::Spinel.new.extensions(dirs, cache:, cc:)` | the C extensions of the gems in `dirs`, built for `cc` into `cache` |
| `SpinelMrbgem::Spinel.new.threads?(kernel, name:, classes:, includes:, rbs:, extensions:)` | whether that library starts threads |
| `SpinelMrbgem::Mrbgem.generate(lib, dir)` | the C tree above, in `dir`; the caller links the static libraries in its `lib/` with the objects |
| `SpinelMrbgem::Mrbgem.machine_flags(build)` | the `-m` flags (without `-mllvm`) and the `--target=` flag of an mruby build's compiler flags |
| `SpinelMrbgem::Mrbgem.target_cc(build)` | the `cc:` for an mruby build: its C compiler with those flags |
| `SpinelMrbgem::Mrbgem.compile_flags(lib, dir)` | the defines, include paths and flags that compile that C |
| `SpinelMrbgem::Mrbgem.add_flags(cc, lib, dir)` | the mruby compiler `cc` with those added, a newlib library's layer ahead of its own include paths |
| `SpinelMrbgem::Mrbgem.link(spec, lib, stub)` | the libraries and linker flags of `spec`'s build, and the newlib stub archive from the object `stub`, which the caller's compile rule builds from `dir/src/newlib/sp_newlib.c` |
| `SpinelMrbgem::Glue.types(entry)`, `SpinelMrbgem::Glue.signature(entry)` | an entry's argument and return types, and its RBS method type such as `(Integer, Integer) -> Integer` |
| `SpinelMrbgem::Glue.carries?(entry)` | whether each argument and the return of an entry cross the contract |
| `SpinelMrbgem::Rubygem.new(spec)` | an installed gem: `includes` (its and its dependencies' require paths), `feature` (what `require` loads it by), `sigs` (their `sig/` directories), `entries` (its module methods, as `--gem` takes them), `classes` (its classes and modules), `reopened` and `uncarried` (the methods it adds to builtin classes, for the VM and left out of it), `unlisted(kind)` (the methods the bridge calls because spinel's table may leave them out), `loaded` (the files CRuby loads for it) and `extensions` (the directories of the gems with a C extension) |
| `SpinelMrbgem::Proxy.bridge(classes, threads:, methods:)`, `SpinelMrbgem::Proxy.render(lib)` | the bridge class's Ruby source for a kernel, with the mailbox of a library that starts threads when `threads`, and `proxy.c`, the VM's classes over `lib.classes` |

Each of `lib.entries` has `mod`, `name` and `func`; its typed entry is `<lib.name>_<func>`.

### The typed entries

The typed entries are plain C, and what calls them does not see what is behind them. `binding.c` calls them from the VM;
[picoruby-multicore](https://github.com/minishibakobo/picoruby-multicore) calls them from another core.
[c-mrbgem](https://github.com/minishibakobo/c-mrbgem) writes its own over a C library and takes the binding from here.

| Call | Gives |
|---|---|
| `SpinelMrbgem::Entry.new(mod:, name:, cname:, ret:, params:)` | an entry `mod.name`: `cname` is `sp_<mod>_s_<suffix>`, and `ret` and `params` are keys of `SpinelMrbgem::TYPES` |
| `SpinelMrbgem::Library.new(...)` | a library of `entries` named `name`. For the calls of this table the other members may be empty |
| `SpinelMrbgem::Glue.header(lib)` | the header `spinel_mrbgem/<name>.h` that declares them |
| `SpinelMrbgem::Glue.params(entry)` | the C parameters of an entry, such as `intptr_t a0, const char *s1, size_t n1, intptr_t *ret` |
| `SpinelMrbgem::Binding.render(lib)` | `binding.c`: the entries as module methods of mruby or mruby/c |
| `SpinelMrbgem::Mrbgem.exports(lib, mrubyc:)` | the global symbols of a gem that holds `binding.c` and the entries |
| `SpinelMrbgem::Mrbgem.seal(build, out, objs, names)` | the object `out`, linked from the objects and static libraries `objs`, whose only global symbols are `names` |
| `SpinelMrbgem::Mrbgem.sync(from, to)` | makes the directory `to` hold the files of `from`, and rewrites only what differs |

What is behind the header defines `<name>_init`, which may be called again, `<name>_error_class`, `<name>_error_message`
and the entries. An entry returns 0 and writes its result to `*ret`, or returns 1 after it has set the class and the
message of the exception. A String comes as a pointer and a length, and is valid during the call; the byte after it can
be read, and need not be NUL. A returned String is valid until the next call of an entry, and a `NULL` is `nil`. No entry
calls the VM, and one copy of a library is called from one thread at a time.

## Boards with newlib

The board build's C compiler decides it; there is nothing to pass. When that compiler is a newlib
compiler, spinel's `--print-build` reports the newlib build, and the gem's build copies spinel's
`lib/newlib` into `gen/src/newlib`. With a host compiler, spinel emits C for the host's 64-bit Integer
and accepts programs that use `Thread`, `Mutex`, `Queue` or `ConditionVariable`, which newlib cannot run.

For a newlib compiler the gem's build:

- puts `gen/src/newlib` first on the include path;
- defines what `--print-build` reports (`SP_NO_DIRENT` where the compiler has no `<dirent.h>`);
- force-includes `sp_newlib_config.h`, which turns off signal handlers and sizes the runtime's tables and
  first GC trigger for a small heap;
- archives spinel's stubs for the calls newlib leaves to the board as `lib/libspinel_newlib.a`, beside
  `libmruby.a`.

The firmware links `libmruby.a` only, with `--gc-sections`:

```sh
arm-none-eabi-gcc ... -Wl,--gc-sections main.c build/board/lib/libmruby.a -lc -lm
```

A kernel that reaches a call the board leaves out also needs `libspinel_newlib.a`, which goes last, after
`libmruby.a`, the C library and every library of the board or its SDK:

```sh
arm-none-eabi-gcc ... main.c build/board/lib/libmruby.a -lc -lm build/board/lib/libspinel_newlib.a
```

In an ESP-IDF project, append it to `CMAKE_CXX_STANDARD_LIBRARIES` in the project's `CMakeLists.txt`.
spinel's `docs/newlib.md` describes the settings, the stubs and how to override them.

## Development

```sh
bundle install
rake lint test
```

`rake` and [`picorake`](https://github.com/minishibakobo/picorake) run the same tasks. The gems go to `.bundle/gems`, and
`.ruby-version` names the CRuby. `rake test` runs the tests side by side in processes of their own.

The integration tests run when their tools are present, and are omitted otherwise:

| Test | Needs |
|---|---|
| `test_spinel_integration.rb` | spinel (`SPINEL` or `PATH`); the board compiler test also `arm-none-eabi-gcc` |
| `test_contract_integration.rb` | `cc`, `c++` |
| `test_call_integration.rb` | spinel, `cc` |
| `test_newlib_integration.rb` | spinel, `arm-none-eabi-gcc`; the board run also `qemu-arm` |
| `test_picoruby_integration.rb` | spinel, `cc`, a PicoRuby checkout in `PICORUBY_ROOT` |
| `test_dynamic_integration.rb` | `SPINEL` (a built spinel with `fluxpinel`), libffi, `cc`, `PICORUBY_ROOT` |
| `test_rubicure_integration.rb` | `SPINEL`, libffi, `cc`, `PICORUBY_ROOT`, and the gems of `examples/rubicure` installed in its `gem_home` |
| `test_cext_integration.rb` | spinel, `cc`, `PICORUBY_ROOT`, OpenSSL, and the gems of `examples/cext` installed in its `gem_home` |
| `test_example_integration.rb` | spinel, `cc`, `PICORUBY_ROOT`; the board build also `arm-none-eabi-gcc` with newlib, and the board run `qemu-arm` |

`qemu-arm` runs on a Linux host only. `PICORUBY_REF` in `.github/workflows/test.yml` is the PicoRuby commit the tests run
with.

The tests keep each build in `.cache/builds/`, under a digest of all it reads: the generated C or gems, the build
config, the PicoRuby checkout, spinel, the compilers' versions, Ruby and the compiler variables of the environment. A
test builds again only when one of them differs. Delete `.cache/builds/` to free the space.

`rakelib/spinel.rake` tracks `spinel.pin`. It keeps each spinel it builds in `.cache/spinel-<commit>/`.

- `rake spinel:latest` prints the commit of matz/spinel's master.
- `rake spinel:check_pin[commit]` builds matz/spinel at `commit` and runs the tests with it.
- `rake spinel:bump_pin[commit]` writes `commit` to `spinel.pin` after the tests pass with it.

## License

MIT. See [LICENSE](LICENSE). A gem holds a copy of spinel-mrbgem and, once built, of spinel's runtime, which is
under spinel's own MIT License.
