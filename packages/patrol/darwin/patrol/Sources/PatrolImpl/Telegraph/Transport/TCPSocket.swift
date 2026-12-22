//
//  TCPSocket.swift
//  Telegraph
//
//  Created by Yvo van Beek on 2/2/17.
//  Copyright © 2017 Building42. All rights reserved.
//
//  Patrol: implemented with Network.framework instead of CocoaAsyncSocket,
//  so that the patrol pod has no dependencies (they would end up in app
//  builds). Same API as before; TLS isn't supported (Patrol doesn't use it).
//

import Foundation
import Network

// MARK: TCPSocketClose

public enum TCPSocketClose {
  case immediately
  case afterReading
  case afterWriting
  case afterReadingAndWriting
}

// MARK: TCPSocketDelegate

public protocol TCPSocketDelegate: AnyObject {
  func socketDidOpen(_ socket: TCPSocket)
  func socketDidClose(_ socket: TCPSocket, error: Error?)
  func socketDidRead(_ socket: TCPSocket, data: Data, tag: Int)
  func socketDidWrite(_ socket: TCPSocket, tag: Int)
}

public enum TCPSocketError: Error {
  case connectTimeout
  case readTimeout
  case writeTimeout
  case startTimeout
  case tlsNotSupported
}

// MARK: TCPSocket

/// The connection starts once it has a queue (setDelegateQueue or connect).
/// All delegate calls happen on that queue.
public final class TCPSocket: NSObject {
  /// The endpoint to connect to.
  public let endpoint: Endpoint

  /// The delegate to handle socket events.
  public weak var delegate: TCPSocketDelegate?

  private let connection: NWConnection
  // Only accessed on the connection's queue.
  private var closeError: Error?

  /// Creates a socket to connect to an endpoint.
  public init(endpoint: Endpoint, tlsPolicy: TLSPolicy? = nil) {
    self.endpoint = endpoint
    self.connection = NWConnection(
      host: NWEndpoint.Host(endpoint.host),
      port: NWEndpoint.Port(rawValue: UInt16(clamping: endpoint.port)) ?? .any,
      using: .tcp)
    super.init()
  }

  /// Creates a socket for a connection accepted by a listener.
  internal init(connection: NWConnection) {
    self.endpoint = Endpoint(connection.endpoint) ?? Endpoint(host: "", port: 0)
    self.connection = connection
    super.init()
  }

  deinit {
    connection.cancel()
  }

  /// Indicates if the socket is connected.
  public var isConnected: Bool {
    return connection.state == .ready
  }

  /// The local endpoint information, only available when connected.
  public var localEndpoint: Endpoint? {
    return connection.currentPath?.localEndpoint.flatMap(Endpoint.init)
  }

  /// The remote endpoint information, only available when connected.
  public var remoteEndpoint: Endpoint? {
    return connection.currentPath?.remoteEndpoint.flatMap(Endpoint.init)
  }

  /// The queue for delegate calls.
  public var queue: DispatchQueue? {
    return connection.queue
  }

  /// Sets the delegate that will receive delegate calls on the provided queue.
  public func setDelegate(_ delegate: TCPSocketDelegate, queue: DispatchQueue) {
    self.delegate = delegate
    setDelegateQueue(queue)
  }

  /// Sets the queue to perform the delegate calls on and starts the connection.
  public func setDelegateQueue(_ queue: DispatchQueue) {
    guard connection.queue == nil else { return }

    connection.stateUpdateHandler = { [weak self] state in
      guard let self = self else { return }

      switch state {
      case .ready:
        self.delegate?.socketDidOpen(self)
      case .waiting(let error), .failed(let error):
        self.close(error: error)
      case .cancelled:
        self.delegate?.socketDidClose(self, error: self.closeError)
      default:
        break
      }
    }
    connection.start(queue: queue)
  }

  /// Opens the connection, calls the delegate if it succeeds / fails.
  public func connect(timeout: TimeInterval = 30) {
    setDelegateQueue(DispatchQueue(label: "Telegraph.TCPSocket"))
    guard timeout >= 0, let queue = connection.queue else { return }
    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
      guard let self = self, self.connection.state != .ready else { return }
      self.close(error: TCPSocketError.connectTimeout)
    }
  }

  /// Closes the connection.
  public func close(when: TCPSocketClose = .immediately) {
    guard when != .immediately else { return connection.cancel() }

    // Writes are sent in order, so this closes after the pending writes.
    connection.send(
      content: nil, contentContext: .finalMessage, isComplete: true,
      completion: .contentProcessed { [weak self] _ in self?.connection.cancel() })
  }

  /// Reads data with a timeout and tag.
  public func read(timeout: TimeInterval = -1, tag: Int = 0) {
    receive(minLength: 1, maxLength: 65536, timeout: timeout, tag: tag)
  }

  /// Reads data with a max length, timeout and tag.
  public func read(maxLength: Int, timeout: TimeInterval = -1, tag: Int = 0) {
    receive(minLength: maxLength, maxLength: maxLength, timeout: timeout, tag: tag)
  }

  /// Writes data with a timeout and tag.
  public func write(data: Data, timeout: TimeInterval = -1, tag: Int = 0) {
    let timer = startTimer(timeout: timeout, error: TCPSocketError.writeTimeout)
    connection.send(
      content: data,
      completion: .contentProcessed { [weak self] error in
        timer?.stop()
        guard let self = self else { return }
        if let error = error {
          self.close(error: error)
        } else {
          self.delegate?.socketDidWrite(self, tag: tag)
        }
      })
  }

  /// Starts the TLS handshake for secure connections. Not supported.
  public func startTLS(config: TLSConfig = TLSConfig()) {
    connection.queue?.async { self.close(error: TCPSocketError.tlsNotSupported) }
  }

  private func receive(minLength: Int, maxLength: Int, timeout: TimeInterval, tag: Int) {
    let timer = startTimer(timeout: timeout, error: TCPSocketError.readTimeout)
    connection.receive(minimumIncompleteLength: minLength, maximumLength: maxLength) {
      [weak self] data, _, isComplete, error in
      timer?.stop()
      guard let self = self else { return }

      if let data = data, !data.isEmpty {
        self.delegate?.socketDidRead(self, data: data, tag: tag)
      }
      if let error = error {
        self.close(error: error)
      } else if isComplete {
        self.connection.cancel()
      }
    }
  }

  /// Closes the socket with an error unless the timer is stopped in time.
  private func startTimer(timeout: TimeInterval, error: TCPSocketError) -> DispatchTimer? {
    guard timeout >= 0, let queue = connection.queue else { return nil }
    return DispatchTimer.run(at: Date().addingTimeInterval(timeout), queue: queue) {
      [weak self] in self?.close(error: error)
    }
  }

  /// Must be called on the connection's queue. The delegate is told in the
  /// .cancelled state, which happens only once.
  private func close(error: Error) {
    if closeError == nil {
      closeError = error
    }
    connection.cancel()
  }
}

/// ReadStream and WriteStream implementation

extension TCPSocket: ReadStream, WriteStream {
  /// Reads data with a timeout and tag.
  public func read(timeout: TimeInterval) {
    read(timeout: timeout, tag: 0)
  }

  /// Writes data with a timeout and tag.
  public func write(data: Data, timeout: TimeInterval) {
    write(data: data, timeout: timeout, tag: 0)
  }

  /// Flushes any open writes.
  public func flush() {}
}

extension Endpoint {
  init?(_ endpoint: NWEndpoint) {
    guard case .hostPort(let host, let port) = endpoint else { return nil }

    if case .name(let name, _) = host {
      self.init(host: name, port: port.rawValue)
    } else {
      self.init(host: "\(host)", port: port.rawValue)
    }
  }
}
