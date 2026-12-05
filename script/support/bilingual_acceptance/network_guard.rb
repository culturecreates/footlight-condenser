# frozen_string_literal: true
require "socket"
require "net/http"
require "resolv"

module BilingualAcceptance
  # Defense in depth for trusted DSL in the offline acceptance process. PG's
  # verified local libpq connection is separate; HTTP and subprocesses are denied.
  module NetworkGuard
    Blocked = Class.new(Exception)
    class << self
      attr_reader :attempts
      def install!
        return if @installed
        @installed = true
        @attempts = []
        deny = ->(kind) { NetworkGuard.attempts << kind; raise Blocked, "Offline acceptance denied #{kind}" }
        Net::HTTP.prepend(Module.new { define_method(:request) { |*| deny.call("http") } })
        TCPSocket.singleton_class.prepend(Module.new do
          define_method(:new) { |*| deny.call("tcp") }
          define_method(:open) { |*| deny.call("tcp") }
        end)
        Socket.singleton_class.prepend(Module.new { define_method(:tcp) { |*| deny.call("tcp") } })
        [Socket, Addrinfo].each do |type|
          type.singleton_class.prepend(Module.new do
            define_method(:getaddrinfo) do |*args, **kwargs|
              deny.call("dns") unless %w[127.0.0.1 ::1].include?(args.first.to_s)
              super(*args, **kwargs)
            end
          end)
        end
        Resolv.singleton_class.prepend(Module.new { define_method(:getaddresses) { |*| deny.call("dns") } })
        Socket.prepend(Module.new do
          define_method(:connect) { |*| deny.call("socket_connect") }
          define_method(:connect_nonblock) { |*| deny.call("socket_connect") }
        end)
        UDPSocket.prepend(Module.new do
          define_method(:connect) { |*| deny.call("udp") }
          define_method(:send) { |*| deny.call("udp") }
        end)
        Kernel.prepend(Module.new do
          %i[system exec spawn `].each { |method| define_method(method) { |*| deny.call("subprocess") } }
          define_method(:open) do |path, *args, **kwargs, &block|
            deny.call("subprocess") if path.to_s.start_with?("|")
            super(path, *args, **kwargs, &block)
          end
        end)
        Process.singleton_class.prepend(Module.new do
          %i[spawn exec].each { |method| define_method(method) { |*| deny.call("subprocess") } }
        end)
        IO.singleton_class.prepend(Module.new { define_method(:popen) { |*| deny.call("subprocess") } })
      end
    end
  end
end
