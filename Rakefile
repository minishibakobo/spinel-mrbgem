task default: %w[lint test]

desc "Run the tests, several at a time in processes of their own"
task :test do
  files = Dir["test/test_*.rb"].sort - ["test/test_helper.rb"]
  raise "no test files" if files.empty?
  sh "bundle", "exec", "test-unit", "-Ilib", "-Itest", "--parallel=process", *files
end

desc "Check the code with RuboCop's Lint"
task :lint do
  sh "bundle", "exec", "rubocop"
end
