Gem::Specification.new do |s|
  s.name = "reckon"
  s.version = "0.1.0"
  s.summary = "A fixture rubygem over racc"
  s.authors = ["spinel-mrbgem"]
  s.license = "MIT"
  s.files = %w[lib/reckon.rb lib/reckon/parser.rb lib/reckon/parser.y]
  s.require_paths = ["lib"]
  s.add_dependency "racc", "1.8.1"
end
