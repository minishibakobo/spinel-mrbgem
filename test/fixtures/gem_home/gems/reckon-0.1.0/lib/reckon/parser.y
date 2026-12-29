class Reckon::Parser
  prechigh
    left '*' '/'
    left '+' '-'
  preclow
rule
  target: expression
  expression: expression '+' expression { result = val[0] + val[2] }
            | expression '-' expression { result = val[0] - val[2] }
            | expression '*' expression { result = val[0] * val[2] }
            | expression '/' expression { result = val[0] / val[2] }
            | '(' expression ')' { result = val[1] }
            | NUMBER
end
---- inner
  def parse(text)
    @tokens = text.scan(/\d+|[-+*\/()]/).map { |t| t.match?(/\A\d/) ? [:NUMBER, t.to_i] : [t, t] }
    @tokens.push([false, "$"])
    do_parse
  end

  def next_token = @tokens.shift
