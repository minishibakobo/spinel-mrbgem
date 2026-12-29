require "websocket/driver"

module Parley
  class Socket
    attr_reader :url, :written

    def initialize(url)
      @url = url
      @written = []
    end

    def write(bytes)
      @written << bytes
    end
  end

  class Client
    attr_reader :messages

    def initialize(url)
      @socket = Socket.new(url)
      @messages = []
      @driver = WebSocket::Driver.client(@socket)
      @driver.on(:message) { |event| @messages << event.data }
      @driver.start
    end

    def request = @socket.written.first

    def receive(bytes)
      @driver.parse(bytes)
      self
    end

    def state = @driver.state

    def accept = WebSocket::Driver::Hybi.generate_accept(request[/Sec-WebSocket-Key: (\S+)/, 1])
  end

  def self.mask(payload, key) = WebSocket::Mask.mask(payload, key)
end
