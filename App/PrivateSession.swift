import Foundation
import Darwin

// Experimental transport. No DNS, system proxy, URLSession or fallback.
// Use on a worker queue. No raw descriptor escapes the operation.
struct PrivateSession {
    private let node: tailscale
    private let endpoint: String

    init(node: tailscale, peer: String, port: UInt16) throws {
        var addr = in_addr()
        guard node >= 0, port > 0, !peer.utf8.contains(0),
              inet_pton(AF_INET, peer, &addr) == 1,
              UInt32(bigEndian:addr.s_addr) & 0xffc00000 == 0x64400000
        else { throw GateError.invalid }
        self.node = node
        endpoint = peer + ":" + String(port)
    }

    func withConnection<T>(_ operation: (Int32) throws -> T) throws -> T {
        var fd: tailscale_conn = -1
        guard tailscale_dial(node,"tcp",endpoint,&fd) == 0, fd >= 0
        else { throw GateError.unavailable }
        defer { Darwin.close(fd) }
        var yes: Int32 = 1
        guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,socklen_t(MemoryLayout.size(ofValue:yes))) == 0
        else { throw GateError.unavailable }
        return try operation(fd)
    }
}
