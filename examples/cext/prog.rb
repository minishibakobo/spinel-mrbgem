p BCrypt::Engine.hash_secret("secret", "$2a$04$abcdefghijklmnopqrstuu")
password = BCrypt::Password.create("secret", cost: 4)
p password == "secret", password == "nope", password.is_password?("secret"), password.cost
stored = password.to_s
p stored.class, stored.size, password.size, password[0, 7], password.inspect == stored.inspect
again = BCrypt::Password.new(stored)
p again.class, again == "secret", again.to_s == stored, again.salt == password.salt
begin
  BCrypt::Password.new("bad")
rescue BCrypt::Errors::InvalidHash => e
  p [e.class, e.message]
end
begin
  password.no_such
rescue NoMethodError => e
  p e.class
end
p "".blank?, " \n\t".blank?, "a ".blank?, "\u3000".blank_as?, "x".blank_as?
p Reckon.value("1+2*(3+4)-5"), Reckon.value("20/4-3"), Reckon.runtime
begin
  Reckon.value("1+*2")
rescue Reckon::Error => e
  p [e.class, e.message]
end
client = Parley::Client.new("ws://example.com/chat")
puts client.request.split("\r\n")[0]
p client.state
client.receive("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: #{client.accept}\r\n\r\n")
p client.state
p client.receive("\x81\x02hi").receive("\x81\x03you").messages
p Parley.mask("hello", "abcd").bytes
