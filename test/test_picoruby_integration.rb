require "test_helper"
require "picoruby_build"

class TestPicoRubyIntegration < Test::Unit::TestCase
  # The directory of the build of each VM that this process has asked PicoRubyBuild for.
  BUILDS = {}
  NATIVE = File.expand_path("fixtures/native.rb", __dir__)
  HW = File.expand_path("fixtures/hw", __dir__)

  CALC_PROGRAM = <<~RUBY
    print Calc.add(2, 3), " ", Calc.half(5.0), " ", Calc.half(3), " ", Calc.greet("world"), " "
    print Calc.even?(4), " ", Calc.even?(3), " ", Calc.nully.bytesize, " ", Calc.blen("a\\0bc"), " "
    print Calc.ignore(1).inspect, " ", Calc.slot(1), " ", Calc.count(0), " "
    begin; Calc.count(5); rescue TypeError => e; print "TypeError:", e.message, " "; end
    begin; Calc.check(-1); rescue ArgumentError => e; print "ArgumentError:", e.message, " "; end
    begin; Calc.add("2", 3); rescue TypeError; print "TypeError "; end
    begin; Calc.add(2.7, 1); rescue TypeError; print "TypeError "; end
    puts Calc.check(7)
  RUBY

  CALC_EXPECTED = "5 2.5 1.5 hi, world true false 3 4 nil 0.5 7 TypeError:no implicit conversion of nil into Integer " \
                  "ArgumentError:negative TypeError TypeError 7\n"

  TALLY_PROGRAM = <<~RUBY
    c = Tally::Counter.new("c", start: 5)
    p c.class, c.is_a?(Tally::Counter), c.bump(2).n, c.bump.n, c.label(":")
    s = "hey"
    c.stamp(s)
    t = c.twin
    p s, t.name, t.n, Tally::Counter.zero.name
    l = Tally::Loud.new("l")
    p l.shout, l.bump(1).n, l.is_a?(Tally::Counter), Tally::Util.pairs({ "a" => 1, b: 1.5 }), Tally::Util.split("x,y")
    begin
      c.bump(-1)
    rescue Tally::Error => e
      p [e.class, e.message]
    end
  RUBY

  TALLY_EXPECTED = <<~OUT
    Tally::Counter
    true
    7
    8
    "c:8"
    "hey!"
    "c2"
    8
    "zero"
    "L"
    1
    true
    ["a=1", "b=1.5"]
    ["x", "y"]
    [Tally::Error, "negative step"]
  OUT

  TALLY_BLOCKS = {
    mruby: [<<~RUBY, %([90, 100, 110]\n[ArgumentError, "from block"]\n)],
      p c.steps(3) { |x| x * 10 }
      begin
        c.steps(1) { raise ArgumentError, "from block" }
      rescue ArgumentError => e
        p [e.class, e.message]
      end
    RUBY
    mrubyc: [<<~RUBY, "NotImplementedError\n"],
      begin
        c.steps(1) { |x| x }
      rescue NotImplementedError => e
        p e.class
      end
    RUBY
  }.freeze

  RELAY_PROGRAM = <<~RUBY
    h = Relay::Hub.new
    h.on(:dbl) { |x| x * 2 }
    h.on(:inc) { |x| x + 1 }
    h.on(:now) { |x| "now \#{x}" }
    h.on(:bad) { |x| raise ArgumentError, "bad \#{x}" }
    p h.fire(:dbl, 21), h.fire_all(:inc, [1, 2, 3]), h.now(:now, 5)
    begin
      h.fire(:bad, 1)
    rescue ArgumentError => e
      p [e.class, e.message]
    end
    begin
      h.fire_all(:bad, [1, 2, 3])
    rescue ArgumentError => e
      p e.message
    end
    p h.guard(:bad, 2)
    h.on(:outer) { |x| h.fire(:dbl, x) + 1 }
    p h.fire(:outer, 5), h.tid == h.tid
    pr = Proc.new { |x| x * 3 }
    h.on(:a, &pr)
    h.on(:b, &pr)
    h.on(:a) { |x| x }
    pr = nil
    n = 0
    2000.times { |i| n += h.twice(i) { |x| x + 1 } }
    GC.start
    p n, h.fire(:dbl, 4), h.now(:b, 7)
    class MyErr < ArgumentError; end
    h.on(:my) { |x| raise MyErr, "my \#{x}" }
    begin
      h.fire_all(:my, (1..70).to_a)
    rescue ArgumentError => e
      p [e.class, e.message]
    end
    p h.guard(:my, 2)
    h.start(:my, 3)
    begin
      h.join
    rescue ArgumentError => e
      p [e.class, e.message]
    end
    begin
      p h.spawn_yield(1) { |x| break x * 5 }
    rescue LocalJumpError => e
      p e.class
    end
    p h.twice(1) { |x| break x * 7 }
    Relay.on_go { |x| sleep 0.4; Relay.label("inner" * 40).size }
    p Relay.go("a")
    Relay.on_poke { |x| raise MyErr, "my \#{x}" }
    begin
      Relay.poke("4")
    rescue ArgumentError => e
      p [e.class, e.message]
    end
    def stored(h)
      h.on(:r) { |x| return x * 3 }
      h.now(:r, 5)
      :no
    end
    p stored(h)
    h.on(:em) { |x| raise ArgumentError, "" }
    begin
      h.now(:em, 1)
    rescue ArgumentError => e
      p e.message
    end
    class Tagged < StandardError
      attr_accessor :v
    end
    h.on(:same) { |x| e = Tagged.new("same"); e.v = x; raise e }
    begin
      h.fire_all(:same, [1, 2])
    rescue Tagged => e
      p e.v
    end
    h.start(:same, 7)
    h.fire(:dbl, 1)
    begin
      h.join
    rescue Tagged => e
      p e.v
    end
    Relay.on_poke { |x| raise MyErr, "m" * 300 }
    begin
      Relay.poke("1")
    rescue MyErr => e
      p e.message.size
    end
    class Custom < ArgumentError
      def message = "custom"
    end
    h.on(:custom) { |x| raise Custom, "orig" }
    p h.guard(:custom, 1)
  RUBY

  RELAY_EXPECTED = <<~OUT
    42
    [2, 3, 4]
    "now 5"
    [ArgumentError, "bad 1"]
    "bad 1"
    "rescued bad 2"
    11
    true
    2003000
    8
    21
    [MyErr, "my 1"]
    "rescued my 2"
    [MyErr, "my 3"]
    LocalJumpError
    7
    "go-a"
    [MyErr, "my 4"]
    15
    ""
    1
    7
    300
    "rescued custom"
  OUT

  %i[mruby mrubyc].each do |vm|
    define_method("test_the_gem_builds_into_#{vm}_and_runs") do
      assert_equal CALC_EXPECTED, run_gems(vm, %w[calc], CALC_PROGRAM)
    end

    define_method("test_a_rubygem_builds_into_#{vm}_and_runs") do
      program = %(print TinyText.shout("hi"), " ", TinyText.vowels("banana"), " ", TinyText.ratio(1.0, 4.0), " ", TinyText.ratio(3, 4), "\n")
      assert_equal "HI! 3 0.25 0.75\n", run_gems(vm, %w[tiny_text], program)
    end

    define_method("test_a_rubygem_s_classes_build_into_#{vm}_and_run") do
      blocks, out = TALLY_BLOCKS.fetch(vm)
      assert_equal TALLY_EXPECTED + out, run_gems(vm, %w[tally], TALLY_PROGRAM + blocks)
    end

    define_method("test_a_kernel_s_c_dependencies_reach_the_#{vm}_build") do
      assert_equal NATIVE_EXPECTED, run_gems(vm, %w[native], NATIVE_PROGRAM)
    end

    define_method("test_several_gems_build_into_one_#{vm}_and_each_runs_its_own_runtime") do
      blocks, out = TALLY_BLOCKS.fetch(vm)
      assert_equal CALC_EXPECTED + TALLY_EXPECTED + out + NATIVE_EXPECTED,
                   run_gems(vm, %w[calc tally native], CALC_PROGRAM + TALLY_PROGRAM + blocks + NATIVE_PROGRAM)
    end
  end

  NATIVE_PROGRAM = %(print Native.mag(4), " ", Native.mag(-2), " ", Native.b64("hi"), "\n")
  NATIVE_EXPECTED = "43 -17 aGk=\n"

  # Writes `picoruby-native` and the `libhw.a` its kernel calls into +dir+.
  #: (String) -> void
  def native_gem(dir)
    system("cc", "-DHW_BOARD=3", "-I#{HW}", "-c", "#{HW}/hw.c", "-o", "#{dir}/hw.o", exception: true)
    system({ "ZERO_AR_DATE" => "1" }, "ar", "rcs", "#{dir}/libhw.a", "#{dir}/hw.o", exception: true)
    SpinelMrbgem::CLI.run([NATIVE, "Native.mag", "Native.b64", "-d", dir], spinel: SpinelMrbgem::Spinel.new(bin: Fixtures.spinel))
  end

  def test_a_gem_keeps_mruby_blocks_and_calls_them_from_its_threads
    assert_equal RELAY_EXPECTED, run_gems(:mruby, %w[relay], RELAY_PROGRAM)
  end

  def test_the_relay_program_answers_as_in_cruby
    out, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(Fixtures::GEM_HOME, "gems/relay-0.1.0/lib"), "-rrelay", "-e", RELAY_PROGRAM)
    assert_equal [true, RELAY_EXPECTED], [status.success?, out]
  end

  def test_the_tally_program_answers_as_in_cruby
    program = TALLY_PROGRAM + TALLY_BLOCKS[:mruby][0]
    out, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(Fixtures::TALLY, "lib"), "-rtally", "-e", program)
    assert_equal [true, TALLY_EXPECTED + TALLY_BLOCKS[:mruby][1]], [status.success?, out]
  end

  # What +program+ prints on +vm+, after a `require` of each of +names+ on mruby/c. One build for each VM holds every
  # gem of this file, relay on mruby only because each of its programs passes blocks.
  #: (Symbol, Array[String], String) -> String
  def run_gems(vm, names, program)
    omit("spinel, cc and PICORUBY_ROOT are required") unless PicoRubyBuild.available?
    capture_output { BUILDS[vm] ||= build(vm) }
    PicoRubyBuild.run(vm, BUILDS[vm], names, program)
  end

  #: (Symbol) -> String
  def build(vm)
    gems = %w[calc tiny_text tally native] + (vm == :mruby ? %w[relay] : [])
    PicoRubyBuild.build(PicoRubyBuild.host_config(vm, gems)) do |tmp|
      gems.each { _1 == "native" ? native_gem(tmp) : Fixtures.public_send("#{_1}_gem", tmp) }
    end
  end
end
