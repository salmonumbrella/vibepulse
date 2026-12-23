import Foundation
import os

struct ProcessOutput: Sendable {
  let stdout: Data
  let stderr: Data
  let status: Int32
  var timedOut = false
  var truncated = false
}

/// Runs a command without a shell. With no deadline it waits for as long as the command takes.
enum ProcessRunner {
  static func run(
    executable: URL,
    arguments: [String],
    environment: [String: String],
    workingDirectory: URL? = nil,
    deadline: TimeInterval? = nil,
    outputLimit: Int = .max
  ) throws -> ProcessOutput {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    if let workingDirectory { process.currentDirectoryURL = workingDirectory }
    process.standardInput = FileHandle.nullDevice
    let outputPipe = Pipe()
    let errorPipe = Pipe()
    process.standardOutput = outputPipe
    process.standardError = errorPipe
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }

    try process.run()

    // Drain both pipes concurrently. Reading one to EOF first deadlocks once the child
    // fills the other pipe's buffer (~64 KB).
    let stdout = PipeDrain(outputPipe.fileHandleForReading, limit: outputLimit)
    let stderr = PipeDrain(errorPipe.fileHandleForReading, limit: outputLimit)

    guard let deadline else {
      stdout.wait()
      stderr.wait()
      exited.wait()
      return ProcessOutput(
        stdout: stdout.data, stderr: stderr.data, status: process.terminationStatus,
        truncated: stdout.truncated || stderr.truncated)
    }

    var timedOut = false
    if exited.wait(timeout: .now() + deadline) == .timedOut {
      timedOut = true
      process.terminate()
      if exited.wait(timeout: .now() + 2) == .timedOut {
        kill(process.processIdentifier, SIGKILL)
        exited.wait()
      }
    }
    // A helper the command started can keep the pipes open after the command exits.
    // Take what is already buffered, then stop waiting.
    stdout.stopWhenIdle()
    stderr.stopWhenIdle()
    stdout.wait()
    stderr.wait()
    return ProcessOutput(
      stdout: stdout.data, stderr: stderr.data, status: process.terminationStatus,
      timedOut: timedOut, truncated: stdout.truncated || stderr.truncated)
  }
}

private final class PipeDrain: @unchecked Sendable {
  private struct State {
    var data = Data()
    var truncated = false
    var stopWhenIdle = false
  }
  private let state = OSAllocatedUnfairLock(initialState: State())
  private let finished = DispatchGroup()

  var data: Data { state.withLock { $0.data } }
  var truncated: Bool { state.withLock { $0.truncated } }

  init(_ handle: FileHandle, limit: Int) {
    finished.enter()
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      read(handle, limit: limit)
      finished.leave()
    }
  }

  func stopWhenIdle() { state.withLock { $0.stopWhenIdle = true } }
  func wait() { finished.wait() }

  private func read(_ handle: FileHandle, limit: Int) {
    var buffer = [UInt8](repeating: 0, count: 65_536)
    while true {
      var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
      let ready = poll(&descriptor, 1, 100)
      if ready == 0 {
        if state.withLock({ $0.stopWhenIdle }) { return }
        continue
      }
      if ready < 0 {
        if errno == EINTR { continue }
        return
      }
      let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      guard count > 0 else { return }
      let chunk = Data(buffer[0..<count])
      state.withLock {
        // Keep reading past the limit so the child never blocks on a full pipe.
        let room = max(0, limit - $0.data.count)
        $0.data.append(chunk.prefix(room))
        if chunk.count > room { $0.truncated = true }
      }
    }
  }
}
