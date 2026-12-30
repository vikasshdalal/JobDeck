import Foundation
import Network

// Exercise the production TLS configuration with disposable keys and a synthetic payload.
@main struct CheckLink {
  static func main() throws {
    let key = LinkKey()
    precondition(LinkKey(code: key.code)?.secret == key.secret)
    precondition(LinkKey(code: "bad") == nil)
    let p = key.parameters()
    p.requiredInterfaceType = .loopback
    let listener = try NWListener(using: p)
    let sent = Data(LinkKey().code.utf8)
    listener.newConnectionHandler = { conn in
      conn.start(queue: .main)
      conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { d, _, _, _ in
        guard d == Data([1]) else {
          conn.cancel()
          return
        }
        conn.send(
          content: sent, contentContext: .finalMessage, isComplete: true,
          completion: .contentProcessed { _ in conn.cancel() })
      }
    }
    listener.stateUpdateHandler = { state in
      guard case .ready = state, let port = listener.port else { return }
      let client = NWConnection(host: "127.0.0.1", port: port, using: key.parameters())
      client.start(queue: .main)
      client.send(content: Data([1]), completion: .contentProcessed { _ in })
      func receive(_ accumulated: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, done, error in
          let buffer = accumulated + (d ?? Data())
          guard error == nil else {
            print(error as Any)
            exit(1)
          }
          guard done else {
            receive(buffer)
            return
          }
          precondition(buffer == sent)
          client.cancel()
          print("TLS pairing response and end of stream verified")
          exit(0)
        }
      }
      receive(Data())
    }
    listener.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(2) }
    dispatchMain()
  }
}
