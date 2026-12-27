require "etc"
require "open3"

SPINEL_REPO = "https://github.com/matz/spinel"

# Builds matz/spinel at the commit +sha+ in `.cache/spinel-<sha>/`, unless a finished build is there, and returns
# the path of the compiler.
#: (String) -> String
def build_spinel(sha)
  raise "name a spinel commit by its 40 hexadecimal digits: #{sha}" unless sha.length == 40 && sha.delete("0-9a-f").empty?
  dir = "#{Dir.pwd}/.cache/spinel-#{sha}"
  unless File.exist?("#{dir}/built")
    rm_rf dir
    mkdir_p dir
    sh "git", "init", "-q", dir
    sh "git", "-C", dir, "fetch", "-q", "--depth", "1", SPINEL_REPO, sha
    sh "git", "-C", dir, "checkout", "-q", "FETCH_HEAD"
    sh "make", "-C", dir, "deps"
    sh "make", "-C", dir, "-j#{Etc.nprocessors}"
    touch "#{dir}/built"
  end
  "#{dir}/spinel"
end

# Runs the test task with the spinel of the commit +sha+, and raises when a test fails.
#: (String) -> void
def verify_spinel(sha)
  ENV["SPINEL"] = build_spinel(sha)
  Rake::Task["test"].invoke
end

namespace :spinel do
  desc "Print matz/spinel's current master SHA"
  task :latest do
    out, status = Open3.capture2("git", "ls-remote", SPINEL_REPO, "refs/heads/master")
    raise "git ls-remote failed:\n#{out}" unless status.success?
    puts out.split("\t").first
  end

  desc "Run the tests with the spinel of a commit (default: spinel.pin)"
  task :check_pin, [:ref] do |_t, args|
    verify_spinel(args[:ref] || File.read("spinel.pin").strip)
  end

  desc "Write a commit to spinel.pin after the tests pass with its spinel"
  task :bump_pin, [:ref] do |_t, args|
    ref = args[:ref] or raise "usage: rake spinel:bump_pin[<commit>]"
    verify_spinel(ref)
    File.write("spinel.pin", ref)
    puts "spinel.pin updated to #{ref}"
  end
end
