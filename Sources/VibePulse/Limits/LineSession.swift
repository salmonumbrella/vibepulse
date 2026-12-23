import Foundation

/// Talks to a command that exchanges one JSON object per line, until a deadline.
final class LineSession {
  private let process = Process()
  private let input: FileHandle
  private let output: FileHandle
  private let deadline: Date
  private var buffer = Data()

  init(
    executable: URL, arguments: [String], environment: [String: String], timeout: TimeInterval
  ) throws {
    let (inputPipe, outputPipe) = (Pipe(), Pipe())
    input = inputPipe.fileHandleForWriting
    output = outputPipe.fileHandleForReading
    deadline = Date().addingTimeInterval(timeout)
    // Writing to a command that has quit would otherwise end VibePulse with SIGPIPE.
    _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    process.standardInput = inputPipe
    process.standardOutput = outputPipe
    process.standardError = FileHandle.nullDevice
    try process.run()
  }

  func send(_ message: [String: Any]) throws {
    var data = try JSONSerialization.data(withJSONObject: message)
    data.append(0x0A)
    try input.write(contentsOf: data)
  }

  /// The next JSON object. Lines that are not JSON are skipped.
  func receive() throws -> [String: Any] {
    while true {
      while let newline = buffer.firstIndex(of: 0x0A) {
        let line = Data(buffer[buffer.startIndex..<newline])
        buffer.removeSubrange(buffer.startIndex...newline)
        if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
          return object
        }
      }
      let left = deadline.timeIntervalSinceNow
      guard left > 0 else { throw LimitFailure.timedOut }
      var descriptor = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
      let ready = poll(&descriptor, 1, Int32(min(left * 1000, 1000)) + 1)
      if ready == 0 || (ready < 0 && errno == EINTR) { continue }
      var bytes = [UInt8](repeating: 0, count: 65_536)
      let count = Darwin.read(output.fileDescriptor, &bytes, bytes.count)
      guard count > 0, buffer.count < 4 * 1024 * 1024 else { throw LimitFailure.failed }
      buffer.append(contentsOf: bytes[0..<count])
    }
  }

  func close() {
    try? input.close()
    if process.isRunning { process.terminate() }
    let giveUp = Date().addingTimeInterval(2)
    while process.isRunning, Date() < giveUp { Thread.sleep(forTimeInterval: 0.02) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
  }
}
