require "test_helper"
require "socket"

class EventLifecycle::NoFetchSandboxTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "trusted Ruby transformations run in the isolated child without filtering the parent" do
    original = File.read("/proc/self/status").lines.grep(/^Seccomp/)
    assert_equal({ "dates" => ["2026-01-01"] }, EventLifecycle::NoFetchSandbox.call { { dates: [" 2026-01-01 "].map(&:strip) } })
    assert_equal original, File.read("/proc/self/status").lines.grep(/^Seccomp/)
    server = TCPServer.new("127.0.0.1", 0)
    assert server.addr[1].positive?, "The parent must still be able to use its normal transport"
  ensure
    server&.close
  end

  test "an indirect Ruby socket attempt cannot make an actual request" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    error = assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) do
      EventLifecycle::NoFetchSandbox.call { Object.const_get("TCP" + "Socket").new("127.0.0.1", port).write("GET / HTTP/1.0\r\n\r\n") }
    end
    assert_match(/EPERM|EACCES/, error.message)
    assert_nil IO.select([server], nil, nil, 0), "No connection may reach the controlled fixture"
  ensure
    server&.close
  end

  test "an inherited connected socket cannot bypass admission or write to a network peer" do
    server = TCPServer.new("127.0.0.1", 0)
    client = TCPSocket.new("127.0.0.1", server.addr[1])
    peer = server.accept
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { client.write("unexpected request") } }
    assert_nil IO.select([peer], nil, nil, 0)
    client.write("parent still owns this socket")
    assert_equal "parent still owns this socket", peer.readpartial(100)
  ensure
    [client, peer, server].each { |io| io&.close }
  end

  test "exec subprocesses interruption and missing isolation fail closed" do
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { system(RbConfig.ruby, "-e", "exit 0") || raise("exec refused") } }
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call(timeout: 0.05) { loop {} } }
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { exit!(0) } }
    EventLifecycle::NoFetchSandbox.stubs(:supported?).returns(false)
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { flunk "Must not execute without enforcement" } }
  end

  test "large results and Ruby failures cannot escape as successful empty Dates" do
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { "x" * (EventLifecycle::NoFetchSandbox::MAX_RESULT_BYTES + 1) } }
    assert_raises(EventLifecycle::NoFetchSandbox::Unavailable) { EventLifecycle::NoFetchSandbox.call { raise "broken extraction" } }
    assert_equal [], EventLifecycle::NoFetchSandbox.call { [] }
  end
end
