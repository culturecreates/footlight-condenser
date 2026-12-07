# frozen_string_literal: true

require "ffi"
require "json"

module EventLifecycle
  # Linux child-process boundary for trusted existing Ruby DSL. All inherited
  # sockets are closed, and seccomp forbids network, exec, process creation and
  # descriptor-stealing syscalls. The parent never installs a seccomp filter.
  # This is not a filesystem sandbox for hostile operator-authored programs.
  class NoFetchSandbox
    Unavailable = Class.new(StandardError)
    VERSION = "linux_seccomp_saved_dsl_v1"
    MAX_RESULT_BYTES = 131_072
    TIMEOUT = 3
    DENIED_SYSCALLS = %w[socket socketpair socketcall connect bind listen accept accept4
      sendto sendmsg sendmmsg recvfrom recvmsg recvmmsg shutdown
      execve execveat fork vfork clone clone3 ptrace pidfd_getfd
      process_vm_readv process_vm_writev io_uring_setup io_uring_register io_uring_enter
      setns unshare bpf kill tkill tgkill].freeze

    def self.supported?
      return false unless RUBY_PLATFORM.include?("linux") && Process.respond_to?(:fork) && File.directory?("/proc/self/fd")
      bindings
      true
    rescue LoadError
      false
    end

    def self.call(timeout: TIMEOUT, &work)
      raise Unavailable, "No-fetch DSL requires Linux fork, /proc and libseccomp" unless supported?
      reader, writer = IO.pipe
      pid = fork do
        reader.close
        STDIN.reopen(File::NULL)
        STDOUT.reopen(File::NULL, "w")
        STDERR.reopen(File::NULL, "w")
        GC.disable
        begin
          Process.setrlimit(Process::RLIMIT_CPU, 2, 2)
          # Fork inherits Rails' database/HTTP/Redis descriptors. A filter on
          # new connections alone is insufficient: close existing sockets too.
          Dir.children("/proc/self/fd").each do |entry|
            fd = Integer(entry, 10)
            bindings.close(fd) if File.socket?("/proc/self/fd/#{fd}")
          rescue Errno::ENOENT
            next
          end
          install_filter!
          value = { "ok" => true, "value" => work.call }
        rescue Exception => error # Also contain SystemExit/ScriptError in the child.
          value = { "ok" => false, "error_class" => error.class.name }
        end
        payload = JSON.generate(value)
        if payload.bytesize > MAX_RESULT_BYTES
          payload = JSON.generate("ok" => false, "error_class" => "ResultTooLarge")
        end
        writer.write(payload)
        writer.close
        Process.exit!(0)
      end
      writer.close
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      payload = +""
      loop do
        left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise Unavailable, "Saved-document DSL exceeded its execution deadline" if left <= 0 || !IO.select([reader], nil, nil, left)
        begin
          payload << reader.read_nonblock(16_384)
          raise Unavailable, "Saved-document DSL result exceeds its limit" if payload.bytesize > MAX_RESULT_BYTES
        rescue IO::WaitReadable
          next
        rescue EOFError
          break
        end
      end
      _, status = Process.waitpid2(pid)
      pid = nil
      raise Unavailable, "Saved-document DSL subprocess failed" unless status.success?
      result = JSON.parse(payload)
      raise Unavailable, "Saved-document DSL was blocked or failed (#{result['error_class']})" unless result["ok"] == true
      result.fetch("value")
    rescue JSON::ParserError, KeyError, SystemCallError => error
      raise Unavailable, "Saved-document DSL execution unavailable (#{error.class})"
    ensure
      reader&.close unless reader&.closed?
      writer&.close unless writer&.closed?
      if pid
        Process.kill("KILL", pid) rescue Errno::ESRCH
        Process.waitpid(pid) rescue Errno::ECHILD
      end
    end

    def self.bindings
      @bindings ||= Module.new do
        extend FFI::Library
        ffi_lib "libseccomp.so.2", FFI::Library::LIBC
        attach_function :seccomp_init, [:uint32], :pointer
        attach_function :seccomp_rule_add, [:pointer, :uint32, :int, :uint32], :int
        attach_function :seccomp_syscall_resolve_name, [:string], :int
        attach_function :seccomp_load, [:pointer], :int
        attach_function :seccomp_release, [:pointer], :void
        attach_function :close, [:int], :int
      end
    end
    private_class_method :bindings

    def self.install_filter!
      context = bindings.seccomp_init(0x7fff0000) # SCMP_ACT_ALLOW
      raise Unavailable, "Cannot initialize no-fetch enforcement" if context.null?
      begin
        DENIED_SYSCALLS.each do |name|
          syscall = bindings.seccomp_syscall_resolve_name(name)
          next if syscall < 0 # No such syscall on the native architecture.
          code = bindings.seccomp_rule_add(context, 0x00050000 | Errno::EPERM::Errno, syscall, 0)
          raise Unavailable, "Cannot configure no-fetch enforcement" unless code.zero?
        end
        raise Unavailable, "Cannot install no-fetch enforcement" unless bindings.seccomp_load(context).zero?
      ensure
        bindings.seccomp_release(context)
      end
    end
    private_class_method :install_filter!
  end
end
