import Foundation

// Lo que hacen en la red los procesos del sistema y de otros usuarios. netstat llega vacío en macOS 27, pero nettop los enseña sin administrador.

private let estadosNettop = ["Listen": "LISTEN", "Established": "ESTABLISHED", "SynSent": "SYN_SENT", "SynReceived": "SYN_RCVD", "CloseWait": "CLOSE_WAIT", "FinWait1": "FIN_WAIT_1", "FinWait2": "FIN_WAIT_2",
                             "Closing": "CLOSING", "LastAck": "LAST_ACK", "TimeWait": "TIME_WAIT", "Closed": "CLOSED"]

/// Dirección y puerto. En IPv6 los separa un punto; en IPv4, dos puntos.
func partirNettop(_ x: Substring, v6: Bool) -> (String, String) {
    guard let i = x.lastIndex(of: v6 ? "." : ":") ?? x.lastIndex(of: ":") else { return (String(x), "") }
    return (String(x[..<i]), String(x[x.index(after: i)...]))
}

func interpretarSocketsNettop(_ t: String) -> [Socket] {
    var r: [Socket] = [], pid = 0, nombre = ""
    for l in t.split(separator: "\n") {
        let c = l.split(separator: ",", omittingEmptySubsequences: false)
        guard let a = c.first else { continue }
        if let m = a.firstMatch(of: #/^(tcp|udp)([46]) (.+)<->(.+)$/#) {
            let v6 = m.2 == "6", x = partirNettop(m.3, v6: v6), y = partirNettop(m.4, v6: v6), tcp = m.1 == "tcp"
            guard pid > 0, x.1 != "*", !x.1.isEmpty else { continue }  // un UDP sin puerto no habla con nadie todavía
            var s = Socket(pid: pid, nombre: nombre, proto: tcp ? "TCP" : "UDP", ipLocal: x.0, puertoLocal: x.1)
            if y.1 != "*", !y.1.isEmpty { s.ipRemota = y.0; s.puertoRemoto = y.1 }
            if tcp { let e = c.count > 1 ? String(c[1]) : ""; s.estado = estadosNettop[e] ?? e.uppercased() }
            r.append(s)
        } else if let i = a.lastIndex(of: "."), let n = Int(a[a.index(after: i)...]) { pid = n; nombre = String(a[..<i]) }
    }
    return r
}

/// Solo lo ajeno: lo de tus procesos ya se lee directamente, más al día.
func leerRedSistema(_ procesos: [Proceso], nettop: () -> (codigo: Int32, salida: String) = { let r = ejecutar("/usr/bin/nettop", ["-L", "1", "-n", "-x", "-J", "state"], limite: 5); return (r.codigo, r.salida) }) -> [Socket]? {
    let r = nettop()
    let todos = interpretarSocketsNettop(r.salida)
    guard r.codigo == 0, !todos.isEmpty else { return nil }
    let mios = Set(procesos.lazy.filter { $0.uid == getuid() }.map(\.pid))
    return todos.filter { !mios.contains($0.pid) }
}
