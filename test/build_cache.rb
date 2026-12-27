require "digest"
require "etc"

# The builds of the integration tests. A build stays in `.cache/builds/<key>/`, where the key is the digest of
# everything it reads, and a test whose key has a finished build uses that build.
module BuildCache
  DIR = File.expand_path("../.cache/builds", __dir__)
  SETTINGS = %w[CC CXX LD AR CFLAGS CXXFLAGS LDFLAGS].freeze

  module_function

  # Returns the directory that holds the files the block writes into the directory it gets, and what +make+ built
  # there. +make+ gets the directory, and +reads+ stands for what it reads beside those files and the compilers.
  #: (^(String) -> void, ?reads: String) { (String) -> void } -> String
  def build(make, reads: "")
    Dir.mktmpdir do |tmp|
      yield tmp
      dir = File.join(DIR, Digest::SHA256.hexdigest(digest(tmp) + compilers + reads))
      finished = File.join(dir, "built")
      unless File.file?(finished)
        lock(dir) do
          next if File.file?(finished)
          FileUtils.rm_rf(dir)
          FileUtils.cp_r(tmp, dir)
          make.(dir)
          FileUtils.touch(finished)
        end
      end
      dir
    end
  end

  # Runs the block while no other process of the tests holds the lock +path+.
  #: (String) { () -> void } -> void
  def lock(path)
    FileUtils.mkdir_p(DIR)
    File.open("#{path}.lock", "w") do |file|
      file.flock(File::LOCK_EX)
      yield
    end
  end

  # Runs +cmd+ and raises with the end of its output when it fails.
  #: (Hash[String, String], *String, chdir: String) -> void
  def run(env, *cmd, chdir:)
    out, status = Open3.capture2e(env, *cmd, "-j#{Etc.nprocessors}", chdir:)
    raise "#{cmd.join(" ")} failed in #{chdir}:\n#{out.lines.last(30).join}" unless status.success?
  end

  # The versions of the compilers and of Ruby, and the compiler variables of the environment.
  #: () -> String
  def compilers
    commands = %w[cc arm-none-eabi-gcc].map { Fixtures.which(_1) }.reject(&:empty?)
    @compilers ||= [RUBY_DESCRIPTION, ENV.values_at(*SETTINGS).inspect, *commands.map { Open3.capture2e(_1, "--version").first }].join
  end

  # The digest of the paths and the contents of the files under +root+, except the paths that match +less+.
  #: (String, ?less: Regexp?) -> String
  def digest(root, less: nil)
    files = Dir.glob("**/*", File::FNM_DOTMATCH, base: root).reject { less&.match?(_1) }.sort
    Digest::SHA256.hexdigest(files.select { File.file?(File.join(root, _1)) }
                                  .map { "#{_1}\0#{Digest::SHA256.file(File.join(root, _1)).hexdigest}\n" }.join)
  end
end
