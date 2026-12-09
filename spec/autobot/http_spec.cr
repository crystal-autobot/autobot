require "../spec_helper"
require "log/spec"

private PROXY_AUTHORIZATION = "Proxy-Authorization: "

private def serve_rejecting_proxy(server : TCPServer) : Channel(String?)
  auth_headers = Channel(String?).new(1)

  spawn do
    if socket = server.accept?
      auth_header = nil
      while (line = socket.gets) && !line.empty?
        auth_header = line.lchop(PROXY_AUTHORIZATION) if line.starts_with?(PROXY_AUTHORIZATION)
      end
      socket << "HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\n\r\n"
      socket.flush
      socket.close
      auth_headers.send(auth_header)
    end
  end

  auth_headers
end

private def serve_broken_tls_proxy(server : TCPServer) : Channel(Nil)
  finished = Channel(Nil).new

  spawn do
    while socket = server.accept?
      while (line = socket.gets) && !line.empty?
      end
      socket << "HTTP/1.1 200 Connection established\r\n\r\n"
      socket.flush
      socket.write("invalid tls handshake".to_slice)
      socket.flush
      socket.skip_to_end
      socket.close
      finished.send(nil)
    end
  end

  finished
end

private def wait_for_proxy(finished : Channel(Nil))
  select
  when finished.receive
  when timeout(2.seconds)
  end
end

describe Autobot::HTTP do
  describe ".build_client" do
    it "constructs client with specified uri" do
      client = Autobot::HTTP.build_client("http://example.com")
      client.should be_a(HTTP::Client)
    ensure
      client.close if client
    end
  end

  describe ".apply_proxy" do
    it "applies proxy configuration when proxy url is provided" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port
      client = Autobot::HTTP.build_client("http://example.com")
      Autobot::HTTP.apply_proxy(client, "http://127.0.0.1:#{port}")
      client.proxy?.should be_true
      if proxy = client.proxy
        proxy.host.should eq("127.0.0.1")
        proxy.port.should eq(port)
      else
        fail("expected proxy to be configured")
      end
    ensure
      client.close if client
      server.close if server
    end

    it "sends credentials from the proxy URL with CONNECT" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port
      auth_headers = serve_rejecting_proxy(server)
      client = Autobot::HTTP.build_client("https://api.telegram.org")

      expect_raises(IO::Error) do
        Autobot::HTTP.apply_proxy(client, "http://autobot:p%40ss@127.0.0.1:#{port}")
      end
      auth_headers.receive.should eq("Basic #{Base64.strict_encode("autobot:p@ss")}")
    ensure
      client.close if client
      server.close if server
    end

    it "rejects proxy URLs that are not http://host[:port]" do
      client = Autobot::HTTP.build_client("http://example.com")

      {"127.0.0.1:3128", "proxy.local:8080", "socks5://127.0.0.1:1080", "https://proxy.local", "http://"}.each do |url|
        expect_raises(ArgumentError, /Unsupported proxy URL/) do
          Autobot::HTTP.apply_proxy(client, url)
        end
      end
      client.proxy?.should be_false
    ensure
      client.close if client
    end

    it "keeps credentials out of the failure log" do
      client = Autobot::HTTP.build_client("http://example.com")

      Log.capture("autobot.http") do |logs|
        expect_raises(ArgumentError) do
          Autobot::HTTP.apply_proxy(client, "socks5://autobot:secret@127.0.0.1:1080")
        end
        logs.check(:error, "Failed to configure proxy (127.0.0.1:1080): " \
                           "Unsupported proxy URL, expected #{Autobot::HTTP::PROXY_URL_FORMAT}")
      end
    ensure
      client.close if client
    end
  end

  describe ".with_client" do
    it "yields client and processes request successfully" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port

      spawn do
        if socket = server.accept?
          while (line = socket.gets) && !line.empty?
          end
          body = "ok"
          socket << "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: keep-alive\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"
          socket.flush
          socket.close
        end
      end

      res = Autobot::HTTP.with_client("http://127.0.0.1:#{port}") do |client|
        response = client.get("/")
        response.body
      end

      res.should eq("ok")
    ensure
      server.close if server
    end

    it "guarantees client closure when block raises an exception" do
      expect_raises(ArgumentError, "block failure") do
        Autobot::HTTP.with_client("http://127.0.0.1:9999") do |_client|
          raise ArgumentError.new("block failure")
        end
      end
    end
  end

  describe "HTTP::Proxy::Client#open socket safety" do
    it "closes underlying socket when CONNECT handshake fails" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port

      spawn do
        while socket = server.accept?
          socket.close
        end
      end

      open_fds = Dir.children("/dev/fd").size
      proxy_client = HTTP::Proxy::Client.new("127.0.0.1", port)
      tls_ctx = OpenSSL::SSL::Context::Client.new

      expect_raises(Exception) do
        proxy_client.open(
          "api.telegram.org",
          443,
          tls: tls_ctx,
          dns_timeout: 2.seconds,
          connect_timeout: 2.seconds,
          read_timeout: 2.seconds,
          write_timeout: 2.seconds
        )
      end
      Dir.children("/dev/fd").size.should eq(open_fds)
    ensure
      server.close if server
    end

    it "closes underlying socket when the proxy rejects CONNECT" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port

      auth_headers = serve_rejecting_proxy(server)

      open_fds = Dir.children("/dev/fd").size
      proxy_client = HTTP::Proxy::Client.new("127.0.0.1", port, username: "autobot", password: "secret")
      tls_ctx = OpenSSL::SSL::Context::Client.new

      expect_raises(IO::Error) do
        proxy_client.open(
          "api.telegram.org",
          443,
          tls: tls_ctx,
          dns_timeout: 2.seconds,
          connect_timeout: 2.seconds,
          read_timeout: 2.seconds,
          write_timeout: 2.seconds
        )
      end
      auth_headers.receive
      Dir.children("/dev/fd").size.should eq(open_fds)
    ensure
      server.close if server
    end

    it "closes underlying socket when TLS negotiation fails" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port

      finished = serve_broken_tls_proxy(server)

      open_fds = Dir.children("/dev/fd").size
      proxy_client = HTTP::Proxy::Client.new("127.0.0.1", port)
      tls_ctx = OpenSSL::SSL::Context::Client.new

      expect_raises(OpenSSL::SSL::Error) do
        proxy_client.open(
          "api.telegram.org",
          443,
          tls: tls_ctx,
          dns_timeout: 2.seconds,
          connect_timeout: 2.seconds,
          read_timeout: 2.seconds,
          write_timeout: 2.seconds
        )
      end
      wait_for_proxy(finished)
      Dir.children("/dev/fd").size.should eq(open_fds)
    ensure
      server.close if server
    end

    it "releases the socket when the proxied TLS handshake fails via Autobot::HTTP.with_client" do
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port

      finished = serve_broken_tls_proxy(server)

      attempt = -> do
        expect_raises(OpenSSL::SSL::Error) do
          Autobot::HTTP.with_client("https://api.telegram.org", proxy: "http://127.0.0.1:#{port}") do |client|
            client.get("/")
          end
        end
      end

      attempt.call
      wait_for_proxy(finished)
      open_fds = Dir.children("/dev/fd").size
      attempt.call
      wait_for_proxy(finished)
      Dir.children("/dev/fd").size.should eq(open_fds)
    ensure
      server.close if server
    end
  end
end
