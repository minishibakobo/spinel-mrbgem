require "test_helper"
require "picoruby_build"

class TestDynamicIntegration < Test::Unit::TestCase
  PROGRAM = <<~RUBY
    g = Lively::Greeter.new("ann", loud: true)
    p g.say_hello("bob"), g.say_bye
    p g.shout_now, g.shout_a("b", "c")
    p Lively.twice_ab
    p g.label(8), g.table.keys, g.table.values, g.twin.name
    p g.note
    p g.recite("a", "b"), g.tidy, g.copies
    begin
      g.fail!
    rescue Lively::Error => e
      p [e.class, e.message]
    end
    begin
      g.nothing
    rescue NoMethodError
      p :no_method
    end
  RUBY

  EXPECTED = <<~OUT
    "hello bob"
    "bye you"
    "NOW"
    "ABC"
    "abab"
    "ANN....."
    ["ann"]
    [[5, 3]]
    "ann2"
    "ann!"
    "a b"
    ["ann"]
    [:twin, :label]
    [Lively::Error, "failed for ann"]
    :no_method
  OUT

  EXTRAS = {
    mruby: [<<~RUBY, %("IT!"\ntrue\nfalse\ntrue\nhtrue itrue \n)],
      p g.shout_it { |t| t + "!" }
      p g.respond_to?(:shout_x), g.respond_to?(:other), Lively.respond_to?(:twice_x)
      g.each_char_of("hi") { |c, loud| print c, loud, " " }
      puts
    RUBY
    mrubyc: [<<~RUBY, "NotImplementedError\n"],
      begin
        g.shout_it { |t| t }
      rescue NotImplementedError => e
        p e.class
      end
    RUBY
  }.freeze

  def test_the_lively_program_answers_as_in_cruby
    program = PROGRAM + EXTRAS[:mruby][0]
    out, status = Open3.capture2e(RbConfig.ruby, "-I", File.join(Fixtures::LIVELY, "lib"), "-rlively", "-e", program)
    assert_equal [true, EXPECTED + EXTRAS[:mruby][1]], [status.success?, out]
  end

  %i[mruby mrubyc].each do |vm|
    define_method("test_a_gem_that_fluxpinel_runs_builds_into_#{vm}_and_runs") do
      omit("SPINEL (a built spinel with fluxpinel), cc and PICORUBY_ROOT are required") unless PicoRubyBuild.available? && Fixtures.fluxpinel?
      dir = nil
      capture_output do
        dir = PicoRubyBuild.build(PicoRubyBuild.host_config(vm, %w[lively], dynamic: true)) { Fixtures.lively_dynamic_gem(_1) }
      end
      extra, extra_out = EXTRAS.fetch(vm)
      assert_equal EXPECTED + extra_out, PicoRubyBuild.run(vm, dir, %w[lively], PROGRAM + extra)
    end
  end
end
