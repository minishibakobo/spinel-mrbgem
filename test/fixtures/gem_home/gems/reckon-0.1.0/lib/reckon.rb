module Reckon
end

require "reckon/parser"

module Reckon
  class Error < StandardError; end

  #: (String) -> Integer
  def self.value(text)
    Parser.new.parse(text)
  rescue Racc::ParseError => e
    raise Error, e.message.strip
  end

  def self.runtime = Racc::Parser::Racc_Runtime_Type
end
