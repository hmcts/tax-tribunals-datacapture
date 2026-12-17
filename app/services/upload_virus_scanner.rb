require 'tempfile'
require 'time'

class UploadVirusScanner
  EXECUTABLE = '/usr/bin/clamdscan'.freeze
  TIMEOUT_SECONDS = 10
  # The container readiness scan also runs before Rails loads.
  MAX_SIGNATURE_AGE = 72 * 60 * 60
  POLL_INTERVAL = 0.02
  MAX_OUTPUT_BYTES = 4096
  DETECTION_STATUS = 1

  def self.check!(bytes)
    if Rails.env.development? && ENV['SCAN_LOCAL_UPLOADS'] != 'true'
      Rails.logger.info('Local upload scanning disabled in development')
      return
    end

    case scan(bytes)
    when :clean then true
    when :infected then raise Uploader::InfectedFileError
    else raise Uploader::UploaderError, 'Upload virus scan unavailable or incomplete'
    end
  end

  def self.scan(bytes)
    new.scan(bytes)
  end

  def scan(bytes)
    @deadline = monotonic_time + TIMEOUT_SECONDS
    return :error unless fresh_signatures?

    Tempfile.create('upload', binmode: true) do |file|
      file.write(bytes)
      file.close
      status, output = run('--fdpass', '--no-summary', file.path)
      verdict(status, output, file.path)
    end
  rescue SystemCallError, IOError, ArgumentError
    :error
  end

  private

  # The container supervisor also uses this wrapper before Rails has loaded.
  def scanner_executable
    return EXECUTABLE unless defined?(Rails) && Rails.env.development? && RUBY_PLATFORM.include?('darwin')

    '/opt/homebrew/bin/clamdscan'
  end

  # The daemon's version includes the loaded daily database number and build time.
  def fresh_signatures?
    status, output = run('--version')
    match = output.match(%r{\AClamAV [^/\s]+/[1-9]\d*/(\w{3} \w{3} [ \d]\d \d\d:\d\d:\d\d \d{4})\z})
    return false unless status.success? && match

    published = Time.strptime("#{match[1]} UTC", '%a %b %e %T %Y %Z')
    (Time.now.utc - published).between?(0, MAX_SIGNATURE_AGE)
  end

  def verdict(status, output, path)
    return :clean if status.success? && output == "#{path}: OK"
    return :error unless status.exitstatus == DETECTION_STATUS
    return :error unless output.match?(/\A#{Regexp.escape(path)}: \S+ FOUND\z/)
    return :error if output.match?(/Heuristics\.(Limits|Encrypted)\./)

    :infected
  end

  # Pass the private file descriptor over the local socket, never a user filename.
  # Bound output as well as elapsed time; never include client output in logs.
  def run(*)
    IO.pipe do |reader, writer|
      environment = { 'TZ' => 'UTC', 'LC_ALL' => 'C' }
      pid = Process.spawn(environment, scanner_executable, *, out: writer, err: File::NULL, in: File::NULL)
      writer.close
      status = wait_for(pid)
      output = reader.read_nonblock(MAX_OUTPUT_BYTES, exception: false).to_s
      raise IOError if output.bytesize == MAX_OUTPUT_BYTES

      [status, output.chomp]
    end
  end

  # Reap the client before releasing its input, even on request interruption.
  def wait_for(pid)
    status = nil
    loop do
      raise Errno::ETIMEDOUT if monotonic_time >= @deadline
      _, status = Process.wait2(pid, Process::WNOHANG)
      return status if status

      sleep POLL_INTERVAL
    end
  ensure
    terminate(pid) unless status
  end

  def terminate(pid)
    Process.kill('KILL', pid)
  ensure
    Process.wait(pid)
  end

  def monotonic_time
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
