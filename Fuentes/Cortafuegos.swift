import Darwin
import Foundation

// Reglas del cortafuegos. Leer no necesita contraseña, salvo las reglas activas de pf. Cambiar algo pide siempre la contraseña, en el aviso de macOS.
// La app solo escribe en un grupo de reglas suyo, dentro de los que macOS ya carga. No edita /etc/pf.conf ni las reglas de otros.

let grupoPf = "com.apple/local.monitor-seguridad"
let archivoPf = "/etc/pf.anchors/local.monitor-seguridad", servicioPf = "local.monitor-seguridad.cortafuegos"
var plistPf: String { "/Library/LaunchDaemons/\(servicioPf).plist" }
let herramientaFw = "/usr/libexec/ApplicationFirewall/socketfilterfw"

struct ReglaPf: Codable, Equatable, Identifiable {
    enum Sentido: String, Codable, CaseIterable, Identifiable { case entra = "Entrada", sale = "Salida", ambos = "Entrada y salida"; var id: String { rawValue } }
    enum Proto: String, Codable, CaseIterable, Identifiable { case tcp = "TCP", udp = "UDP", ambos = "TCP y UDP"; var id: String { rawValue } }
    var id = UUID()
    var sentido = Sentido.ambos, proto = Proto.ambos
    var direccion = "", puerto = ""   // vacío: cualquiera
    var activa = true, creada = Date()
    var etiqueta: String { "monitor-" + id.uuidString.prefix(8).lowercased() }
}
struct ReglaApp: Codable, Equatable, Identifiable {
    enum Antes: String, Codable { case nada, permitir, bloquear }
    var id: String { ruta }
    let ruta: String, bloquear: Bool, antes: Antes
}

// MARK: - Validar

struct RangoIP: Equatable {
    let v6: Bool, bytes: [UInt8], prefijo: Int
    /// Solo acepta una dirección IP, con prefijo o sin él. Nunca un nombre ni texto libre.
    init?(_ s: String) {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 1 || p.count == 2, p[0].count < 46 else { return nil }
        var a4 = in_addr(), a6 = in6_addr(), b: [UInt8]
        if inet_pton(AF_INET, p[0], &a4) == 1 { v6 = false; b = withUnsafeBytes(of: &a4) { Array($0) } }
        else if inet_pton(AF_INET6, p[0], &a6) == 1 { v6 = true; b = withUnsafeBytes(of: &a6) { Array($0) } }
        else { return nil }
        let tope = b.count * 8
        guard p.count == 1 || (!p[1].isEmpty && p[1].count <= 3 && p[1].utf8.allSatisfy { (48...57).contains($0) }), let n = p.count == 2 ? Int(p[1]) : tope, n <= tope else { return nil }
        for i in b.indices { let q = max(0, min(8, n - i * 8)); b[i] &= q == 0 ? 0 : UInt8(truncatingIfNeeded: 0xFF << (8 - q)) }
        bytes = b; prefijo = n
    }
    var texto: String {
        var t = [CChar](repeating: 0, count: 64), b = bytes
        _ = inet_ntop(v6 ? AF_INET6 : AF_INET, &b, &t, 64)
        return String(cString: t) + (prefijo == bytes.count * 8 ? "" : "/\(prefijo)")
    }
    func toca(_ o: RangoIP) -> Bool {
        guard v6 == o.v6 else { return false }
        let n = min(prefijo, o.prefijo)
        func bit(_ b: [UInt8], _ i: Int) -> Bool { b[i / 8] & (UInt8(128) >> UInt8(i % 8)) != 0 }
        return (0..<n).allSatisfy { bit(bytes, $0) == bit(o.bytes, $0) }
    }
}

/// «443» o «8000:8010». Devuelve el texto limpio.
func puertoPf(_ s: String) -> String? {
    let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: ":").split(separator: ":", omittingEmptySubsequences: false)
    guard p.count == 1 || p.count == 2, p.allSatisfy({ !$0.isEmpty && $0.count <= 5 && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
    let n = p.compactMap { Int($0) }
    guard n.allSatisfy({ (1...65535).contains($0) }), n.count == 1 || n[0] < n[1] else { return nil }
    return n.map(String.init).joined(separator: ":")
}

/// Con qué está conectado este Mac ahora, para no cortarlo sin querer.
struct EntornoRed: Equatable { var router: [String] = [], dns: [String] = [], locales: [String] = [] }

func revisarRegla(_ r: ReglaPf, _ e: EntornoRed) -> Result<(regla: ReglaPf, avisos: [String]), Fallo> {
    var x = r, avisos: [String] = []
    x.direccion = r.direccion.trimmingCharacters(in: .whitespaces); x.puerto = r.puerto.trimmingCharacters(in: .whitespaces)
    if x.direccion.isEmpty, x.puerto.isEmpty { return .failure(Fallo("Escribe una dirección o un puerto. Sin ninguno, la regla lo bloquearía todo.")) }
    if !x.puerto.isEmpty {
        guard let p = puertoPf(x.puerto) else { return .failure(Fallo("El puerto debe ser un número del 1 al 65535, o un intervalo como 8000:8010.")) }
        let n = p.split(separator: ":").compactMap { Int($0) }
        if x.direccion.isEmpty, n.count == 2, n[1] - n[0] > 20000 { return .failure(Fallo("Ese intervalo abarca demasiados puertos y dejaría sin red a casi todo.")) }
        x.puerto = p
        if x.direccion.isEmpty {
            let toca = [53: "resolver nombres de internet", 80: "páginas web", 443: "casi todas las páginas y apps", 67: "obtener dirección en la red", 68: "obtener dirección en la red"].filter { k, _ in n[0] <= k && k <= (n.last ?? 0) }
            if x.sentido != .entra || toca[67] != nil || toca[68] != nil { for (k, v) in toca.sorted(by: { $0.key < $1.key }) { avisos.append("El puerto \(k) se usa para \(v).") } }
        }
    }
    if !x.direccion.isEmpty {
        // El nombre de la interfaz (fe80::1%en0) no forma parte de la dirección.
        guard let red = RangoIP(x.direccion.replacingOccurrences(of: #"%[a-z0-9]+$"#, with: "", options: .regularExpression)) else { return .failure(Fallo("Escribe una dirección IP, como 203.0.113.5, o un rango, como 203.0.113.0/24. No se admiten nombres.")) }
        if RangoIP(red.v6 ? "::1" : "127.0.0.0/8").map(red.toca) == true { return .failure(Fallo("Esa dirección es este mismo Mac. Bloquearla haría fallar muchos programas.")) }
        if red.prefijo < (red.v6 ? 16 : 8) || red.bytes.allSatisfy({ $0 == 0 }) { return .failure(Fallo("Ese rango es demasiado grande: abarca buena parte de internet.")) }
        if red.v6, red.bytes.prefix(10).allSatisfy({ $0 == 0 }), red.bytes[10] == 0xFF { return .failure(Fallo("Escribe esa dirección en su forma IPv4.")) }
        x.direccion = red.texto
        if e.router.compactMap(RangoIP.init).contains(where: red.toca) { avisos.append("Incluye tu router: te quedarías sin internet.") }
        if e.dns.compactMap(RangoIP.init).contains(where: red.toca) { avisos.append("Incluye el servidor DNS que usas: dejarían de abrirse casi todas las páginas.") }
        let propias = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "224.0.0.0/4", "fe80::/10", "fc00::/7", "ff00::/8"] + e.locales
        if propias.compactMap(RangoIP.init).contains(where: red.toca) { avisos.append("Es de tu red local: pueden fallar impresoras, AirPlay u otros equipos de casa.") }
    }
    return .success((x, avisos))
}

/// Se construye solo con valores ya comprobados. Los que no pasan la comprobación no dan texto.
func textoPf(_ r: ReglaPf) -> [String] {
    guard case .success(let v) = revisarRegla(r, EntornoRed()) else { return [] }
    let x = v.regla, red = x.direccion.isEmpty ? nil : RangoIP(x.direccion), familia = red.map { $0.v6 ? " inet6" : " inet" } ?? ""
    // Sin puerto, una regla de dirección corta todo, también lo que no es TCP ni UDP.
    let proto = x.puerto.isEmpty && x.proto == .ambos ? "" : x.proto == .ambos ? " proto { tcp udp }" : " proto \(x.proto == .tcp ? "tcp" : "udp")"
    let puerto = x.puerto.isEmpty ? "" : " port \(x.puerto)", d = red?.texto ?? "any"
    func linea(_ s: String, _ de: String, _ a: String) -> String { "block drop \(s) quick on ! lo0\(familia)\(proto) from \(de) to \(a)\(puerto) label \"\(x.etiqueta)\"" }
    return (x.sentido != .sale ? [linea("in", d, "any")] : []) + (x.sentido != .entra ? [linea("out", "any", d)] : [])
}

func enPalabras(_ r: ReglaPf) -> String {
    let que = r.puerto.isEmpty ? (r.proto == .ambos ? "todo" : "todo lo que use \(r.proto.rawValue)") : "\(r.proto.rawValue), \(r.puerto.contains(":") ? "puertos \(r.puerto.replacingOccurrences(of: ":", with: " a "))" : "puerto \(r.puerto)")"
    let quien = r.direccion.isEmpty ? "cualquier dirección" : r.direccion
    switch r.sentido {
    case .entra: return "Bloquea lo que llega a este Mac desde \(quien): \(que)."
    case .sale: return "Bloquea lo que sale de este Mac hacia \(quien): \(que)."
    case .ambos: return "Bloquea lo que llega desde \(quien) y lo que sale hacia allí: \(que)."
    }
}

// MARK: - Leer sin contraseña

struct EntradaFw: Equatable, Identifiable { var id: String { ruta }; let ruta: String, bloquea: Bool; var nombre: String { (ruta as NSString).lastPathComponent } }
struct FotoFw: Equatable {
    var activo: Bool?, bloqueaTodo: Bool?, sigiloso: Bool?, firmadas: Bool?, apps: [EntradaFw]?
    var configuracion: String?, grupoCargado: Bool?, otrosArchivos: [String] = []
    var leido: Date?
}

func interpretarApps(_ t: String) -> [EntradaFw]? {
    guard t.contains("Total number of apps") else { return nil }
    var r: [EntradaFw] = [], ruta: String?
    for l in t.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if let i = l.range(of: #"^[0-9]+ : "#, options: .regularExpression) { ruta = String(l[i.upperBound...]).trimmingCharacters(in: .whitespaces) }
        else if let x = ruta, l.hasPrefix("(") { r.append(EntradaFw(ruta: x, bloquea: l.lowercased().contains("block"))); ruta = nil }
    }
    return r
}
func interpretarFw(estado: String, sigilo: String, todo: String, firmadas: String, apps: String) -> FotoFw {
    func si(_ t: String, _ a: [String], _ b: [String]) -> Bool? { let x = t.lowercased(); return b.contains(where: x.contains) ? false : a.contains(where: x.contains) ? true : nil }
    var f = FotoFw()
    f.activo = si(estado, ["state = 1", "state = 2", "is enabled"], ["state = 0", "is disabled"])
    f.bloqueaTodo = si(todo, ["is blocking all", "state is set to block all", "block all enabled"], ["block all disabled", "disabled", "not blocking"])
    f.sigiloso = si(sigilo, ["mode is on", "mode enabled"], ["mode is off", "mode disabled"])
    f.firmadas = si(firmadas, ["enabled"], ["disabled"])
    f.apps = interpretarApps(apps)
    return f
}
/// Si la configuración de macOS carga los grupos «com.apple/*», entre los que está el de esta app.
func cargaGrupo(_ conf: String) -> Bool {
    conf.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).range(of: #"^anchor\s+"com\.apple/\*""#, options: .regularExpression) != nil }
}
func leerFw() -> FotoFw {
    func p(_ a: String) -> String { ejecutar(herramientaFw, [a], limite: 5).salida }
    var f = interpretarFw(estado: p("--getglobalstate"), sigilo: p("--getstealthmode"), todo: p("--getblockall"), firmadas: p("--getallowsigned"), apps: p("--listapps"))
    f.configuracion = FileManager.default.contents(atPath: "/etc/pf.conf").map { String(decoding: $0, as: UTF8.self) }
    f.grupoCargado = f.configuracion.map(cargaGrupo)
    f.otrosArchivos = ((try? FileManager.default.contentsOfDirectory(atPath: "/etc/pf.anchors")) ?? []).filter { $0 != "com.apple" && $0 != (archivoPf as NSString).lastPathComponent }.sorted()
    f.leido = Date()
    return f
}
func leerEntorno() -> EntornoRed {
    var e = EntornoRed()
    for fam in ["-inet", "-inet6"] {
        for l in ejecutar("/sbin/route", ["-n", "get", fam, "default"], limite: 5).salida.split(separator: "\n") where l.contains("gateway:") { e.router.append(String(l.split(separator: " ").last ?? "").components(separatedBy: "%")[0]) }
    }
    for l in ejecutar("/usr/sbin/scutil", ["--dns"], limite: 5).salida.split(separator: "\n") where l.contains("nameserver[") { e.dns.append(String(l.split(separator: " ").last ?? "").components(separatedBy: "%")[0]) }
    e.dns = Array(Set(e.dns)).sorted()
    var p: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&p) == 0 else { return e }
    defer { freeifaddrs(p) }
    var i = p
    while let x = i {
        i = x.pointee.ifa_next
        guard let a = x.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), let m = x.pointee.ifa_netmask, x.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        func n(_ s: UnsafeMutablePointer<sockaddr>) -> in_addr { s.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr } }
        var d = n(a), b = [CChar](repeating: 0, count: 16)
        if inet_ntop(AF_INET, &d, &b, 16) != nil, let r = RangoIP(String(cString: b) + "/\(n(m).s_addr.nonzeroBitCount)") { e.locales.append(r.texto) }
    }
    return e
}

// MARK: - Órdenes con contraseña

typealias AdminFw = (_ orden: String, _ motivo: String) -> (codigo: Int32, salida: String)
/// La contraseña la pide y la recibe macOS. La orden va como dato, no dentro del guion. Un permiso por acción: no queda ningún ayudante instalado.
let adminReal: AdminFw = { orden, motivo in
    ejecutar("/usr/bin/osascript", ["-e", "on run argv", "-e", guionAdmin, "-e", "end run", orden, motivo], limite: 300)
}
let guionAdmin = "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges without altering line endings"

/// Texto entre comillas simples para sh. Rechaza saltos de línea y caracteres de control.
func citar(_ s: String) -> String? {
    guard !s.isEmpty, !s.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || $0.value == 0x2028 || $0.value == 0x2029 }) else { return nil }
    return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
/// Una app o un programa que existe, con su ruta completa y sin enlaces.
func rutaParaFw(_ s: String) -> Result<String, Fallo> {
    guard s.hasPrefix("/"), citar(s) != nil else { return .failure(Fallo("Elige una app o un programa de este Mac.")) }
    guard !enCarpetaProtegida(s) else { return .failure(Fallo("Está en Documentos, Escritorio, Descargas o un disco externo. Muévela a Aplicaciones para poder ponerle una regla.")) }
    guard let p = realpath(s, nil) else { return .failure(Fallo("Esa app ya no está en el disco.")) }
    defer { free(p) }
    let r = String(cString: p)
    guard citar(r) != nil, let d = datosDeArchivo(r), (d.st_mode & S_IFMT == S_IFDIR && r.lowercased().hasSuffix(".app")) || (d.st_mode & S_IFMT == S_IFREG && access(r, X_OK) == 0) else { return .failure(Fallo("Eso no es una app ni un programa.")) }
    return .success(r)
}

private let leerGrupo = "echo '=== reglas'; /sbin/pfctl -a '\(grupoPf)' -s rules 2>/dev/null; echo '=== info'; /sbin/pfctl -s info 2>/dev/null | /usr/bin/head -n 1"

func ordenPf(_ reglas: [ReglaPf], mantener: Bool, encender: Bool, soltar: String? = nil, cortar: ReglaPf? = nil) -> String {
    let lineas = reglas.filter(\.activa).flatMap(textoPf)
    let datos = lineas.isEmpty ? "/usr/bin/printf ''" : "/usr/bin/printf '%s\\n' " + lineas.compactMap(citar).joined(separator: " ")
    var o = [lineas.isEmpty ? "/sbin/pfctl -q -a '\(grupoPf)' -F rules 2>&1 && echo '=== puestas'" : "\(datos) | /sbin/pfctl -q -a '\(grupoPf)' -f - 2>&1 && echo '=== puestas'"]
    if encender, !lineas.isEmpty { o.append("/sbin/pfctl -E 2>&1 | /usr/bin/grep Token") }
    if let s = soltar, !s.isEmpty, s.count < 24, s.utf8.allSatisfy({ (48...57).contains($0) }) { o.append("/sbin/pfctl -q -X \(s) 2>/dev/null") }
    // Las conexiones ya abiertas con esa dirección se cortan también.
    if let c = cortar, c.activa, let red = RangoIP(c.direccion) {
        let todo = red.v6 ? "::/0" : "0.0.0.0/0"
        if c.sentido != .entra { o.append("/sbin/pfctl -q -k \(todo) -k \(red.texto) 2>/dev/null") }
        if c.sentido != .sale { o.append("/sbin/pfctl -q -k \(red.texto) -k \(todo) 2>/dev/null") }
    }
    if mantener, !lineas.isEmpty {
        // Los dos archivos son de root y están en carpetas donde solo root escribe.
        o.append("{ \(datos) > '\(archivoPf)' && /usr/bin/printf '%s\\n' \(plistDeServicio.compactMap(citar).joined(separator: " ")) > '\(plistPf)' && /usr/sbin/chown root:wheel '\(archivoPf)' '\(plistPf)' && /bin/chmod 644 '\(archivoPf)' '\(plistPf)' && echo '=== guardadas'; }")
    } else {
        o.append("/bin/rm -f '\(plistPf)' '\(archivoPf)' && echo '=== sin guardar'")
    }
    return (o + [leerGrupo, "exit 0"]).joined(separator: "; ")
}
/// Al arrancar el Mac vuelve a poner las reglas y termina. No queda nada en marcha.
let plistDeServicio = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">",
    "<plist version=\"1.0\"><dict>", "<key>Label</key><string>\(servicioPf)</string>",
    "<key>ProgramArguments</key><array><string>/sbin/pfctl</string><string>-q</string><string>-E</string><string>-a</string><string>\(grupoPf)</string><string>-f</string><string>\(archivoPf)</string></array>",
    "<key>RunAtLoad</key><true/>", "</dict></plist>"]

func ordenApp(_ ruta: String, _ a: ReglaApp.Antes) -> String? {
    guard let r = citar(ruta) else { return nil }
    let f = "'\(herramientaFw)'"
    return a == .nada ? "\(f) --remove \(r)" : "\(f) --add \(r); \(f) \(a == .bloquear ? "--blockapp" : "--unblockapp") \(r)"
}
let ordenVer = "echo '=== info'; /sbin/pfctl -s info 2>/dev/null | /usr/bin/head -n 1; echo '=== principales'; /sbin/pfctl -s rules 2>/dev/null; echo '=== grupos'; /sbin/pfctl -a 'com.apple/*' -s rules 2>/dev/null; " + leerGrupo + "; exit 0"

func partes(_ t: String) -> [String: [String]] {
    var r: [String: [String]] = [:], k = ""
    for l in t.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n").map(String.init) {
        if l.hasPrefix("=== ") { k = String(l.dropFirst(4)); r[k] = [] } else { r[k, default: []].append(l) }
    }
    return r
}

// MARK: - Cambios

enum CambioFw: Codable, Equatable {
    case agregar(ReglaPf), cambiar(ReglaPf, por: ReglaPf), quitar([ReglaPf]), poner([ReglaPf])
    case mantener(Bool), reponer
    case app(String, ReglaApp.Antes), quitarTodo, verActivas
}
struct ReglasActivas: Equatable { var fecha = Date(), encendido: Bool?, macOS: [String] = [], otras: [String] = [], mias: [String] = [] }
struct GuardadoFw: Codable, Equatable {
    var reglas: [ReglaPf] = [], apps: [ReglaApp] = [], mantener = false
    var token: String?, arranque: Double?  // de qué arranque del Mac son: sin «mantener», al reiniciar se pierden
}
func arranqueDelMac() -> Double {
    var t = timeval(), n = MemoryLayout<timeval>.size
    return sysctlbyname("kern.boottime", &t, &n, nil, 0) == 0 ? Double(t.tv_sec) : 0
}

/// Guarda qué reglas son de esta app y las aplica. El ejecutor se cambia en las pruebas por uno simulado.
final class Cortafuegos {
    private let archivo: URL, admin: AdminFw, arranque: () -> Double, listar: () -> [EntradaFw]?, candado = NSLock()
    private var g = GuardadoFw()
    private(set) var activas: ReglasActivas?
    init(carpeta: URL, admin: @escaping AdminFw = adminReal, arranque: @escaping () -> Double = arranqueDelMac, listar: @escaping () -> [EntradaFw]? = { interpretarApps(ejecutar(herramientaFw, ["--listapps"], limite: 5).salida) }) {
        archivo = carpeta.appendingPathComponent("cortafuegos.json"); self.admin = admin; self.arranque = arranque; self.listar = listar
        if let d = try? Data(contentsOf: archivo), let x = try? JSONDecoder().decode(GuardadoFw.self, from: d) { g = x }
    }
    var guardado: GuardadoFw { candado.lock(); defer { candado.unlock() }; return g }
    /// kern.boottime se corrige con el reloj: se admite un margen.
    private func mismoArranque(_ x: GuardadoFw) -> Bool { x.arranque.map { abs($0 - arranque()) < 120 } ?? false }
    /// Falso si el Mac se reinició y las reglas no se mantenían.
    var siguenPuestas: Bool { let x = guardado; return x.mantener || mismoArranque(x) || !x.reglas.contains(where: \.activa) }
    private func guardar(_ x: GuardadoFw) {
        candado.lock(); g = x; candado.unlock()
        guard let d = try? JSONEncoder().encode(x) else { return }
        try? d.write(to: archivo, options: .atomic); chmod(archivo.path, 0o600)
    }

    /// Devuelve el resultado y cómo deshacerlo. Si se cancela la contraseña no hay nada que anotar.
    func aplicar(_ c: CambioFw) -> (r: Resultado, deshacer: CambioFw?, anotar: Bool) {
        let antes = guardado
        var x = antes, cortar: ReglaPf?, deshacer: CambioFw?
        func no(_ t: String) -> (r: Resultado, deshacer: CambioFw?, anotar: Bool) { (Resultado(ok: false, texto: t), nil, true) }
        func limpia(_ r: ReglaPf) -> ReglaPf? { if case .success(let v) = revisarRegla(r, EntornoRed()) { return v.regla }; return nil }
        var motivo = "Argos quiere cambiar sus reglas del cortafuegos."
        switch c {
        case .agregar(let r):
            guard let r = limpia(r) else { return no("Esa regla no es válida. No ha cambiado nada.") }
            if antes.reglas.contains(where: { textoSinEtiqueta($0) == textoSinEtiqueta(r) && $0.activa }) { return no("Ya tienes una regla igual.") }
            x.reglas.append(r); cortar = r; deshacer = .quitar([r])
        case .cambiar(let v, let n):
            guard let i = x.reglas.firstIndex(where: { $0.id == v.id }), n.id == v.id, let n = limpia(n) else { return no("Esa regla ya no está en la lista. No ha cambiado nada.") }
            deshacer = .cambiar(n, por: x.reglas[i]); x.reglas[i] = n; cortar = n
        case .quitar(let rs): let ids = Set(rs.map(\.id)); deshacer = .poner(x.reglas.filter { ids.contains($0.id) }); x.reglas.removeAll { ids.contains($0.id) }
        case .poner(let rs): let nuevas = rs.compactMap(limpia).filter { r in !x.reglas.contains { $0.id == r.id } }; x.reglas += nuevas; deshacer = .quitar(nuevas)
        case .mantener(let si): x.mantener = si; deshacer = .mantener(!si)
        case .reponer: break
        case .app(let ruta, let quiere): return aplicarApp(ruta, quiere, x)
        case .quitarTodo: deshacer = antes.reglas.isEmpty ? nil : .poner(antes.reglas); x.reglas = []; x.apps = []; x.mantener = false
        case .verActivas: motivo = "Argos quiere leer las reglas activas del cortafuegos. No cambia nada."
        }
        if c == .verActivas {
            let s = admin(ordenVer, motivo)
            if cancelado(s) { return (cancelada, nil, false) }
            let p = partes(s.salida)
            guard s.codigo == 0, let pr = p["principales"], !(pr.isEmpty && p["info"]?.isEmpty != false) else { return no("No se pudieron leer las reglas activas. \(resumir(s.salida))") }
            let mias = p["reglas"] ?? [], otras = (p["grupos"] ?? []).filter { !mias.contains($0) && !$0.contains("\"monitor-") }
            activas = ReglasActivas(encendido: encendido(p["info"]), macOS: pr.filter { $0.contains("com.apple") } + otras, otras: pr.filter { !$0.contains("com.apple") }, mias: mias)
            return (Resultado(ok: true, texto: "Reglas activas leídas."), nil, false)
        }
        let quedan = x.reglas.contains(where: \.activa), encender = quedan && !(mismoArranque(antes) && antes.token != nil)
        var orden = ordenPf(x.reglas, mantener: x.mantener, encender: encender, soltar: quedan || !mismoArranque(antes) ? nil : antes.token, cortar: cortar)
        if c == .quitarTodo { orden = (antes.apps.compactMap { ordenApp($0.ruta, $0.antes).map { "{ \($0); } >/dev/null 2>&1" } } + [orden]).joined(separator: "; ") }
        let s = admin(orden, motivo)
        if cancelado(s) { return (cancelada, nil, false) }
        let p = partes(s.salida)
        guard s.codigo == 0, p["puestas"] != nil else { return no("macOS no aceptó el cambio, así que siguen las reglas de antes. \(resumir(s.salida))") }
        // El estado que se enseña es el que se vuelve a leer, no el que se pidió.
        let leidas = p["reglas"] ?? [], esperadas = Set(x.reglas.filter(\.activa).map(\.etiqueta)), vistas = Set(esperadas.filter { e in leidas.contains { $0.contains("\"\(e)\"") } })
        if let t = s.salida.range(of: #"Token : ([0-9]+)"#, options: .regularExpression) { x.token = String(s.salida[t].dropFirst(8)) } else if !quedan { x.token = nil }
        x.arranque = quedan ? arranque() : nil
        activas = nil
        let guardadas = !x.mantener || !quedan || p["guardadas"] != nil
        if !guardadas { x.mantener = false }
        guardar(x)
        if vistas != esperadas || leidas.contains(where: { l in l.contains("\"monitor-") && !esperadas.contains { l.contains($0) } }) { return (Resultado(ok: false, texto: "El cambio se envió, pero al volver a leer las reglas no coinciden todas. Pulsa «Ver reglas activas» para comprobarlo."), deshacer, true) }
        if quedan, encendido(p["info"]) == false { return (Resultado(ok: false, texto: "Las reglas están guardadas, pero el filtro de macOS sigue apagado, así que todavía no bloquean nada."), deshacer, true) }
        if !guardadas { return (Resultado(ok: false, texto: "Las reglas están activas, pero no se pudieron guardar para después de reiniciar."), nil, true) }
        let cuantas = esperadas.isEmpty ? "No queda ninguna regla de esta app." : esperadas.count == 1 ? "Comprobado: hay 1 regla de esta app activa." : "Comprobado: hay \(esperadas.count) reglas de esta app activas."
        return (Resultado(ok: true, texto: "Hecho. \(cuantas)" + (quedan ? x.mantener ? " Se mantendrán al reiniciar." : " Duran hasta que reinicies el Mac." : "")), deshacer, true)
    }

    private func aplicarApp(_ s: String, _ quiere: ReglaApp.Antes, _ antes: GuardadoFw) -> (r: Resultado, deshacer: CambioFw?, anotar: Bool) {
        var ruta = s, x = antes
        if case .success(let r) = rutaParaFw(s) { ruta = r } else if quiere != .nada || !antes.apps.contains(where: { $0.ruta == s }) { return (Resultado(ok: false, texto: "Esa app ya no está o no se le puede poner una regla. No ha cambiado nada."), nil, true) }
        guard let lista = listar(), let o = ordenApp(ruta, quiere) else { return (Resultado(ok: false, texto: "No se pudo leer la lista actual, así que no se cambia nada."), nil, true) }
        func estado(_ l: [EntradaFw]) -> ReglaApp.Antes { l.first { $0.ruta == ruta }.map { $0.bloquea ? .bloquear : .permitir } ?? .nada }
        let habia = estado(lista), r = admin(o + "; exit 0", "Argos quiere cambiar una regla de entrada de \((ruta as NSString).lastPathComponent).")
        if cancelado(r) { return (cancelada, nil, false) }
        guard r.codigo == 0, let ahora = listar(), estado(ahora) == quiere else { return (Resultado(ok: false, texto: "macOS no aplicó el cambio. \(resumir(r.salida))"), nil, true) }
        // Se recuerda cómo estaba antes de que esta app lo tocara por primera vez.
        let original = x.apps.first { $0.ruta == ruta }?.antes ?? habia
        x.apps.removeAll { $0.ruta == ruta }
        if quiere != original { x.apps.append(ReglaApp(ruta: ruta, bloquear: quiere == .bloquear, antes: original)) }
        guardar(x)
        let n = (ruta as NSString).lastPathComponent
        return (Resultado(ok: true, texto: quiere == .nada ? "Comprobado: \(n) ya no tiene regla." : "Comprobado: el cortafuegos \(quiere == .bloquear ? "bloquea" : "permite") las conexiones que llegan a \(n)."), .app(ruta, habia), true)
    }
    private func textoSinEtiqueta(_ r: ReglaPf) -> [String] { var y = r; y.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!; return textoPf(y) }
    private func cancelado(_ s: (codigo: Int32, salida: String)) -> Bool { s.codigo != 0 && s.salida.contains("(-128)") }
    private let cancelada = Resultado(ok: true, texto: "Cancelaste el permiso. No ha cambiado nada.")
    private func encendido(_ l: [String]?) -> Bool? { l?.first { $0.hasPrefix("Status:") }.map { $0.contains("Enabled") } }
    private func resumir(_ t: String) -> String { String(t.split(separator: "\n").filter { !$0.hasPrefix("===") && !$0.contains("ALTQ") }.prefix(2).joined(separator: " ").prefix(200)) }
}
