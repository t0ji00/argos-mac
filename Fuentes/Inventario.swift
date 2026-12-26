import Darwin
import Foundation

// Inventarios de agentes: archivos JSON que dicen qué esperar de un proyecto. Son información, nunca órdenes.
// Del proyecto solo se hacen peticiones GET a direcciones de este Mac, y se guardan los campos de estado: ni contenidos, ni textos, ni claves.

// MARK: - Formato

struct AgenteInv: Decodable, Equatable {
    struct Respaldo: Decodable, Equatable { var proveedor: String? = nil, modelo: String? = nil }
    var id: String, nombre: String? = nil, equipo: String? = nil, proveedor: String? = nil, modelo: String? = nil, esfuerzo: String? = nil, respaldo: Respaldo? = nil, que_hace: String? = nil, archivo: String? = nil, archivos: [String]? = nil
    var titulo: String { nombre ?? id }
    var scripts: [String] { (archivo.map { [$0] } ?? []) + (archivos ?? []) }
}
struct ProcesoInv: Decodable, Equatable { var id: String, nombre: String? = nil, tipo: String? = nil, coincide_comando: String, puerto: Int? = nil, siempre_activo: Bool? = nil; var titulo: String { nombre ?? id } }
struct InicioInv: Decodable, Equatable { var id: String, que_hace: String? = nil, programa: String? = nil, archivo: String? = nil }
struct HerramientaInv: Decodable, Equatable { var id: String, uso: String? = nil }
struct ServicioInv: Decodable, Equatable {
    var id: String, host: String? = nil, uso: String? = nil, estado: String? = nil
    var hosts: [String] { (host ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }
    var sinConectar: Bool { let e = (estado ?? "").lowercased(); return e.hasPrefix("no conectado") || e.hasPrefix("sin uso") }
}

struct Inventario: Decodable, Equatable, Identifiable {
    var id: String { proyecto }
    var proyecto = "", carpeta = "", generado = ""
    var agentes: [AgenteInv] = [], procesos: [ProcesoInv] = [], inicios: [InicioInv] = [], retirados: [String] = [], puertosRetirados: [Int] = []
    var herramientas: [HerramientaInv] = [], servicios: [ServicioInv] = [], fuentes: [String: String] = [:]
    enum CodingKeys: String, CodingKey {
        case proyecto, carpeta, generado, agentes, procesos, inicios = "inicios_automaticos", retirados = "inicios_retirados", puertosRetirados = "puertos_retirados"
        case herramientas = "herramientas_locales", servicios = "servicios_externos", fuentes = "fuentes_para_la_app"
    }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ x: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? x }
        proyecto = try v(.proyecto, ""); carpeta = try v(.carpeta, ""); generado = try v(.generado, ""); agentes = try v(.agentes, []); procesos = try v(.procesos, [])
        inicios = try v(.inicios, []); retirados = try v(.retirados, []); puertosRetirados = try v(.puertosRetirados, []); herramientas = try v(.herramientas, []); servicios = try v(.servicios, []); fuentes = try v(.fuentes, [:])
    }
    func direccion(_ k: String) -> DireccionLocal? { fuentes[k].flatMap { DireccionLocal($0) } }
}

/// Solo http y solo este Mac.
struct DireccionLocal: Equatable {
    let puerto: Int, ruta: String, v6: Bool
    init?(_ s: String) {
        guard let u = URLComponents(string: s), u.scheme?.lowercased() == "http", u.user == nil, u.password == nil, let h = u.host?.lowercased(), ["127.0.0.1", "localhost", "::1", "[::1]"].contains(h),
              let p = u.port, (1...65535).contains(p), !s.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        puerto = p; v6 = h.contains("::1"); ruta = (u.percentEncodedPath.isEmpty ? "/" : u.percentEncodedPath) + (u.percentEncodedQuery.map { "?" + $0 } ?? "")
    }
}

func leerInventario(_ d: Data, nombre: String) throws -> Inventario {
    guard d.count <= 1_000_000 else { throw Fallo("El archivo es demasiado grande para ser un inventario.") }
    var i: Inventario
    do { i = try JSONDecoder().decode(Inventario.self, from: d) } catch { throw Fallo("No es un inventario válido: le faltan datos o está dañado.") }
    guard !i.agentes.isEmpty || !i.procesos.isEmpty else { throw Fallo("El inventario no tiene agentes ni procesos.") }
    guard [i.agentes.count, i.procesos.count, i.inicios.count, i.servicios.count, i.herramientas.count, i.fuentes.count].allSatisfy({ $0 <= 300 }) else { throw Fallo("El inventario tiene demasiados elementos.") }
    for (k, v) in i.fuentes where v.contains("://") && DireccionLocal(v) == nil { throw Fallo("La dirección «\(k)» no es de este Mac. Solo se admiten direcciones http://127.0.0.1.") }
    if i.proyecto.isEmpty { i.proyecto = nombre.replacingOccurrences(of: "inventario-", with: "").capitalized }
    if i.carpeta.isEmpty { i.carpeta = carpetaComun(i.inicios.compactMap(\.programa) + i.fuentes.values.filter { $0.hasPrefix("/") && !$0.contains("/Library/") }) }
    i.carpeta = i.carpeta.isEmpty ? "" : rutaLimpia(i.carpeta)
    guard i.carpeta.isEmpty || i.carpeta.split(separator: "/").count >= 3 else { throw Fallo("La carpeta del proyecto es demasiado general.") }
    return i
}
private func carpetaComun(_ r: [String]) -> String {
    let p = r.map { $0.split(separator: "/").dropLast() }
    guard var c = p.first.map(Array.init) else { return "" }
    for x in p { c = Array(zip(c, x).prefix { $0 == $1 }.map(\.0)) }
    return c.count >= 3 ? "/" + c.joined(separator: "/") : ""
}

// MARK: - Peticiones a este Mac

/// GET a este Mac, sin redirecciones, sin proxy y con tiempo y tamaño máximos.
func pedirLocal(_ d: DireccionLocal, tope: Int = 4_000_000, limite: Double = 4) throws -> Data {
    let fd = socket(d.v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Fallo("no se pudo abrir la conexión") }
    defer { close(fd) }
    var t = timeval(tv_sec: 2, tv_usec: 0), uno: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size)); setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &uno, 4)
    func conectar<T>(_ a: T) -> Bool { withUnsafePointer(to: a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<T>.size)) == 0 } } }
    let ok: Bool
    if d.v6 { var a = sockaddr_in6(); a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size); a.sin6_family = sa_family_t(AF_INET6); a.sin6_port = UInt16(d.puerto).bigEndian; a.sin6_addr = in6addr_loopback; ok = conectar(a) }
    else { var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(d.puerto).bigEndian; a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian; ok = conectar(a) }
    guard ok else { throw Fallo("no responde") }
    let orden = Array("GET \(d.ruta) HTTP/1.0\r\nHost: \(d.v6 ? "[::1]" : "127.0.0.1"):\(d.puerto)\r\nAccept: application/json\r\nConnection: close\r\n\r\n".utf8)
    guard write(fd, orden, orden.count) == orden.count else { throw Fallo("no responde") }
    var r = Data(), b = [UInt8](repeating: 0, count: 65536)
    let fin = Date().addingTimeInterval(limite)
    while true {
        let n = read(fd, &b, b.count)
        if n == 0 { break }
        guard n > 0, Date() < fin else { throw Fallo("tardó demasiado") }
        r.append(contentsOf: b[0..<n])
        if r.count > tope { throw Fallo("respuesta demasiado grande") }
    }
    guard let corte = r.range(of: Data("\r\n\r\n".utf8)), let linea = String(data: r.prefix(40), encoding: .isoLatin1)?.split(separator: " "), linea.count > 1, linea[0].hasPrefix("HTTP/"), let codigo = Int(linea[1]) else { throw Fallo("respuesta no válida") }
    if codigo == 401 || codigo == 403 { throw Fallo("sin acceso") }
    guard codigo == 200 else { throw Fallo("respondió \(codigo)") }
    return r.subdata(in: corte.upperBound..<r.endIndex)
}

// MARK: - Estado en vivo

struct RolVivo: Equatable { var nombre = "", proveedor = "", modelo = "", esfuerzo = "" }
struct UsoRol: Equatable { var ultima: Date, bien: Bool, hoy: Int, segundos: Double }
struct EnVivo: Equatable {
    var acceso = "", salud: Bool?, trabajando = false, pausado = false, paso = "", clavePaso = "", avance = 0, desde: Date?
    var roles: [String: RolVivo] = [:], usos: [String: UsoRol] = [:], programados = 0, proximo: Date?
    var fecha: Date?
}

func fechaISO(_ s: String?) -> Date? {
    guard let s else { return nil }
    // Con zona o sin ella (hora local), y con decimales o sin ellos.
    let base = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    if base.range(of: #"([Zz]|[+-]\d\d:?\d\d)$"#, options: .regularExpression) != nil { return ISO8601DateFormatter().date(from: base) }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    for x in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] { f.dateFormat = x; if let d = f.date(from: base) { return d } }
    return nil
}

/// Solo se declaran los campos de estado: títulos, órdenes y textos ni se decodifican.
private struct RSalud: Decodable { let ok: Bool? }
private struct REstado: Decodable {
    struct Paso: Decodable { let key: String?, label: String?, state: String? }
    let running: Bool?, paused: Bool?, progress_pct: Double?, started: String?, steps: [Paso]?
}
private struct RRol: Decodable { let label: String?, provider: String?, model: String?, effort: String? }
private struct RAgentes: Decodable { struct C: Decodable { let roles: [String: RRol]? }; let config: C?, roles: [String: RRol]? }
private struct RTelemetria: Decodable { struct X: Decodable { let ts: String?, role: String?, status: String?, duration_s: Double? }; let recent: [X]? }
private struct RTrabajos: Decodable { struct J: Decodable { let status: String?, scheduled_at: String? }; let jobs: [J]? }

func interpretarFuente(_ k: String, _ d: Data, _ v: inout EnVivo, ahora: Date = Date()) throws {
    let j = JSONDecoder()
    func corto(_ s: String?) -> String { String((s ?? "").prefix(80)) }
    do {
        switch k {
        case "salud": v.salud = try j.decode(RSalud.self, from: d).ok
        case "estado_en_vivo":
            let r = try j.decode(REstado.self, from: d), p = r.steps?.first { $0.state == "en_curso" }
            v.trabajando = r.running ?? false; v.pausado = r.paused ?? false; v.avance = Int(min(100, max(0, r.progress_pct ?? 0))); v.desde = v.trabajando ? fechaISO(r.started) : nil
            v.paso = v.trabajando ? corto(p?.label ?? p?.key) : ""; v.clavePaso = v.trabajando ? corto(p?.key) : ""
        case "agentes", "config_agentes":
            let r = try j.decode(RAgentes.self, from: d)
            guard let roles = r.config?.roles ?? r.roles, !roles.isEmpty, roles.count <= 300 else { throw Fallo("respuesta no válida") }
            v.roles = Dictionary(uniqueKeysWithValues: roles.map { (corto($0.key), RolVivo(nombre: corto($0.value.label), proveedor: corto($0.value.provider), modelo: corto($0.value.model), esfuerzo: corto($0.value.effort))) })
        case "telemetria":
            var u: [String: UsoRol] = [:]
            for x in try j.decode(RTelemetria.self, from: d).recent ?? [] {
                guard let rol = x.role, let f = fechaISO(x.ts) else { continue }
                let hoy = Calendar.current.isDate(f, inSameDayAs: ahora) ? 1 : 0
                if var y = u[rol] { y.hoy += hoy; if f > y.ultima { y.ultima = f; y.bien = x.status == "ok"; y.segundos = x.duration_s ?? 0 }; u[rol] = y } else { u[rol] = UsoRol(ultima: f, bien: x.status == "ok", hoy: hoy, segundos: x.duration_s ?? 0) }
            }
            v.usos = u
        case "trabajos_programados":
            let f = (try j.decode(RTrabajos.self, from: d).jobs ?? []).filter { ($0.status ?? "").hasPrefix("scheduled") || $0.status == "pending" }.compactMap { fechaISO($0.scheduled_at) }.filter { $0 > ahora }
            v.programados = f.count; v.proximo = f.min()
        default: break
        }
    } catch let e as Fallo { throw e } catch { throw Fallo("respuesta no válida") }
}

// MARK: - Reconocimiento

/// Compara argumento por argumento: que el texto aparezca dentro de otra orden no cuenta.
func coincideComando(_ patron: String, _ args: [String], _ ruta: String) -> Bool {
    let t = patron.split(separator: " ").map(String.init)
    guard let primero = t.first, !args.isEmpty else { return false }
    let base = (ruta as NSString).lastPathComponent
    if primero == "-m" { return t.count > 1 && esInterprete(ruta) && scriptDe(args, carpeta: { "" }) == "módulo " + t[1] }
    if ["py", "js", "mjs", "ts"].contains((primero as NSString).pathExtension) {
        guard esInterprete(ruta), let s = scriptDe(args, carpeta: { "" }) else { return false }
        return s.hasSuffix("/" + primero)
    }
    return (base == primero || (args[0] as NSString).lastPathComponent == primero) && t.dropFirst().allSatisfy { x in args.dropFirst().prefix(40).contains { $0 == x || (x.count > 2 && x.hasPrefix("-") && !x.hasPrefix("--") && $0.hasPrefix(x)) } }
}

struct Visto: Equatable { let pid: Int, seguro: Bool }
struct AvisoInv: Equatable, Identifiable { var id: String { clave }; let fuente: String, clave: String, titulo: String, detalle: String; var nivel = Nivel.media }
struct GrupoInv: Identifiable {
    var id: String { inv.proyecto }
    let inv: Inventario
    var procesos: [String: [Visto]] = [:], enOtro: [String: String] = [:], agentes: [String: [Int]] = [:], herramientas: [String: Int] = [:], avisos: [AvisoInv] = [], vivo: EnVivo?
    var enMarcha: Bool { procesos.values.contains { $0.contains(where: \.seguro) } || agentes.values.contains { !$0.isEmpty } }
}
struct FotoInventario {
    var grupos: [GrupoInv] = [], reconocidos: [Int: (proyecto: String, nombre: String)] = [:], deProyecto: [Int: String] = [:], inicios: [String: String] = [:]
}

/// Lo que hay que saber de un proceso para compararlo. Se lee una vez y no guarda la orden.
struct HechosProceso { var patrones: Set<String> = [], script = "", carpeta = "", nombre = "" }

func dentroDeCarpeta(_ r: String, _ c: String) -> Bool { !c.isEmpty && !r.isEmpty && (r.lowercased() == c.lowercased() || r.lowercased().hasPrefix(c.lowercased() + "/")) }

func reconocer(_ invs: [Inventario], _ e: Estado, hechos: (Proceso) -> HechosProceso) -> FotoInventario {
    var f = FotoInventario()
    guard !invs.isEmpty else { return f }
    let ps = e.procesos.filter { $0.mio && !$0.zombi }, h = Dictionary(ps.map { ($0.pid, hechos($0)) }, uniquingKeysWith: { a, _ in a })
    let padre = Dictionary(e.procesos.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
    let escucha = Dictionary(grouping: e.puertos.filter { $0.proto == "TCP" }, by: \.puerto)
    func cadena(_ pid: Int) -> [Int] { var r: [Int] = [], x = padre[pid]; while let y = x, y > 1, r.count < 60, !r.contains(y) { r.append(y); x = padre[y] }; return r }
    f.grupos = invs.map { GrupoInv(inv: $0) }
    // Primero, lo que se demuestra solo: el script o la carpeta de trabajo está dentro del proyecto.
    for (n, i) in invs.enumerated() {
        for p in ps {
            let x = h[p.pid]!, script = x.script.hasPrefix("/") ? x.script : ""
            for q in i.procesos where x.patrones.contains(q.coincide_comando) {
                if script.isEmpty ? dentroDeCarpeta(x.carpeta, i.carpeta) : dentroDeCarpeta(script, i.carpeta) {
                    f.grupos[n].procesos[q.id, default: []].append(Visto(pid: p.pid, seguro: true)); if f.reconocidos[p.pid] == nil { f.reconocidos[p.pid] = (i.proyecto, q.titulo) }
                }
            }
            if !i.carpeta.isEmpty { for a in i.agentes {
                let rutas = a.scripts.map { rutaLimpia($0.hasPrefix("/") ? $0 : i.carpeta + "/" + $0) }
                let modulo = x.script.hasPrefix("módulo ") ? rutaLimpia(x.carpeta + "/" + x.script.dropFirst(7).replacingOccurrences(of: ".", with: "/") + ".py") : script
                if !modulo.isEmpty, rutas.contains(where: { $0.lowercased() == modulo.lowercased() }) { f.grupos[n].agentes[a.id, default: []].append(p.pid); if f.reconocidos[p.pid] == nil { f.reconocidos[p.pid] = (i.proyecto, a.titulo) } }
            } }
        }
    }
    // Después, lo que lanzó algo ya reconocido, y lo que solo es probable.
    for (n, i) in invs.enumerated() {
        for p in ps { for q in i.procesos where h[p.pid]!.patrones.contains(q.coincide_comando) && !(f.grupos[n].procesos[q.id] ?? []).contains(where: { $0.pid == p.pid }) {
            if cadena(p.pid).contains(where: { f.reconocidos[$0]?.proyecto == i.proyecto }) {
                f.grupos[n].procesos[q.id, default: []].append(Visto(pid: p.pid, seguro: true)); if f.reconocidos[p.pid] == nil { f.reconocidos[p.pid] = (i.proyecto, q.titulo) }
            } else if let otro = f.reconocidos[p.pid], otro.proyecto != i.proyecto { if q.puerto != nil { f.grupos[n].enOtro[q.id] = otro.proyecto } }
            else if q.puerto.map({ pt in escucha[pt]?.contains { $0.pid == p.pid } == true }) ?? p.ruta.hasPrefix("/usr/bin/") { f.grupos[n].procesos[q.id, default: []].append(Visto(pid: p.pid, seguro: false)) }
        } }
    }
    for p in e.procesos { if let r = ([p.pid] + cadena(p.pid)).lazy.compactMap({ f.reconocidos[$0]?.proyecto }).first { f.deProyecto[p.pid] = r } }
    for n in invs.indices {
        for t in invs[n].herramientas { for x in t.id.split(separator: "/").map(String.init) {
            let c = f.deProyecto.filter { $0.value == invs[n].proyecto && h[$0.key]?.nombre == x }.count
            if c > 0 { f.grupos[n].herramientas[t.id, default: 0] += c }
        } }
    }
    return f
}

/// Diferencias entre lo que hay y lo declarado.
func diferencias(_ g: GrupoInv, _ e: Estado, paradoDesde: [String: Date], ahora: Date) -> [AvisoInv] {
    var r: [AvisoInv] = []
    let i = g.inv, p = i.proyecto
    if let v = g.vivo, !v.roles.isEmpty, !i.agentes.isEmpty {
        let conocidos = Dictionary(i.agentes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (k, x) in v.roles.sorted(by: { $0.key < $1.key }) {
            guard let a = conocidos[k] else { r.append(AvisoInv(fuente: "api", clave: "rol|" + k, titulo: "Agente nuevo en \(p): \(x.nombre.isEmpty ? k : x.nombre)", detalle: "No está en tu inventario. Modelo: \(x.modelo).")); continue }
            if let m = a.modelo, !x.modelo.isEmpty, m != x.modelo || (a.proveedor ?? x.proveedor) != x.proveedor { r.append(AvisoInv(fuente: "api", clave: "modelo|\(k)|\(x.proveedor)|\(x.modelo)", titulo: "\(a.titulo), de \(p), cambió de modelo", detalle: "Inventario: \(m). Ahora: \(x.modelo), de \(x.proveedor).")) }
        }
    }
    let espacios = Set(i.inicios.map(\.id).filter { $0.split(separator: ".").count > 2 }.map { $0.split(separator: ".").prefix(2).joined(separator: ".") + "." })
    for x in e.inicio {
        let archivo = ((x.archivo as NSString).lastPathComponent as NSString).deletingPathExtension, ids = [x.etiqueta, archivo]
        if let d = i.inicios.first(where: { ids.contains($0.id) }) {
            if let q = d.programa, !x.orden.contains(q), x.programa != q { r.append(AvisoInv(fuente: "inicio", clave: "cambio|\(d.id)|\(x.ordenVisible)", titulo: "Cambió lo que ejecuta \(d.id)", detalle: "Inventario: \(q). Ahora: \(x.ordenVisible)", nivel: .alta)) }
        } else if let q = i.retirados.first(where: ids.contains) { r.append(AvisoInv(fuente: "inicio", clave: "vuelve|" + q, titulo: "Ha vuelto un inicio retirado de \(p): \(q)", detalle: x.archivo)) }
        else if espacios.contains(where: { s in ids.contains { $0.hasPrefix(s) } }) { r.append(AvisoInv(fuente: "inicio", clave: "nuevo|" + x.archivo, titulo: "Inicio nuevo de \(p) que no está en el inventario: \(x.etiqueta)", detalle: x.archivo)) }
    }
    let tcp = e.puertos.filter { $0.proto == "TCP" }
    for n in i.puertosRetirados { if let x = tcp.first(where: { $0.puerto == n }) { r.append(AvisoInv(fuente: "puertos", clave: "retirado|\(n)|\(x.programa)", titulo: "El puerto \(n), retirado en \(p), vuelve a estar en uso", detalle: "Lo usa \(x.programa).")) } }
    for q in i.procesos { if let n = q.puerto, g.enOtro[q.id] == nil, let x = tcp.first(where: { $0.puerto == n }), !(g.procesos[q.id] ?? []).contains(where: { $0.pid == x.pid }) {
        r.append(AvisoInv(fuente: "puertos", clave: "ocupado|\(n)|\(x.programa)|\(x.ruta)", titulo: "Otro programa ocupa el puerto \(n) de \(q.titulo)", detalle: "Lo usa \(x.programa).", nivel: .alta))
    } }
    for q in i.procesos where q.siempre_activo == true { if let d = paradoDesde[p + "|" + q.id], ahora.timeIntervalSince(d) > 120 { r.append(AvisoInv(fuente: "parado", clave: "parado|" + q.id, titulo: "\(q.titulo), de \(p), está parado", detalle: "El inventario dice que siempre está en marcha.")) } }
    return r
}

extension Memoria {
    /// Cada diferencia se avisa una vez. Si desaparece y vuelve, se avisa otra vez. Sin datos de una fuente no se olvida nada.
    mutating func avisosNuevos(_ proyecto: String, _ a: [AvisoInv], evaluadas: Set<String>) -> [AvisoInv] {
        let k = "inventario|" + proyecto, antes = vistos[k] ?? [], ahora = Set(a.map { $0.fuente + "|" + $0.clave })
        vistos[k] = ahora.union(antes.filter { x in !evaluadas.contains { x.hasPrefix($0 + "|") } })
        return a.filter { !antes.contains($0.fuente + "|" + $0.clave) }
    }
}

// MARK: - Lector

final class Inventarios {
    private let carpeta: URL, cola = DispatchQueue(label: "inventarios", qos: .utility), candado = NSLock(), pedir: (DireccionLocal) throws -> Data
    private var lista_: [Inventario] = [], vivos: [String: EnVivo] = [:], turno: [String: Date] = [:], ocupado = false
    // Solo desde la cola del motor:
    private var hechos: [String: HechosProceso] = [:], patrones: Set<String> = [], paradoDesde: [String: Date] = [:]
    var alCambiar: () -> Void = {}
    init(carpeta: URL, pedir: @escaping (DireccionLocal) throws -> Data = { try pedirLocal($0) }) { self.carpeta = carpeta.appendingPathComponent("Inventarios"); self.pedir = pedir }
    private func con<T>(_ f: () -> T) -> T { candado.lock(); defer { candado.unlock() }; return f() }
    var lista: [Inventario] { con { lista_ } }

    func cargar() {
        let r = ((try? FileManager.default.contentsOfDirectory(at: carpeta, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { u in (try? Data(contentsOf: u)).flatMap { try? leerInventario($0, nombre: u.deletingPathExtension().lastPathComponent) } }
        con { lista_ = r }
    }
    private func archivo(_ p: String) -> URL { carpeta.appendingPathComponent(String(p.map { $0.isLetter || $0.isNumber ? $0 : "-" }) + ".json") }
    /// Guarda una copia. Uno del mismo proyecto se sustituye.
    @discardableResult func importar(_ u: URL) throws -> Inventario {
        guard (datosDeArchivo(u.path)?.st_size ?? 0) <= 1_000_000, let d = try? Data(contentsOf: u) else { throw Fallo("No se pudo leer el archivo.") }
        let i = try leerInventario(d, nombre: u.deletingPathExtension().lastPathComponent)
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try d.write(to: archivo(i.proyecto), options: .atomic)
        chmod(archivo(i.proyecto).path, 0o600)
        cargar()
        con { vivos[i.proyecto] = nil; turno = [:] }
        return i
    }
    func quitar(_ p: String) { try? FileManager.default.removeItem(at: archivo(p)); cargar(); con { vivos[p] = nil } }

    /// Nombres de los servidores MCP declarados, para que Agentes los llame igual.
    func nombres(_ a: AjustesIA) -> AjustesIA {
        var r = a
        for i in lista where !i.carpeta.isEmpty { for q in i.procesos where q.coincide_comando.lowercased().contains("mcp") && !q.coincide_comando.contains(" ") { let k = "script|" + rutaLimpia(i.carpeta + "/" + q.coincide_comando); if r.nombres[k] == nil { r.nombres[k] = q.titulo } } }
        return r
    }

    /// Cada proceso se lee una vez, cuando aparece.
    func foto(_ e: Estado, ahora: Date) -> FotoInventario {
        let l = lista, pats = Set(l.flatMap { $0.procesos.map(\.coincide_comando) })
        if l.isEmpty { hechos = [:]; return FotoInventario() }
        if pats != patrones { patrones = pats; hechos = [:] }
        var usados: [String: HechosProceso] = [:]
        var f = reconocer(l, e) { p in
            let k = "\(p.pid)|\(p.inicio)|\(p.ruta)"
            let x = hechos[k] ?? {
                let a = argumentosDe(p.pid), c = carpetaDeTrabajo(p.pid), s = esInterprete(p.ruta) ? scriptDe(a, carpeta: { c }) ?? "" : ""
                return HechosProceso(patrones: pats.filter { coincideComando($0, a, p.ruta) }, script: s, carpeta: c, nombre: s.hasPrefix("/") ? (s as NSString).lastPathComponent : p.nombre)
            }()
            usados[k] = x
            return x
        }
        hechos = usados
        let v = con { vivos }
        for n in f.grupos.indices {
            let g = f.grupos[n], p = g.inv.proyecto
            f.grupos[n].vivo = v[p]
            for q in g.inv.procesos where q.siempre_activo == true {
                let k = p + "|" + q.id
                if g.procesos[q.id]?.isEmpty ?? true { if paradoDesde[k] == nil { paradoDesde[k] = ahora } } else { paradoDesde[k] = nil }
            }
            f.grupos[n].avisos = diferencias(f.grupos[n], e, paradoDesde: paradoDesde, ahora: ahora)
        }
        for i in l { for x in e.inicio { if let d = i.inicios.first(where: { x.etiqueta == $0.id }), let q = d.programa, x.programa == q || x.orden.contains(q) { f.inicios[x.id] = i.proyecto } } }
        return f
    }

    /// Con la sección a la vista: salud y estado cada 15 s y el resto cada minuto. Sin ella, solo los agentes, cada 10 minutos.
    func refrescar(_ f: FotoInventario, _ e: Estado, visible: Bool, ahora: Date) {
        var pedidos: [(String, String, DireccionLocal)] = [], cambio = false
        for g in f.grupos {
            let p = g.inv.proyecto
            for k in ["salud", "estado_en_vivo", "agentes", "telemetria", "trabajos_programados"] {
                guard let d = g.inv.direccion(k), visible || k == "agentes" else { continue }
                // Solo si quien escucha en ese puerto es el servidor declarado.
                let suyo = g.inv.procesos.contains { q in q.puerto == d.puerto && (g.procesos[q.id] ?? []).contains { v in v.seguro && e.puertos.contains { $0.puerto == d.puerto && $0.proto == "TCP" && $0.pid == v.pid } } }
                guard suyo else { con { let t = "El servidor no está en marcha."; if vivos[p]?.acceso != t { vivos[p, default: EnVivo()].acceso = t; vivos[p]?.trabajando = false; vivos[p]?.salud = nil; cambio = true } }; continue }
                let cada: Double = !visible ? 600 : k == "salud" || k == "estado_en_vivo" ? 14 : 58
                if ahora.timeIntervalSince(con { turno[p + k] } ?? .distantPast) >= cada { pedidos.append((p, k, d)) }
            }
            // Leer sus archivos es una opción apagada: macOS puede pedir permiso para esa carpeta.
            if UserDefaults.standard.bool(forKey: "leerArchivosInventario"), let r = g.inv.fuentes["config_agentes"], r.hasPrefix("/"), con({ vivos[p]?.roles.isEmpty ?? true }), ahora.timeIntervalSince(con { turno[p + "archivo"] } ?? .distantPast) > 600 {
                con { turno[p + "archivo"] = ahora }
                DispatchQueue.global(qos: .utility).async { [self] in
                    guard let s = datosDeArchivo(r), s.st_size < 1_000_000, let d = try? Data(contentsOf: URL(fileURLWithPath: r)) else { return }
                    con { var v = vivos[p] ?? EnVivo(); if (try? interpretarFuente("config_agentes", d, &v)) != nil { vivos[p] = v } }
                    alCambiar()
                }
            }
        }
        if cambio { alCambiar() }
        guard !pedidos.isEmpty, con({ if ocupado { return false }; ocupado = true; for (p, k, _) in pedidos { turno[p + k] = ahora }; return true }) else { return }
        cola.async { [self] in
            let antes = con { vivos }
            for (p, k, d) in pedidos {
                var v = con { vivos[p] ?? EnVivo() }
                do { let datos = try pedir(d); try interpretarFuente(k, datos, &v); v.acceso = ""; v.fecha = Date() } catch { v.acceso = "\(k.replacingOccurrences(of: "_", with: " ").capitalized): \(error.localizedDescription)."; if k == "salud" { v.salud = nil } }
                con { vivos[p] = v }
            }
            let distinto = con { () -> Bool in ocupado = false; return vivos != antes }
            if distinto { alCambiar() }
        }
    }
}
