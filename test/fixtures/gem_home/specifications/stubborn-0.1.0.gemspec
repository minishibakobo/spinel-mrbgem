Gem::Specification.new do |s|
  s.name = "stubborn"
  s.version = "0.1.0"
  s.summary = "A C extension that calls a method by a computed name"
  s.authors = ["spinel-mrbgem"]
  s.license = "MIT"
  s.files = %w[lib/stubborn.rb ext/stubborn/extconf.rb ext/stubborn/stubborn.c]
  s.extensions = ["ext/stubborn/extconf.rb"]
  s.require_paths = ["lib"]
end
