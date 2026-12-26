import Darwin
import Foundation

// Lectura directa del sistema, sin lanzar ps ni lsof en cada revisión. Da lo mismo que ellos sobre tus procesos (se comprueba con --comparar).

private let relojMach: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
private let usuarios = Recuerdo<String> { uid in getpwuid(uid_t(uid) ?? 0).map { String(cString: $0.pointee.pw_name) } ?? uid }

/// Tiempo en marcha, con el formato de ps: [[días-]horas:]minutos:segundos.
func enMarchaDesde(_ inicio: UInt64, ahora: Double) -> String {
    let s = max(0, Int(ahora - Double(inicio) / 1_000_000)), d = s / 86400
    func dos(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    let base = dos(s / 60 % 60) + ":" + dos(s % 60)
    return d > 0 ? "\(d)-\(dos(s / 3600 % 24)):\(base)" : s >= 3600 ? "\(dos(s / 3600)):\(base)" : base
}

func tablaDelKernel() -> [kinfo_proc] {
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], n = 0
    guard sysctl(&mib, 3, nil, &n, nil, 0) == 0 else { return [] }
    let cabe = n / MemoryLayout<kinfo_proc>.stride + 64
    var b = [kinfo_proc](repeating: kinfo_proc(), count: cabe)
    n = cabe * MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, 3, &b, &n, nil, 0) == 0 else { return [] }
    return Array(b.prefix(n / MemoryLayout<kinfo_proc>.stride))
}

/// La CPU y la memoria de los procesos del sistema y de otros usuarios solo las sabe ps. Se le pregunta cada minuto, o en cada revisión si se está viendo Procesos.
final class LectorProcesos {
    private struct Previo { var cpu: Double, hora: Double, disco: Par? = nil, dePs: (cpu: Double, mb: Double, ruta: String)? = nil, deTop: Double? = nil }
    private var previos: [String: Previo] = [:], ultimoPs = 0.0, ultimoTop = 0.0
    private(set) var vecesPs = 0
    func leer(conPs: Bool = false, conMemoria: Bool = false) throws -> [Proceso] {
        let t = tablaDelKernel(), ahora = Date().timeIntervalSince1970, yo = getuid()
        guard t.count > 1 else { return try leerProcesos() }
        var r: [Proceso] = [], nuevos: [String: Previo] = [:], falta = false
        r.reserveCapacity(t.count)
        for k in t where k.kp_proc.p_pid > 0 {
            let pid = Int(k.kp_proc.p_pid), uid = k.kp_eproc.e_ucred.cr_uid, zombi = k.kp_proc.p_stat == CChar(SZOMB)
            let ini = k.kp_proc.p_un.__p_starttime, inicio = UInt64(ini.tv_sec) * 1_000_000 + UInt64(ini.tv_usec), clave = "\(pid)|\(inicio)"
            var nombre = k.kp_proc.p_comm
            let comm = withUnsafeBytes(of: &nombre) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            var buf = [CChar](repeating: 0, count: 4096), previo = previos[clave] ?? Previo(cpu: -1, hora: ahora)
            errno = 0
            let ruta = zombi ? nil : proc_pidpath(Int32(pid), &buf, 4096) > 0 ? String(cString: buf) : nil, sinArchivo = !zombi && ruta == nil && errno == ENOENT
            if ruta == nil, !zombi, previo.dePs == nil { falta = true }
            var u = rusage_info_v4(), cpu = previo.dePs?.cpu ?? 0, mb = previo.dePs?.mb ?? 0, huella = false, disco: (Double, Double)?
            if let x = previo.deTop { mb = x; huella = true }
            if !zombi, withUnsafeMutablePointer(to: &u, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(Int32(pid), RUSAGE_INFO_V4, $0) } }) == 0 {
                let total = Double(u.ri_user_time + u.ri_system_time) * relojMach
                if previo.cpu >= 0, ahora - previo.hora > 0.5 { cpu = max(0, (total - previo.cpu) / (ahora - previo.hora) * 100) }
                let d = Par(a: u.ri_diskio_bytesread, b: u.ri_diskio_byteswritten), s = ahora - previo.hora
                if let x = previo.disco, s > 0.5, d.a >= x.a, d.b >= x.b { disco = (Double(d.a - x.a) / s, Double(d.b - x.b) / s) }
                previo.cpu = total; previo.hora = ahora; previo.disco = d
                mb = Double(u.ri_phys_footprint) / 1_048_576; huella = true
            }
            let final = ruta ?? (zombi ? "<defunct>" : previo.dePs?.ruta ?? comm)
            var p = Proceso(pid: pid, ppid: Int(k.kp_eproc.e_ppid), usuario: usuarios(String(uid)), cpu: cpu > 0 ? max(0.01, (cpu * 10).rounded() / 10) : 0, mb: mb, tiempo: enMarchaDesde(inicio, ahora: ahora), ruta: final, huella: huella)
            p.zombi = zombi; p.lee = disco?.0; p.escribe = disco?.1
            if !zombi, uid == yo { p.inicio = inicio; p.uid = uid; p.parado = k.kp_proc.p_stat == CChar(SSTOP) }
            else if !zombi { p.uid = uid }
            if sinArchivo, !final.hasPrefix("/") || enCarpetaProtegida(final) || faltaArchivo(final) { p.firma = Firma(tipo: .noExiste) }
            nuevos[clave] = previo
            r.append(p)
        }
        previos = nuevos
        if conPs || falta || ahora - ultimoPs >= 60 {
            ultimoPs = ahora; vecesPs += 1
            let ps = Dictionary(interpretarPs(ejecutar("/bin/ps", ["-axo", "pid=,ppid=,user=,%cpu=,rss=,etime=,stat=,comm="]).salida, ruta: { _ in nil }).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            let porPid = Dictionary(t.map { (Int($0.kp_proc.p_pid), "\($0.kp_proc.p_pid)|\(UInt64($0.kp_proc.p_un.__p_starttime.tv_sec) * 1_000_000 + UInt64($0.kp_proc.p_un.__p_starttime.tv_usec))") }, uniquingKeysWith: { a, _ in a })
            for i in r.indices where !r[i].zombi {
                guard let x = ps[r[i].pid], let clave = porPid[r[i].pid] else { continue }
                previos[clave]?.dePs = (x.cpu, x.mb, x.ruta)
                let conRuta = r[i].ruta.hasPrefix("/") ? r[i].ruta : x.ruta
                var y = Proceso(pid: r[i].pid, ppid: r[i].ppid, usuario: r[i].usuario, cpu: r[i].huella && previos[clave]!.cpu >= 0 && r[i].cpu > 0 ? r[i].cpu : x.cpu, mb: r[i].huella ? r[i].mb : x.mb, tiempo: r[i].tiempo, ruta: conRuta, huella: r[i].huella)
                y.inicio = r[i].inicio; y.uid = r[i].uid; y.parado = r[i].parado; y.lee = r[i].lee; y.escribe = r[i].escribe; y.firma = r[i].firma
                r[i] = y
            }
        }
        // ps solo da la memoria residente, que en WindowServer puede ser diez veces menos que la de verdad. top da la misma que Monitor de Actividad, pero cuesta más: cada minuto y solo si se está viendo.
        if conMemoria, ahora - ultimoTop >= 60 {
            ultimoTop = ahora
            let x = interpretarTop(ejecutar("/usr/bin/top", ["-l", "1", "-stats", "pid,mem"]).salida)
            if !x.isEmpty {
                let porPid = Dictionary(t.map { (Int($0.kp_proc.p_pid), "\($0.kp_proc.p_pid)|\(UInt64($0.kp_proc.p_un.__p_starttime.tv_sec) * 1_000_000 + UInt64($0.kp_proc.p_un.__p_starttime.tv_usec))") }, uniquingKeysWith: { a, _ in a })
                for i in r.indices where !r[i].zombi && r[i].uid != yo {
                    guard let mb = x[r[i].pid], let clave = porPid[r[i].pid] else { continue }
                    previos[clave]?.deTop = mb; r[i].mb = mb; r[i].huella = true
                }
            }
        } else if !conMemoria, ahora - ultimoTop >= 120 { for k in previos.keys where previos[k]?.deTop != nil { previos[k]?.deTop = nil } }  // sin renovar, ya no vale
        ponerPadres(&r)
        return r
    }
}

/// «605  1022M» por línea, tras la cabecera. Los signos + y - dicen si cambió.
func interpretarTop(_ s: String) -> [Int: Double] {
    var r: [Int: Double] = [:]
    for l in s.split(separator: "\n") {
        let t = l.split(separator: " ")
        guard t.count == 2, let pid = Int(t[0].filter(\.isNumber)), t[0].first?.isNumber == true else { continue }
        let v = t[1].filter { $0 != "+" && $0 != "-" }
        guard let u = v.last, let e = ["B": 1 / 1_048_576.0, "K": 1 / 1024.0, "M": 1, "G": 1024][u], let n = Double(v.dropLast()) else { continue }
        r[pid] = n * e
    }
    return r
}

// MARK: - Red

private let estadosTCP = ["CLOSED", "LISTEN", "SYN_SENT", "SYN_RCVD", "ESTABLISHED", "CLOSE_WAIT", "FIN_WAIT_1", "CLOSING", "LAST_ACK", "FIN_WAIT_2", "TIME_WAIT"]

private func textoIP(_ a: in_sockinfo.__Unnamed_union_insi_faddr, _ v4: Bool) -> String {
    var b = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    if v4 {
        var x = a.ina_46.i46a_addr4
        return x.s_addr == 0 ? "*" : inet_ntop(AF_INET, &x, &b, socklen_t(b.count)).map { String(cString: $0) } ?? ""
    }
    var x = a.ina_6
    // El kernel mete el número de interfaz dentro de las direcciones locales: no es parte de la dirección.
    withUnsafeMutableBytes(of: &x) { p in if p[0] == 0xFE, p[1] & 0xC0 == 0x80 { p[2] = 0; p[3] = 0 } }
    let s = inet_ntop(AF_INET6, &x, &b, socklen_t(b.count)).map { String(cString: $0) } ?? ""
    return s == "::" ? "*" : s
}

/// Los sockets TCP y UDP de tus procesos, igual que lsof sin administrador.
func leerSockets(_ ps: [Proceso]) -> [Socket] {
    var r: [Socket] = [], fds = [proc_fdinfo](repeating: proc_fdinfo(), count: 512)
    let paso = Int32(MemoryLayout<proc_fdinfo>.stride), yo = getuid()
    for p in ps where !p.zombi && p.uid == yo {
        var n = proc_pidinfo(Int32(p.pid), PROC_PIDLISTFDS, 0, &fds, Int32(fds.count) * paso)
        while n >= Int32(fds.count) * paso, fds.count < 65536 {
            fds = [proc_fdinfo](repeating: proc_fdinfo(), count: fds.count * 2)
            n = proc_pidinfo(Int32(p.pid), PROC_PIDLISTFDS, 0, &fds, Int32(fds.count) * paso)
        }
        guard n > 0 else { continue }
        for f in fds.prefix(Int(n / paso)) where f.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var s = socket_fdinfo()
            let t = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(Int32(p.pid), f.proc_fd, PROC_PIDFDSOCKETINFO, &s, t) == t else { continue }
            let tcp = s.psi.soi_kind == Int32(SOCKINFO_TCP)
            guard tcp || (s.psi.soi_kind == Int32(SOCKINFO_IN) && s.psi.soi_protocol == IPPROTO_UDP) else { continue }
            let i = tcp ? s.psi.soi_proto.pri_tcp.tcpsi_ini : s.psi.soi_proto.pri_in, v4 = i.insi_vflag & UInt8(INI_IPV4) != 0
            let pl = Int(UInt16(truncatingIfNeeded: i.insi_lport).byteSwapped), pr = Int(UInt16(truncatingIfNeeded: i.insi_fport).byteSwapped)
            guard pl > 0 || pr > 0 else { continue }
            let l = unsafeBitCast(i.insi_laddr, to: in_sockinfo.__Unnamed_union_insi_faddr.self)
            var x = Socket(pid: p.pid, nombre: p.nombre, usuario: p.usuario, proto: tcp ? "TCP" : "UDP", ipLocal: textoIP(l, v4), puertoLocal: pl == 0 ? "*" : String(pl))
            if pr > 0 { x.ipRemota = textoIP(i.insi_faddr, v4); x.puertoRemoto = String(pr) }
            if tcp, estadosTCP.indices.contains(Int(s.psi.soi_proto.pri_tcp.tcpsi_state)) { x.estado = estadosTCP[Int(s.psi.soi_proto.pri_tcp.tcpsi_state)] }
            r.append(x)
        }
    }
    return r
}

/// Compara la lectura directa con ps y lsof varias veces. Solo cantidades. Uso: monitor --comparar
func comparar() -> Bool {
    let lector = LectorProcesos()
    _ = try? lector.leer()
    var perdidos = 0, vistos = 0, extra = 0, faltan = 0, total = 0, distintos: [String: Int] = [:], tn = 0.0, tl = 0.0
    func clave(_ s: Socket) -> String {
        func ip(_ x: String) -> String { var r = x.split(separator: "%").first.map(String.init) ?? ""; if r.lowercased().hasPrefix("fe80:") { r = "fe80:" + (r.components(separatedBy: "::").last ?? "") }; return r }
        return [String(s.pid), s.proto, ip(s.ipLocal), s.puertoLocal, ip(s.ipRemota), s.puertoRemoto].joined(separator: "|")
    }
    for _ in 0..<12 {
        guard let p1 = try? lector.leer() else { return false }
        var t = Date()
        let a = leerSockets(p1); tn += Date().timeIntervalSince(t); t = Date()
        let l = interpretarLsof(ejecutar("/usr/sbin/lsof", ["+c", "0", "-w", "-nP", "-iTCP", "-iUDP", "-F", "pcLftPnT"]).salida).filter { Int($0.puertoLocal) ?? 0 > 0 || !$0.ipRemota.isEmpty }; tl += Date().timeIntervalSince(t)
        let ps = (try? leerProcesos()) ?? []
        guard let p2 = try? lector.leer() else { return false }
        let b = leerSockets(p2), nat = Set((a + b).map(clave)), ls = Set(l.map(clave)), enAmbas = Set(a.map(clave)).intersection(b.map(clave))
        vistos += ls.count; perdidos += ls.subtracting(nat).count; extra += enAmbas.subtracting(ls).count
        let d = Dictionary((p1 + p2).map { ($0.pid, $0) }, uniquingKeysWith: { _, b in b })
        for x in ps where x.ruta != "/bin/ps" {
            total += 1
            guard let y = d[x.pid] else { faltan += 1; continue }
            if x.ruta != y.ruta, !x.zombi { distintos["ruta", default: 0] += 1 }
            if x.usuario != y.usuario { distintos["usuario", default: 0] += 1 }
            if x.ppid != y.ppid { distintos["padre", default: 0] += 1 }
            if x.mio != y.mio || (x.mio && x.inicio != y.inicio) { distintos["dueño o inicio", default: 0] += 1 }
            if x.zombi != y.zombi { distintos["terminado", default: 0] += 1 }
            if x.firma.tipo != y.firma.tipo { distintos["archivo", default: 0] += 1 }
        }
        usleep(700_000)
    }
    print("sockets: lsof vio \(vistos), la lectura directa no vio \(perdidos) y vio \(extra) más. Tiempo: \(Int(tn / 12 * 1000)) ms frente a \(Int(tl / 12 * 1000)) ms")
    print("procesos: ps vio \(total), faltan \(faltan), con datos distintos: \(distintos)")
    return perdidos == 0 && faltan == 0
}
