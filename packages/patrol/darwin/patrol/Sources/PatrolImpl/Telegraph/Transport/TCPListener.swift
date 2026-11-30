//
//  TCPListener.swift
//  Telegraph
//
//  Created by Yvo van Beek on 2/17/17.
//  Copyright © 2017 Building42. All rights reserved.
//
//  Patrol: implemented with Network.framework instead of CocoaAsyncSocket.
//  Same API as before; TLS isn't supported (Patrol doesn't use it).
//

import Foundation
import Network

public protocol TCPListenerDelegate: AnyObject {
  /// Called when the listener accepts a new incoming socket
  func listener(_ listener: TCPListener, didAcceptSocket socket: TCPSocket)

  /// Called when the listener socket has disconnected
  func listenerDisconnected(_ listener: TCPListener, error: Error?)
}

public final class TCPListener: NSObject {
  /// The delegate to handle listener events.
  public weak var delegate: TCPListenerDelegate?

  /// The interface the listener listens on (an IP address).
  public let interface: String?

  /// The TLS configuration for secure connections. Not supported.
  public let tlsConfig: TLSConfig?

  private let listenerPort: Endpoint.Port
  private var listener: NWListener?

  /// Creates a listener that listens on the provided port and interface.
  public init(port: Endpoint.Port, interface: String? = nil, tlsConfig: TLSConfig? = nil) {
    self.listenerPort = port
    self.interface = interface
    self.tlsConfig = tlsConfig

    super.init()
  }

  /// Indicates if the listener is active.
  public var isListening: Bool {
    return listener?.state == .ready
  }

  /// The port the listener listens on.
  public var port: Endpoint.Port {
    return listener?.port.map { Endpoint.Port($0.rawValue) } ?? listenerPort
  }

  /// The queue for delegate calls.
  public var queue: DispatchQueue? {
    return listener?.queue
  }

  /// Starts the listener with a queue to perform the delegate calls on.
  /// Waits until it listens, so that errors (e.g. port in use) are thrown.
  public func start(queue: DispatchQueue) throws {
    dispatchPrecondition(condition: .notOnQueue(queue))
    if tlsConfig != nil { throw TCPSocketError.tlsNotSupported }

    let port = NWEndpoint.Port(rawValue: UInt16(clamping: listenerPort)) ?? .any
    let parameters = NWParameters.tcp
    if let interface = interface {
      parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(interface), port: port)
    }
    let listener =
      try interface == nil
      ? NWListener(using: parameters, on: port) : NWListener(using: parameters)
    self.listener = listener

    let started = DispatchSemaphore(value: 0)
    var startError: Error?
    var stopError: Error?
    var didStart = false

    listener.stateUpdateHandler = { [weak self] state in
      guard let self = self else { return }

      switch state {
      case .ready:
        didStart = true
        started.signal()
      case .waiting(let error), .failed(let error):
        if didStart {
          if stopError == nil { stopError = error }
          self.listener?.cancel()
        } else {
          startError = error
          started.signal()
        }
      case .cancelled:
        if didStart {
          self.delegate?.listenerDisconnected(self, error: stopError)
        }
      default:
        break
      }
    }
    listener.newConnectionHandler = { [weak self] connection in
      guard let self = self else { return connection.cancel() }
      self.delegate?.listener(self, didAcceptSocket: TCPSocket(connection: connection))
    }
    listener.start(queue: queue)

    if started.wait(timeout: .now() + 10) == .timedOut {
      listener.cancel()
      throw TCPSocketError.startTimeout
    }
    if let error = startError {
      listener.cancel()
      throw error
    }
  }

  /// Stops the listener.
  public func stop() {
    listener?.cancel()
  }
}
