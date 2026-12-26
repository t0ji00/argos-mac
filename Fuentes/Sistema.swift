import Darwin
import Foundation
import Security

struct Fallo: Error, LocalizedError {
    let mensaje: String
    init(_ m: String) { mensaje = m }
    var errorDescription: String? { mensaje }
}

/// Ejecuta una herramienta de macOS por su ruta completa y sin intérprete de comandos.
func ejecutar(_ ruta: String, _ args: [String], limite: Double = 20) -> (codigo: Int32, salida: String) {
    let p = Process(), tubo = Pipe()
    p.executableURL = URL(fileURLWithPath: ruta)
    p.arguments = args
    p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LC_ALL": "en_US.UTF-8"]
    p.standardOutput = tubo
    p.standardError = tubo
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let corte = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + limite, execute: corte)
    let datos = tubo.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    corte.cancel()
    return (p.terminationReason == .exit ? p.terminationStatus : -1, String(decoding: datos, as: UTF8.self))
}

// MARK: - Procesos

/// Ruta real según el kernel. `ps` enseña argv[0], que un programa puede falsear.
func rutaDePid(_ pid: Int) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(Int32(pid), &buf, 4096) > 0 ? String(cString: buf) : nil
}

func interpretarPs(_ texto: String, ruta: (Int) -> String?) -> [Proceso] {
    texto.split(separator: "\n").compactMap { linea in
        let t = linea.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true).map(String.init)
        guard t.count >= 7, let pid = Int(t[0]), let ppid = Int(t[1]),
              let cpu = Double(t[3].replacingOccurrences(of: ",", with: ".")), let rss = Double(t[4]) else { return nil }
        let comando = t.count > 7 ? t[7].trimmingCharacters(in: .whitespaces) : "", zombi = t[6].hasPrefix("Z")
        guard zombi || !comando.isEmpty else { return nil }
        return Proceso(pid: pid, ppid: ppid, usuario: t[2], cpu: cpu, mb: rss / 1024, tiempo: t[5], ruta: zombi ? "" : ruta(pid) ?? comando, zombi: zombi)
    }
}

/// Quién abrió cada proceso terminado. Si ya no está, queda en blanco.
func ponerPadres(_ p: inout [Proceso]) {
    guard p.contains(where: \.zombi) else { return }
    let nombres = Dictionary(p.filter { !$0.zombi }.map { ($0.pid, $0.nombre) }, uniquingKeysWith: { a, _ in a })
    for i in p.indices where p[i].zombi { p[i].padre = nombres[p[i].ppid] ?? "" }
}

func leerProcesos() throws -> [Proceso] {
    let r = ejecutar("/bin/ps", ["-axo", "pid=,ppid=,user=,%cpu=,rss=,etime=,stat=,comm="])
    guard r.codigo == 0 else { throw Fallo("ps no respondió") }
    var res = interpretarPs(r.salida, ruta: rutaDePid)
    ponerPadres(&res)
    for i in res.indices where !res[i].zombi {
        if let h = huellaDePid(res[i].pid) { res[i].mb = h; res[i].huella = true }
        if let k = datosDeKernel(res[i].pid) { res[i].inicio = k.inicio; res[i].uid = k.uid; res[i].parado = k.parado }
        if ejecutableBorrado(res[i].pid, res[i].ruta) { res[i].firma = Firma(tipo: .noExiste) }
    }
    return res
}

// MARK: - Firmas

private let rutasApple = ["/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/usr/lib/", "/bin/", "/sbin/"]

/// Carpetas que macOS no deja leer sin preguntar: Documentos, Escritorio, Descargas, iCloud y discos externos o de red.
private let miCasa = NSHomeDirectory()
/// Solo con abrirlas, macOS enseña un aviso, y hasta que alguien lo responde pueden quedarse esperando también otros programas.
/// Por eso la vigilancia nunca las toca. Sigue los enlaces paso a paso para no entrar en ellas a través de uno.
func enCarpetaProtegida(_ ruta: String, casa: String = miCasa) -> Bool {
    if textoProtegido(ruta, casa) { return true }
    guard ruta.hasPrefix("/"), !carpetasDelSistema.contains(where: { ruta.lowercased().hasPrefix($0) }) else { return false }
    var hecho = "", quedan = ruta.split(separator: "/").map(String.init), saltos = 0
    while !quedan.isEmpty {
        let x = quedan.removeFirst()
        if x == "." { continue }
        if x == ".." { hecho = (hecho as NSString).deletingLastPathComponent; if hecho == "/" { hecho = "" }; continue }
        let aqui = hecho + "/" + x
        if textoProtegido(aqui + "/", casa) { return true }
        guard let s = datosDeArchivo(aqui) else { return false }
        guard s.st_mode & S_IFMT == S_IFLNK else { hecho = aqui; continue }
        var b = [CChar](repeating: 0, count: 1025)
        saltos += 1
        guard saltos < 32, readlink(aqui, &b, 1024) > 0 else { return true }
        let destino = String(cString: b)
        if destino.hasPrefix("/") { hecho = "" }
        quedan = destino.split(separator: "/").map(String.init) + quedan
    }
    return false
}
let firmaProtegida = Firma(tipo: .desconocida, autor: "En una carpeta que macOS protege")
private func textoProtegido(_ ruta: String, _ casa: String) -> Bool {
    let r = ruta.lowercased()
    return ["/documents/", "/desktop/", "/downloads/", "/library/mobile documents/", "/library/cloudstorage/"].contains { r.hasPrefix(casa.lowercased() + $0) }
        || r.hasPrefix("/volumes/")
}

/// Comprueba la cadena de certificados, no solo el nombre que declara el programa.
func leerFirma(_ ruta: String) -> Firma { ruta.hasPrefix("/") && enCarpetaProtegida(ruta) ? firmaProtegida : leerFirmaDirecta(ruta) }
/// Lee también en carpetas protegidas: solo cuando la persona ha elegido ese archivo.
func leerFirmaDirecta(_ ruta: String) -> Firma {
    guard ruta.hasPrefix("/") else { return Firma(tipo: .desconocida) }
    if rutasApple.contains(where: { ruta.hasPrefix($0) }), !ruta.hasPrefix("/System/Volumes/"), !ruta.contains("/../") {
        return Firma(tipo: .apple, autor: "Volumen de sistema")
    }
    if faltaArchivo(ruta) { return Firma(tipo: .noExiste) }
    guard FileManager.default.fileExists(atPath: ruta) else { return Firma(tipo: .desconocida, autor: "macOS no deja leer el archivo") }
    var codigo: SecStaticCode?
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: ruta) as CFURL, [], &codigo) == errSecSuccess, let c = codigo else {
        return Firma(tipo: .desconocida)
    }
    func cumple(_ regla: String?) -> OSStatus {
        var r: SecRequirement?
        if let regla { guard SecRequirementCreateWithString(regla as CFString, [], &r) == errSecSuccess else { return errSecParam } }
        return SecStaticCodeCheckValidity(c, SecCSFlags(rawValue: kSecCSDoNotValidateResources), r)
    }
    let base = cumple(nil)
    if base == errSecCSUnsigned { return Firma(tipo: .sinFirma) }
    if base != errSecSuccess {
        let m = SecCopyErrorMessageString(base, nil) as String? ?? "Error \(base)"
        // Falta de permiso o de lectura no es prueba de manipulación.
        let manipulada = [errSecCSSignatureFailed, errSecCSBadResource, errSecCSSignatureInvalid].contains(base)
        return Firma(tipo: manipulada ? .invalida : .desconocida, autor: m)
    }
    var info: CFDictionary?
    SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
    let certs = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
    let autor = certs.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? ""
    if cumple("anchor apple") == errSecSuccess { return Firma(tipo: .apple, autor: autor) }
    if cumple("anchor apple generic") == errSecSuccess {
        return Firma(tipo: .desarrollador, autor: autor.replacingOccurrences(of: "Developer ID Application: ", with: ""))
    }
    if let c = certs.first, huellaDeCert(c) == huellaPropia() { return Firma(tipo: .local, autor: firmadoPorTi) }
    return Firma(tipo: .local, autor: "Sin identidad de desarrollador")
}

// MARK: - Red

func partirDireccion(_ d: String) -> (String, String) {
    guard let i = d.lastIndex(of: ":") else { return (d, "") }
    return (String(d[..<i]).trimmingCharacters(in: CharacterSet(charactersIn: "[]")), String(d[d.index(after: i)...]))
}

/// lsof escribe los espacios y otros signos como \x20.
func decodificarLsof(_ s: String) -> String {
    let partes = s.components(separatedBy: "\\x")
    var bytes = Array(partes[0].utf8)
    for p in partes.dropFirst() {
        if let b = UInt8(p.prefix(2), radix: 16), p.count >= 2 {
            bytes.append(b)
            bytes += Array(p.dropFirst(2).utf8)
        } else {
            bytes += Array(("\\x" + p).utf8)
        }
    }
    return String(decoding: bytes, as: UTF8.self)
}

func interpretarLsof(_ texto: String) -> [Socket] {
    var res: [Socket] = [], pid = 0, nombre = "", usuario = "", actual: Socket?
    func cerrar() {
        if let a = actual, !a.puertoLocal.isEmpty { res.append(a) }
        actual = nil
    }
    for linea in texto.split(separator: "\n") {
        let v = String(linea.dropFirst())
        switch linea.first {
        case "p": cerrar(); pid = Int(v) ?? 0; nombre = ""; usuario = ""
        case "c": nombre = decodificarLsof(v)
        case "L": usuario = v
        case "f": cerrar(); actual = Socket(pid: pid, nombre: nombre, usuario: usuario)
        case "P": actual?.proto = v
        case "T": if v.hasPrefix("ST=") { actual?.estado = String(v.dropFirst(3)) }
        case "n":
            let lados = v.components(separatedBy: "->")
            let l = partirDireccion(lados[0])
            actual?.ipLocal = l.0
            actual?.puertoLocal = l.1
            if lados.count > 1 {
                let r = partirDireccion(lados[1])
                actual?.ipRemota = r.0
                actual?.puertoRemoto = r.1
            }
        default: break
        }
    }
    cerrar()
    return res
}

/// netstat también muestra lo de otros usuarios y del sistema, que lsof oculta si no eres administrador.
func interpretarNetstat(_ texto: String) -> [Socket] {
    var res: [Socket] = [], formatoAntiguo = false
    func partir(_ d: String) -> (String, String) {
        guard let i = d.lastIndex(of: ".") else { return (d, "") }
        return (String(d[..<i]), String(d[d.index(after: i)...]))
    }
    for linea in texto.split(separator: "\n") {
        if linea.hasPrefix("Proto") {
            formatoAntiguo = linea.split(separator: " ").contains("pid")
            continue
        }
        let t = linea.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: true).map(String.init)
        guard t.count >= 6, t[0].hasPrefix("tcp") else { continue }
        let l = partir(t[3]), r = partir(t[4])
        var s = Socket(ipLocal: l.0, puertoLocal: l.1, ipRemota: r.0 == "*" ? "" : r.0, puertoRemoto: r.1 == "*" ? "" : r.1, estado: t[5])
        let resto = t.count > 6 ? t[6] : ""
        if let m = resto.firstMatch(of: #/^\s*\d+\s+\d+\s+\d+\s+\d+\s+(.+?):(\d+)(\s|$)/#) {
            s.nombre = String(m.1)
            s.pid = Int(m.2) ?? 0
        } else if formatoAntiguo {
            let c = resto.split(separator: " ")
            if c.count > 2 { s.pid = Int(c[2]) ?? 0 }
        }
        res.append(s)
    }
    return res
}

func alcanceDe(_ ip: String) -> Alcance {
    var d = ip.split(separator: "%").first.map(String.init) ?? ""
    if d.isEmpty || d == "*" || d == "0.0.0.0" || d == "::" { return .todas }
    if d.lowercased().hasPrefix("::ffff:"), d.contains(".") { d = String(d.dropFirst(7)) }
    var a4 = in_addr()
    if inet_pton(AF_INET, d, &a4) == 1 {
        let n = UInt32(bigEndian: a4.s_addr), a = n >> 24, b = (n >> 16) & 255
        if a == 127 { return .local }
        if a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
            || (a == 100 && (64...127).contains(b)) || a >= 224 { return .red }
        return .internet
    }
    if d == "::1" { return .local }
    let x = d.lowercased()
    if x.hasPrefix("fe8") || x.hasPrefix("fe9") || x.hasPrefix("fea") || x.hasPrefix("feb")
        || (x.contains(":") && (x.hasPrefix("fc") || x.hasPrefix("fd") || x.hasPrefix("ff"))) { return .red }
    return .internet
}

let nombresPuertos: [Int: String] = [
    22: "Inicio de sesión remoto (SSH)", 23: "Telnet", 53: "DNS", 80: "Web", 88: "Kerberos", 123: "Hora (NTP)",
    137: "NetBIOS", 138: "NetBIOS", 443: "Web segura", 445: "Compartir archivos", 631: "Impresión", 993: "Correo IMAP",
    3283: "Apple Remote Desktop", 3306: "MySQL", 3389: "Escritorio remoto", 5000: "AirPlay o desarrollo",
    5223: "Notificaciones de Apple", 5353: "Descubrimiento local (Bonjour)", 5432: "PostgreSQL",
    5900: "Compartir pantalla", 6379: "Redis", 7000: "AirPlay", 7070: "AnyDesk", 27017: "MongoDB"]

func clasificarRed(lsof: [Socket], netstat: [Socket], procesos: [Proceso]) -> ([Conexion], [Puerto]) {
    func clave(_ s: Socket) -> String {
        let ip = s.ipRemota.split(separator: "%").first.map(String.init) ?? ""
        // Varios programas pueden escuchar en el mismo puerto UDP: ahí cuenta de quién es.
        return "\(s.proto)|\(s.proto == "UDP" ? String(s.pid) : "")|\(s.puertoLocal)|\(ip)|\(s.puertoRemoto)|\(s.estado == "LISTEN")"
    }
    let vistos = Set(lsof.map(clave))
    let todos = lsof + netstat.filter { !vistos.contains(clave($0)) }
    let escucha = Set(todos.filter { $0.estado == "LISTEN" }.map(\.puertoLocal))
    let porPid = Dictionary(procesos.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    let parejas = emparejar(todos), misIPs = Set(todos.map { ipLimpia($0.ipLocal) }).subtracting(["*", ""])
    func nombreDe(_ s: Socket) -> String { porPid[s.pid]?.nombre ?? (s.nombre.isEmpty ? "Sistema" : s.nombre) }
    var conexiones: [String: Conexion] = [:], puertos: [String: Puerto] = [:]
    for s in todos {
        let p = porPid[s.pid]
        let programa = nombreDe(s)
        let ruta = p?.ruta ?? "", local = Int(s.puertoLocal) ?? 0
        if !s.ipRemota.isEmpty {
            if s.estado == "CLOSED" || s.estado == "TIME_WAIT" { continue }
            let entrante = s.proto == "TCP" && escucha.contains(s.puertoLocal)
            let puerto = entrante ? local : Int(s.puertoRemoto) ?? 0
            let id = "\(s.pid)|\(s.proto)|\(s.puertoLocal)|\(s.ipRemota)|\(s.puertoRemoto)"
            // Conectarse a la propia dirección de red también es quedarse en el Mac.
            let alcance: Alcance = misIPs.contains(ipLimpia(s.ipRemota)) ? .local : alcanceDe(s.ipRemota)
            let otro = alcance == .local ? parejas[claveDePareja(s)].map { nombreDe($0) + ($0.pid > 0 ? " (PID \($0.pid))" : "") } ?? "" : ""
            conexiones[id] = Conexion(id: id, programa: programa, ruta: ruta, entrante: entrante, ip: s.ipRemota, puerto: puerto,
                                      servicio: nombresPuertos[puerto] ?? "", alcance: alcance, proto: s.proto, estado: s.estado, pid: s.pid, pareja: otro)
        } else if local > 0, s.estado == "LISTEN" || s.proto == "UDP" {
            let alcance = alcanceDe(s.ipLocal), id = "\(s.pid)|\(s.proto)|\(local)|\(alcance != .local)"
            puertos[id] = Puerto(id: id, puerto: local, servicio: nombresPuertos[local] ?? "", programa: programa, ruta: ruta,
                                 usuario: s.usuario.isEmpty ? p?.usuario ?? "" : s.usuario, proto: s.proto, alcance: alcance, pid: s.pid)
        }
    }
    return (Array(conexiones.values), Array(puertos.values))
}

private func ipLimpia(_ ip: String) -> String {
    let s = (ip.split(separator: "%").first.map(String.init) ?? "").lowercased()
    return s.hasPrefix("::ffff:") && s.contains(".") ? String(s.dropFirst(7)) : s
}

/// Los dos extremos de una conexión dentro del Mac tienen las mismas direcciones y puertos, cruzados.
func emparejar(_ sockets: [Socket]) -> [String: Socket] {
    var r: [String: Socket] = [:]
    for s in sockets where !s.ipRemota.isEmpty { r[[s.proto, ipLimpia(s.ipRemota), s.puertoRemoto, ipLimpia(s.ipLocal), s.puertoLocal].joined(separator: "|")] = s }
    return r
}
func claveDePareja(_ s: Socket) -> String { [s.proto, ipLimpia(s.ipLocal), s.puertoLocal, ipLimpia(s.ipRemota), s.puertoRemoto].joined(separator: "|") }

/// macOS 27 entrega a los programas corrientes una lista TCP vacía, sin dar error. Si además nettop no responde, solo queda lo
/// de tus procesos.
func esRedParcial(lsof: [Socket], netstat: [Socket]) -> Bool {
    netstat.isEmpty && lsof.contains { $0.proto == "TCP" }
}

/// `conNetstat`: cuando macOS lo entrega vacío no compensa repetirlo en cada revisión; se vuelve a probar cada minuto.
func leerRed(_ procesos: [Proceso], conNetstat: Bool = true, sistema: [Socket]? = nil) throws -> (conexiones: [Conexion], puertos: [Puerto], parcial: Bool) {
    var sl = leerSockets(procesos), codigo: Int32 = 0
    if sl.isEmpty {  // no debería pasar: lsof hace de reserva
        let l = ejecutar("/usr/sbin/lsof", ["+c", "0", "-w", "-nP", "-iTCP", "-iUDP", "-F", "pcLftPnT"])
        codigo = l.codigo; sl = interpretarLsof(l.salida)
    }
    let n = conNetstat ? ejecutar("/usr/sbin/netstat", ["-anvW", "-p", "tcp"]) : (codigo: 0, salida: "")
    // lsof devuelve 1 si no encuentra nada, así que solo es un fallo si netstat tampoco responde.
    guard codigo == 0 || n.codigo == 0 else { throw Fallo("ni lsof ni netstat respondieron") }
    var sn = n.codigo == 0 ? interpretarNetstat(n.salida) : []
    if sn.isEmpty, let sistema { let vivos = Set(procesos.map(\.pid)); sn = sistema.filter { vivos.contains($0.pid) } }
    let (c, p) = clasificarRed(lsof: sl, netstat: sn, procesos: procesos)
    return (c, p, sistema == nil && esRedParcial(lsof: sl, netstat: sn))
}

func resolverNombre(_ ip: String) -> String {
    var pistas = addrinfo(), res: UnsafeMutablePointer<addrinfo>?
    pistas.ai_flags = AI_NUMERICHOST
    guard getaddrinfo(ip, nil, &pistas, &res) == 0, let r = res else { return "" }
    defer { freeaddrinfo(res) }
    var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let ok = getnameinfo(r.pointee.ai_addr, r.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NAMEREQD)
    return ok == 0 ? String(cString: buf) : ""
}

// MARK: - Inicio automático y protecciones

private let interpretes: Set<String> = ["sh", "bash", "zsh", "python", "python3", "perl", "ruby", "osascript", "curl", "node", "env"]

func interpretarAgente(_ datos: Data, archivo: String, tipo: String) -> ItemInicio {
    let base = ((archivo as NSString).lastPathComponent as NSString).deletingPathExtension
    guard let d = (try? PropertyListSerialization.propertyList(from: datos, format: nil)) as? [String: Any] else {
        return ItemInicio(archivo: archivo, tipo: tipo, etiqueta: base, programa: "", orden: "No se pudo leer", interprete: false)
    }
    let args = d["ProgramArguments"] as? [String] ?? []
    let programa = d["Program"] as? String ?? args.first ?? ""
    let orden = args.isEmpty ? programa : args.joined(separator: " ")
    return ItemInicio(archivo: archivo, tipo: tipo, etiqueta: d["Label"] as? String ?? base, programa: programa,
                      orden: String(orden.prefix(400)), interprete: interpretes.contains((programa as NSString).lastPathComponent))
}

func leerInicio(tareas: [ItemInicio]? = nil, activos: Set<String> = []) -> [ItemInicio] {
    var res: [ItemInicio] = []
    for (carpeta, tipo) in [(NSHomeDirectory() + "/Library/LaunchAgents", "Tu usuario"), ("/Library/LaunchAgents", "Todos los usuarios"),
                            ("/Library/LaunchDaemons", "Sistema (administrador)")] {
        let archivos = (try? FileManager.default.contentsOfDirectory(atPath: carpeta)) ?? []
        for a in archivos.sorted() where a.hasSuffix(".plist") {
            let ruta = carpeta + "/" + a
            var i = interpretarAgente((enCarpetaProtegida(ruta) ? nil : try? Data(contentsOf: URL(fileURLWithPath: ruta))) ?? Data(), archivo: ruta, tipo: tipo)
            i.desde = nacidoEl(ruta)
            if carpeta.hasSuffix("LaunchAgents") { i.estado = activos.contains(i.etiqueta) ? "Activo ahora" : "No está activo ahora" }
            res.append(i)
        }
    }
    var mas = leerInicioDeApps(activos: activos)
    for k in mas.indices { mas[k].desde = nacidoEl(mas[k].archivo) }
    return res + (tareas ?? leerCrontab()) + mas + leerExtensionesSistema()
}

/// Fecha, tamaño e inodo de cada archivo: si no cambian, no hace falta volver a leerlos.
func sello(_ rutas: [String]) -> String { rutas.map { r in datosDeArchivo(r).map(selloDeArchivo) ?? "-" }.joined(separator: ",") }
func selloDeInicio() -> String {
    sello(carpetasDeApps + [archivoExtensiones]) + sello([NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"].flatMap { c in [c] + ((try? FileManager.default.contentsOfDirectory(atPath: c)) ?? []).sorted().map { c + "/" + $0 } })
}

func leerCrontab() -> [ItemInicio] {
    var res: [ItemInicio] = []
    let cron = ejecutar("/usr/bin/crontab", ["-l"])
    if cron.codigo == 0 {
        for l in cron.salida.split(separator: "\n") where !l.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            res.append(ItemInicio(archivo: "crontab", tipo: "Tarea programada", etiqueta: String(l.prefix(80)), programa: "",
                                  orden: String(l.prefix(400)), interprete: true))
        }
    }
    return res
}

func leerProtecciones() -> [Proteccion] {
    func ver(_ ruta: String, _ args: [String], si: [String], no: [String]) -> Bool? {
        let t = ejecutar(ruta, args).salida.lowercased()
        if si.contains(where: t.contains) { return true }
        return no.contains(where: t.contains) ? false : nil
    }
    return [
        Proteccion(id: "filevault", nombre: "Cifrado del disco (FileVault)", nivel: .media,
                   activo: ver("/usr/bin/fdesetup", ["status"], si: ["filevault is on"], no: ["filevault is off"]),
                   consejo: "Si pierdes el Mac, alguien podría leer tus archivos. Actívalo en Ajustes del Sistema > Privacidad y seguridad."),
        Proteccion(id: "firewall", nombre: "Cortafuegos", nivel: .media,
                   activo: ver("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"],
                               si: ["state = 1", "state = 2", "firewall is enabled"], no: ["state = 0", "firewall is disabled"]),
                   consejo: "Otros equipos de tu red pueden intentar conectarse. Actívalo en Ajustes del Sistema > Red > Firewall."),
        Proteccion(id: "gatekeeper", nombre: "Control de apps (Gatekeeper)", nivel: .alta,
                   activo: ver("/usr/sbin/spctl", ["--status"], si: ["assessments enabled"], no: ["assessments disabled"]),
                   consejo: "Se pueden abrir apps sin verificar. Revísalo en Ajustes del Sistema > Privacidad y seguridad."),
        Proteccion(id: "sip", nombre: "Integridad del sistema (SIP)", nivel: .alta,
                   activo: ver("/usr/bin/csrutil", ["status"], si: ["status: enabled"], no: ["status: disabled"]),
                   consejo: "El malware podría modificar el sistema. Se activa desde el modo de recuperación con csrutil enable."),
    ]
}
