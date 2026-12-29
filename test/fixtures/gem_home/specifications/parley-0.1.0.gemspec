Gem::Specification.new do |s|
  s.name = "parley"
  s.version = "0.1.0"
  s.summary = "A fixture rubygem over websocket-driver"
  s.authors = ["spinel-mrbgem"]
  s.license = "MIT"
  s.files = %w[lib/parley.rb]
  s.require_paths = ["lib"]
  s.add_dependency "websocket-driver", "0.9.2"
end
