import CryptoKit
import Foundation
import IOKit.ps

// Protección: analiza archivos, compara conexiones, relaciona comportamientos y vigila señuelos. Avisa y propone; nunca actúa sola.

struct AjustesGuardia: Codable, Equatable {
    var analisis = true, reglasElastic = true, reglasMac = true, bazaar = true
    var descargas = false
    var comportamiento = true
    var spamhaus = true, threatfox = true
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), b = AjustesGuardia()
        func v(_ k: CodingKeys, _ x: Bool) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? x }
        analisis = try v(.analisis, b.analisis); reglasElastic = try v(.reglasElastic, b.reglasElastic); reglasMac = try v(.reglasMac, b.reglasMac); bazaar = try v(.bazaar, b.bazaar)
        descargas = try v(.descargas, b.descargas); comportamiento = try v(.comportamiento, b.comportamiento); spamhaus = try v(.spamhaus, b.spamhaus); threatfox = try v(.threatfox, b.threatfox)
    }
    func activa(_ l: Lista) -> Bool { switch l { case .elastic: return analisis && reglasElastic; case .bazaar: return analisis && bazaar; case .spamhaus: return spamhaus; case .threatfox: return threatfox } }
}

/// Un archivo que casa con una regla o una lista.
struct Coincidencia: Codable, Identifiable, Equatable {
    var id: String { ruta }
    let ruta: String, sello: String, motivos: [String]
    var fecha = Date()
    var nombre: String { (ruta as NSString).lastPathComponent }
}

struct Suceso: Codable, Equatable {
    enum Tipo: String, Codable { case programa, inicio, conexion, archivo, accion, lista }
    let fecha: Date, tipo: Tipo, texto: String
    var posible = false  // solo coincide en el tiempo
}

struct Incidente: Codable, Identifiable, Equatable {
    var id: String { clave }
    let clave: String, programa: String, ruta: String, nivel: Nivel, señales: [String]
    var fecha = Date()
    var sucesos: [Suceso] = []
    var pedido = false  // lo pidió la persona: no es una alerta
    var sospechosos: [Int] = []
}

struct Señuelo: Codable, Identifiable, Equatable {
    enum Como: String, Codable { case bien, cambiado, falta }
    var id: String { ruta }
    let ruta: String, inodo: UInt64, huella: String
    var fecha = Date()
    var como = Como.bien
}

/// Lo que ve la interfaz.
struct FotoGuardia {
    var ajustes = AjustesGuardia(), listas: [Lista: FichaLista] = [:], coincidencias: [Coincidencia] = [], incidentes: [Incidente] = [], señuelos: [Señuelo] = []
    var reglasMac = (cargadas: 0, descartadas: 0), hayClave = false, tarea = "", analizados = 0, saltados = 0, pausa = "", actualizando: Set<Lista> = [], avisoDescargas = "", resumen = ""
    var malas: [String: String] = [:]  // conexión y por qué
}

// MARK: - Archivos

enum Lectura { case bytes(UnsafeMutableBufferPointer<UInt8>, Int), grande, no }

let topeAnalisis = 64 * 1_048_576, topeHuella = 1024 * 1_048_576

/// Cambia si cambia el contenido: con el mismo sello no hace falta volver a leer el archivo.
func selloDeArchivo(_ s: stat) -> String { "\(s.st_ino).\(s.st_size).\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)" }

/// Un archivo normal y presente. Los que solo están en iCloud se saltan: leerlos los descargaría.
func archivoAnalizable(_ ruta: String) -> stat? {
    guard let s = datosDeArchivo(ruta), s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, s.st_flags & 0x4000_0000 == 0 else { return nil }
    return s
}

struct Analizado: Codable, Equatable { var sello: String, version: String, reglas: [String], huella: String }

func analizarArchivo(_ ruta: String, _ b: Buscador?, version: String, conHuella: Bool) -> Analizado? {
    guard let s = archivoAnalizable(ruta) else { return nil }
    let n = Int(s.st_size), fd = open(ruta, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var r = Analizado(sello: selloDeArchivo(s), version: version, reglas: [], huella: "")
    if n > topeAnalisis {
        guard conHuella, n <= topeHuella else { return r }
        var h = SHA256(), trozo = [UInt8](repeating: 0, count: 1 << 20)
        while true { let k = read(fd, &trozo, trozo.count); if k <= 0 { break }; h.update(data: trozo[0..<k]) }
        r.huella = h.finalize().hexa
        return r
    }
    let m = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: n + 16)
    defer { m.deallocate() }
    m.initialize(repeating: 0)
    var leido = 0
    while leido < n { let k = read(fd, m.baseAddress! + leido, n - leido); if k <= 0 { break }; leido += k }
    guard leido == n else { return nil }  // está cambiando: ya se mirará
    if conHuella { r.huella = SHA256.hash(data: UnsafeRawBufferPointer(start: m.baseAddress, count: n)).hexa }
    if let b { r.reglas = b.buscar(UnsafeBufferPointer(m), n).map { "\($0.fuente): \($0.nombre)" } }
    return r
}

/// El momento en que macOS lo marcó como descargado de internet, si lo hizo.
func fechaDeDescarga(_ ruta: String) -> Date? {
    var b = [UInt8](repeating: 0, count: 512)
    let n = getxattr(ruta, "com.apple.quarantine", &b, b.count, 0, XATTR_NOFOLLOW)
    guard n > 0 else { return nil }
    let p = String(decoding: b[0..<n], as: UTF8.self).components(separatedBy: ";")
    return p.count > 1 ? UInt64(p[1], radix: 16).map { Date(timeIntervalSince1970: Double($0)) } : nil
}
func nacimiento(_ ruta: String) -> Date? { datosDeArchivo(ruta).map { Date(timeIntervalSince1970: Double($0.st_birthtimespec.tv_sec)) } }
func appDe(_ ruta: String) -> String { ruta.range(of: ".app/").map { String(ruta[..<$0.lowerBound]) + ".app" } ?? ruta }

/// Motivo para no trabajar ahora, o vacío.
func motivoDePausa() -> String {
    if ProcessInfo.processInfo.isLowPowerModeEnabled { return "En pausa por el modo de bajo consumo." }
    guard let b = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let l = IOPSCopyPowerSourcesList(b)?.takeRetainedValue() as? [CFTypeRef] else { return "" }
    for x in l {
        guard let d = IOPSGetPowerSourceDescription(b, x)?.takeUnretainedValue() as? [String: Any] else { continue }
        if d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue, let q = d[kIOPSCurrentCapacityKey] as? Int, q < 25 { return "En pausa: queda poca batería." }
    }
    return ""
}

// MARK: - Comportamiento

enum Señal: String, CaseIterable {
    case descargado = "Se descargó de internet hace menos de una semana"
    case arranque = "Desde hace poco arranca solo"
    case conecta = "Se conecta a internet"
    case sinAutor = "No tiene un desarrollador verificado"
    case lanza = "Abre intérpretes de órdenes u otras herramientas, como curl u osascript"
    case temporal = "Es un programa nuevo en una carpeta temporal"
    case enLista = "Se conecta a una dirección de una lista de amenazas"
}

/// Ninguna señal alerta por sí sola. Devuelve la gravedad si la combinación es de las que usa el malware.
func juzgar(_ s: Set<Señal>) -> Nivel? {
    if s.isSuperset(of: [.descargado, .arranque, .conecta]) { return s.contains(.sinAutor) ? .alta : .media }
    if s.isSuperset(of: [.temporal, .sinAutor, .conecta]) { return .alta }
    if s.isSuperset(of: [.sinAutor, .lanza]), !s.isDisjoint(with: [.descargado, .arranque, .temporal]) { return .alta }
    if s.contains(.enLista), !s.isDisjoint(with: [.sinAutor, .descargado, .temporal]) { return .alta }
    return nil
}

private let herramientas: Set<String> = ["sh", "bash", "zsh", "dash", "osascript", "curl", "nscurl", "perl", "ruby", "python", "python3", "Python", "launchctl", "security"]
private let temporales = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/private/var/folders/", "/var/folders/", "/Users/Shared/"]

/// Datos del disco que hacen falta para las señales. Aparte, para poder probarlas sin archivos.
struct HechosArchivo { var descarga: Date?, creado: Date? }

func señalesDe(_ p: Proceso, _ e: Estado, ahora: Date, hechos: (String) -> HechosArchivo) -> Set<Señal> {
    guard p.ruta.hasPrefix("/"), p.firma.tipo != .apple, p.firma.tipo != .pendiente, !p.zombi else { return [] }
    var s: Set<Señal> = []
    let id = identidad(p.ruta, p.nombre), h = hechos(p.ruta)
    func reciente(_ d: Date?, _ dias: Double) -> Bool { d.map { ahora.timeIntervalSince($0) < dias * 86400 && $0 < ahora.addingTimeInterval(3600) } ?? false }
    if reciente(h.descarga, 7) { s.insert(.descargado) }
    if p.firma.sinIdentidad, p.firma.tipo != .noExiste { s.insert(.sinAutor) }
    if e.inicio.contains(where: { !$0.programa.isEmpty && identidad($0.programa, "") == id && reciente(hechos($0.archivo).creado, 7) }) { s.insert(.arranque) }
    let suyas = e.conexiones.filter { $0.alcance == .internet && identidad($0.ruta, $0.programa) == id }
    if !suyas.isEmpty { s.insert(.conecta) }
    if suyas.contains(where: { e.guardia.malas[$0.id] != nil }) { s.insert(.enLista) }
    if e.procesos.contains(where: { $0.ppid == p.pid && $0.pid != p.pid && herramientas.contains($0.nombre) }) { s.insert(.lanza) }
    if temporales.contains(where: p.ruta.hasPrefix), reciente(h.creado, 1) { s.insert(.temporal) }
    return s
}

// MARK: - Línea de tiempo

private func hora(_ us: UInt64) -> Date { Date(timeIntervalSince1970: Double(us) / 1_000_000) }

/// Lo que se puede reconstruir ahora de un programa. Lo que solo coincide en el tiempo va marcado como posible.
func reconstruir(_ p: Proceso, _ e: Estado, destinos: [Destino], acciones: [RegistroAccion], hechos: (String) -> HechosArchivo, abiertos: (Int) -> [String], cercanos: (Date) -> [(String, Date)]) -> [Suceso] {
    var r: [Suceso] = []
    let porPid = Dictionary(e.procesos.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), id = identidad(p.ruta, p.nombre), h = hechos(p.ruta)
    func corto(_ x: String) -> String { (x as NSString).lastPathComponent }
    if let d = h.descarga { r.append(Suceso(fecha: d, tipo: .archivo, texto: "macOS marcó \(p.nombre) como descargado de internet")) }
    if let d = h.creado { r.append(Suceso(fecha: d, tipo: .archivo, texto: "Se creó el archivo de \(p.nombre)")) }
    var cadena: [String] = [], x = p.ppid
    while let q = porPid[x], cadena.count < 12 { cadena.append(q.nombre); if q.pid == q.ppid { break }; x = q.ppid }
    if p.inicio > 0 { r.append(Suceso(fecha: hora(p.inicio), tipo: .programa, texto: "Se abrió \(p.nombre) (PID \(p.pid))" + (cadena.isEmpty ? "" : ". Lo abrió " + cadena.joined(separator: ", abierto por ")))) }
    for q in e.procesos where q.ppid == p.pid && q.pid != p.pid && q.inicio > 0 { r.append(Suceso(fecha: hora(q.inicio), tipo: .programa, texto: "\(p.nombre) abrió \(q.nombre) (PID \(q.pid))")) }
    for i in e.inicio where !i.programa.isEmpty && identidad(i.programa, "") == id { if let d = hechos(i.archivo).creado { r.append(Suceso(fecha: d, tipo: .inicio, texto: "Se creó su inicio automático: \(i.etiqueta)")) } }
    for d in destinos.filter({ $0.programa == p.nombre }).sorted(by: { $0.primera < $1.primera }).suffix(15) {
        r.append(Suceso(fecha: d.primera, tipo: .conexion, texto: "Primera conexión \(d.entrante ? "desde" : "con") \(d.nombre):\(d.puerto)"))
    }
    for c in e.conexiones where e.guardia.malas[c.id] != nil && identidad(c.ruta, c.programa) == id { r.append(Suceso(fecha: Date(), tipo: .lista, texto: "\(c.ip):\(c.puerto) está en \(e.guardia.malas[c.id]!)")) }
    for f in abiertos(p.pid).prefix(10) { r.append(Suceso(fecha: Date(), tipo: .archivo, texto: "Tiene abierto \(f)")) }
    if p.inicio > 0 { for (f, d) in cercanos(hora(p.inicio)).prefix(10) { r.append(Suceso(fecha: d, tipo: .archivo, texto: "Cambió \(f)", posible: true)) } }
    for a in acciones where a.ruta == p.ruta || (!a.ruta.isEmpty && dentroDe(p.ruta, a.ruta)) { r.append(Suceso(fecha: a.fecha, tipo: .accion, texto: "Tú: \(a.accion.lowercased()). \(a.resultado)")) }
    return r.sorted { $0.fecha < $1.fecha }
}

/// Suma lo nuevo sin repetir ni perder lo que ya no se puede ver.
func sumar(_ a: [Suceso], _ b: [Suceso]) -> [Suceso] {
    let ya = Set(a.map(\.texto))
    return Array((a + b.filter { !ya.contains($0.texto) }).sorted { $0.fecha < $1.fecha }.suffix(120))
}

private func archivosAbiertos(_ pid: Int) -> [String] {
    let r = ejecutar("/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid), "-d", "0-999", "-F", "atn"], limite: 5)
    var escribe = false, normal = false, sale: [String] = []
    for l in r.salida.split(separator: "\n") {
        switch l.first {
        case "a": escribe = l.contains("w") || l.contains("u")
        case "t": normal = l == "tREG"
        case "n": if escribe, normal { sale.append(String(l.dropFirst())) }
        default: break
        }
    }
    return Array(Set(sale)).sorted()
}
private func cambiosCercanos(_ d: Date) -> [(String, Date)] {
    [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons", NSHomeDirectory() + "/Library/Application Support", "/Users/Shared", "/private/tmp"].flatMap { c in
        ((try? FileManager.default.contentsOfDirectory(atPath: c)) ?? []).compactMap { n in nacimiento(c + "/" + n).flatMap { abs($0.timeIntervalSince(d)) < 120 ? (c + "/" + n, $0) : nil } }
    }
}

// MARK: - Señuelos

/// Archivos de mentira, con nombres que cualquiera reconoce. Un programa que cifra archivos los tocará como a los demás.
enum Señuelos {
    static let texto = "Este archivo es un señuelo de Argos.\nSirve para avisarte si un programa empieza a cambiar tus archivos sin permiso.\nNo lo cambies ni lo borres: se quita desde Argos, en Protección > Archivos señuelo.\n"
    /// El de antes de llamarse Argos: los señuelos ya puestos siguen valiendo.
    static let textoViejo = "Este archivo es un señuelo del Monitor de Seguridad.\nSirve para avisarte si un programa empieza a cambiar tus archivos sin permiso.\nNo lo cambies ni lo borres: se quita desde el monitor, en Protección > Archivos señuelo.\n"
    static func planeados(_ casa: String = NSHomeDirectory()) -> [String] {
        ["Documents/Señuelo de Argos (no tocar).docx", "Desktop/Señuelo de Argos (no tocar).xlsx", "Pictures/Señuelo de Argos (no tocar).jpg"].map { casa + "/" + $0 }
    }
    static func crear(_ rutas: [String]) -> ([Señuelo], [String]) {
        var r: [Señuelo] = [], fallos: [String] = []
        for f in rutas {
            let fd = open(f, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)  // nunca sobrescribe
            guard fd >= 0 else { fallos.append("\((f as NSString).lastPathComponent): " + (errno == EEXIST ? "ya hay un archivo con ese nombre" : String(cString: strerror(errno)))); continue }
            let d = Data(texto.utf8), n = d.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            close(fd)
            guard n == d.count, let s = datosDeArchivo(f) else { fallos.append((f as NSString).lastPathComponent + ": no se pudo escribir"); continue }
            r.append(Señuelo(ruta: f, inodo: s.st_ino, huella: SHA256.hash(data: d).hexa))
        }
        return (r, fallos)
    }
    static func mirar(_ x: Señuelo) -> Señuelo.Como {
        guard let s = datosDeArchivo(x.ruta) else { return errno == ENOENT ? .falta : .bien }  // sin permiso no se sabe: no es una alarma
        guard s.st_mode & S_IFMT == S_IFREG, [texto, textoViejo].contains(where: { $0.utf8.count == Int(s.st_size) }) else { return .cambiado }
        guard let d = FileManager.default.contents(atPath: x.ruta) else { return .bien }
        return SHA256.hash(data: d).hexa == x.huella ? .bien : .cambiado
    }
    /// Quita los que siguen intactos. Los que cambiaron se quedan donde están.
    static func quitar(_ x: [Señuelo]) -> [Señuelo] {
        x.compactMap { s in
            var y = s
            y.como = mirar(s)
            if y.como == .bien { return unlink(s.ruta) == 0 ? nil : y }
            return y.como == .falta ? nil : y
        }
    }
}

// MARK: - Guardia

/// Trabaja en sus propias colas, con la prioridad más baja: nunca retrasa la vigilancia.
final class Guardia {
    private struct Guardado: Codable {
        var ajustes = AjustesGuardia(), listas: [String: FichaLista] = [:], coincidencias: [Coincidencia] = [], incidentes: [Incidente] = [], señuelos: [Señuelo] = [], cache: [String: Analizado] = [:]
    }
    private let carpeta: URL, archivo: URL, listas: Listas, candado = NSLock(), conRed: Bool
    let llavero: Llavero
    private var g = Guardado(), foto_ = FotoGuardia(), reputacion = Reputacion(), buscador: Buscador?, version = "", huellas: TablaHuellas?
    private let colaListas = DispatchQueue(label: "guardia.listas", qos: .background), colaArchivos = DispatchQueue(label: "guardia.archivos", qos: .background), colaHechos = DispatchQueue(label: "guardia.hechos", qos: .utility)
    private var analizando = false, mirando = false, ultimoRepaso = Date.distantPast, ultimaMirada = Date.distantPast, cancelar = false, arrancada = false, hechosDe: [String: (HechosArchivo, Date)] = [:], ultimo: (Estado, Memoria)?
    var alCambiar: () -> Void = {}

    init(carpeta: URL, conRed: Bool = true, listas: Listas? = nil, llavero: Llavero = Llavero()) {
        self.carpeta = carpeta; archivo = carpeta.appendingPathComponent("proteccion.json"); self.conRed = conRed; self.llavero = llavero
        self.listas = listas ?? Listas(carpeta: carpeta.appendingPathComponent("Listas"))
    }
    private func con<T>(_ f: () -> T) -> T { candado.lock(); defer { candado.unlock() }; return f() }

    func arrancar() {
        if let d = try? Data(contentsOf: archivo), let x = try? JSONDecoder().decode(Guardado.self, from: d) { con { g = x } }
        con { arrancada = true; foto_.hayClave = llavero.hay }
        colaListas.async { [self] in cargar(); actualizarSiToca() }
    }
    /// Copia de lo que hay ahora, para la interfaz y los avisos.
    func foto() -> FotoGuardia {
        con {
            var f = foto_
            f.ajustes = g.ajustes; f.coincidencias = g.coincidencias.sorted { $0.fecha > $1.fecha }; f.incidentes = g.incidentes.sorted { $0.fecha > $1.fecha }; f.señuelos = g.señuelos
            f.listas = Dictionary(uniqueKeysWithValues: Lista.allCases.map { ($0, g.listas[$0.rawValue] ?? FichaLista()) })
            f.analizados = g.cache.count
            return f
        }
    }
    private func guardar() {
        guard con({ arrancada }), let d = try? JSONEncoder().encode(con { g }) else { return }
        try? d.write(to: archivo, options: .atomic)
        chmod(archivo.path, 0o600)
    }

    // MARK: Reglas y listas

    private func cargar() {
        let a = con { g.ajustes }
        var juegos: [JuegoLeido] = [], v: [String] = ["m1"]
        if a.reglasElastic, let d = try? Data(contentsOf: listas.archivo("elastic.yar")), let j = try? leerReglas(d, fuente: "Elastic") { juegos.append(j); v.append("e\(d.count).\(con { g.listas["elastic"]?.fecha?.timeIntervalSince1970 ?? 0 })") }
        var mac = (0, 0)
        if a.reglasMac {
            // La copia actualizada primero; si no está o no se deja leer, la que viene con el sistema.
            let sitios = ["/private/var/protected/xprotect/XProtect.bundle", "/Library/Apple/System/Library/CoreServices/XProtect.bundle"].map { $0 + "/Contents/Resources/" }
            for n in ["XProtect.yara", "XPScripts.yr"] {
                for s in sitios {
                    guard let d = try? Data(contentsOf: URL(fileURLWithPath: s + n)), let j = try? leerReglas(d, fuente: "macOS"), !j.reglas.isEmpty else { continue }
                    juegos.append(j); mac.0 += j.reglas.filter { !$0.privada }.count; mac.1 += j.descartadas.count
                    v.append("x\(d.count).\(datosDeArchivo(s + n)?.st_mtimespec.tv_sec ?? 0)")
                    break
                }
            }
        }
        if !Buscador.cabe(juegos) { juegos = Array(juegos.prefix(1)) }
        let b = juegos.isEmpty ? nil : Buscador(juegos), r = Reputacion(listas), h = TablaHuellas(listas.archivo("huellas.bin"))
        con { buscador = b; version = v.joined(separator: "/"); reputacion = r; huellas = h; foto_.reglasMac = mac; ultimoRepaso = .distantPast }
        alCambiar()
    }

    private func actualizarSiToca() {
        guard conRed else { return }
        for l in Lista.allCases where con({ g.ajustes.activa(l) }) {
            let f = con { g.listas[l.rawValue] ?? FichaLista() }
            if l.necesitaClave, !con({ foto_.hayClave }) { continue }
            // Tras un fallo se espera también un día: así nunca se insiste al servidor.
            if Date().timeIntervalSince(f.intento ?? .distantPast) >= l.cada || (f.fecha == nil && Date().timeIntervalSince(f.intento ?? .distantPast) >= 86400) { bajar(l) }
        }
    }
    private func bajar(_ l: Lista) {
        _ = con { foto_.actualizando.insert(l) }
        alCambiar()
        var f = con { g.listas[l.rawValue] ?? FichaLista() }
        f.intento = Date()
        con { g.listas[l.rawValue] = f }
        guardar()  // antes de pedir nada: aunque se cierre la app, no se pide dos veces el mismo día
        do {
            let clave = l.necesitaClave ? llavero.leer() ?? "" : ""
            let (n, d) = try listas.actualizar(l, clave: clave)
            f.fecha = Date(); f.entradas = n; f.descartadas = d; f.error = ""
        } catch { f.error = error.localizedDescription }
        con { g.listas[l.rawValue] = f; foto_.actualizando.remove(l) }
        guardar()
        cargar()
    }
    /// A petición de la persona. Respeta el tope de una al día.
    func actualizarYa() { colaListas.async { [self] in actualizarSiToca() } }

    func ponerClave(_ c: String) -> Bool {
        let ok = c.isEmpty ? { llavero.borrar(); return true }() : Llavero.valida(c) && llavero.guardar(c)
        if ok {
            con {
                foto_.hayClave = llavero.hay
                for l in Lista.allCases where l.necesitaClave && g.listas[l.rawValue]?.fecha == nil { g.listas[l.rawValue] = nil }  // con otra clave se puede probar ya
            }
            colaListas.async { [self] in actualizarSiToca() }
            alCambiar()
        }
        return ok
    }

    func ajustar(_ a: AjustesGuardia) {
        let antes = con { () -> AjustesGuardia in let x = g.ajustes; g.ajustes = a; if !a.descargas { foto_.avisoDescargas = "" }; return x }
        guardar()
        alCambiar()
        if antes != a { colaListas.async { [self] in cargar(); actualizarSiToca() } }
    }

    // MARK: Conexiones

    /// Qué conexiones están en una lista. Todo se compara aquí.
    func malas(_ cs: [Conexion]) -> [String: String] {
        let (r, a) = con { (reputacion, g.ajustes) }
        var m: [String: String] = [:], vistas: [String: String] = [:]
        for c in cs where c.alcance == .internet {
            let k = "\(c.ip)|\(c.puerto)"
            if let t = vistas[k] { if !t.isEmpty { m[c.id] = t }; continue }
            let x = r.mirar(c.ip, c.puerto).flatMap { a.activa($0.lista) ? $0 : nil }
            let fecha = x.flatMap { y in con { g.listas[y.lista.rawValue]?.fecha } }
            let t = x.map { "\($0.lista.nombre)" + (fecha.map { " del " + fechaCorta($0) } ?? "") + ", \($0.detalle)" } ?? ""
            vistas[k] = t
            if !t.isEmpty { m[c.id] = t }
        }
        con { foto_.malas = m }
        return m
    }

    // MARK: Cada revisión

    func ver(_ e: Estado, _ m: Memoria) {
        let ahora = Date()
        let (repaso, mirada) = con { () -> (Bool, Bool) in
            ultimo = (e, m)
            let r = ahora.timeIntervalSince(ultimoRepaso) >= 60 && !analizando, k = ahora.timeIntervalSince(ultimaMirada) >= 15 && !mirando
            if r { ultimoRepaso = ahora; analizando = true }
            if k { ultimaMirada = ahora; mirando = true }
            return (r, k)
        }
        if repaso { colaArchivos.async { [self] in repasar(e); con { analizando = false } }; colaListas.async { [self] in actualizarSiToca() } }
        if mirada { colaHechos.async { [self] in mirarHechos(e, m, ahora); con { mirando = false } } }
    }

    // MARK: Análisis

    private func rutasDeSiempre(_ e: Estado) -> [String] {
        var r: [String] = e.procesos.filter { !$0.zombi && $0.firma.tipo != .apple && $0.firma.tipo != .pendiente }.map(\.ruta)
        for i in e.inicio {
            if i.firma.tipo != .apple { r.append(i.programa) }
            if i.interprete { r += i.orden.split(separator: " ").map(String.init).filter { $0.hasPrefix("/") && $0 != i.programa } }  // el script que ejecuta
        }
        var vistos: Set<String> = []
        // Las carpetas protegidas harían preguntar a macOS.
        return r.filter { x in x.hasPrefix("/") && !enCarpetaProtegida(x) && !carpetasDelSistema.contains(where: { x.lowercased().hasPrefix($0) }) && vistos.insert(x).inserted }
    }

    private func repasar(_ e: Estado) {
        let a = con { g.ajustes }
        guard con({ buscador != nil || huellas != nil }) else { return }
        var rutas = a.analisis ? rutasDeSiempre(e) : []
        if a.descargas {
            let d = NSHomeDirectory() + "/Downloads"
            do {
                let n = try FileManager.default.contentsOfDirectory(atPath: d)
                rutas += n.prefix(3000).flatMap { x -> [String] in
                    let r = d + "/" + x
                    return datosDeArchivo(r).map { $0.st_mode & S_IFMT == S_IFDIR } == true ? Array(archivosDentro(r, tope: 300)) : [r]
                }
                con { foto_.avisoDescargas = "" }
            } catch { con { foto_.avisoDescargas = "macOS no deja leer Descargas. Permítelo en Ajustes del Sistema > Privacidad y seguridad > Archivos y carpetas." } }
        }
        _ = analizar(rutas, despacio: true)
        olvidarBorrados()
    }

    private func archivosDentro(_ r: String, tope: Int) -> [String] {
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: r), includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        var s: [String] = []
        for case let u as URL in en { if s.count >= tope || con({ cancelar }) { break }; if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { s.append(u.path) } }
        return s
    }

    /// Devuelve cuántos se leyeron, cuántos se saltaron y las coincidencias.
    private func analizar(_ rutas: [String], despacio: Bool) -> (Int, Int, Int) {
        var leidos = 0, saltados = 0, casan = 0, cambio = false
        for (i, r) in rutas.enumerated() {
            if con({ cancelar }) { break }
            let (b, v, h, usaHuellas) = con { (buscador, version, huellas, g.ajustes.bazaar && huellas != nil) }
            guard let s = archivoAnalizable(r) else { saltados += 1; continue }
            var x = con { g.cache[r] }
            if x?.sello != selloDeArchivo(s) || x?.version != v || (usaHuellas && x?.huella.isEmpty == true && s.st_size <= topeHuella) {
                if despacio {
                    let p = motivoDePausa()
                    if con({ () -> Bool in let c = foto_.pausa != p; foto_.pausa = p; return c }) { alCambiar() }
                    if !p.isEmpty { break }  // se retoma en el próximo repaso
                }
                if !despacio, i % 20 == 0 { con { foto_.tarea = "Analizando \(i + 1) de \(rutas.count)…" }; alCambiar() }
                let t = Date()
                x = analizarArchivo(r, b, version: v, conHuella: usaHuellas)
                leidos += 1; cambio = true
                if s.st_size > topeAnalisis { saltados += 1 }
                if despacio { usleep(UInt32(min(Date().timeIntervalSince(t) * 4, 5) * 1_000_000) + 2000) }  // como mucho una quinta parte de un núcleo
            }
            guard let x else { saltados += 1; continue }
            var motivos = x.reglas
            if usaHuellas, !x.huella.isEmpty, h!.contiene(x.huella) { motivos.append("MalwareBazaar: misma huella SHA-256") }
            if !motivos.isEmpty { casan += 1 }
            con {
                if g.cache.count > 30_000 { g.cache.removeAll() }
                g.cache[r] = x
                let ya = g.coincidencias.firstIndex { $0.ruta == r }
                if motivos.isEmpty { if let ya { g.coincidencias.remove(at: ya); cambio = true } }
                else if ya == nil || g.coincidencias[ya!].sello != x.sello || g.coincidencias[ya!].motivos != motivos {
                    if let ya { g.coincidencias.remove(at: ya) }
                    g.coincidencias.append(Coincidencia(ruta: r, sello: x.sello, motivos: motivos)); cambio = true
                }
            }
        }
        con { foto_.saltados = saltados; foto_.tarea = "" }
        if cambio { guardar(); alCambiar() }
        return (leidos, saltados, casan)
    }
    /// Lo que ya no está en su sitio, por ejemplo porque se puso en cuarentena, deja de avisar.
    private func olvidarBorrados() {
        let ya = con { g.coincidencias.filter { !enCarpetaProtegida($0.ruta) && faltaArchivo($0.ruta) }.map(\.ruta) }
        if !ya.isEmpty { con { g.coincidencias.removeAll { ya.contains($0.ruta) } }; guardar(); alCambiar() }
    }

    /// Un archivo o una carpeta que eligió la persona.
    func analizarElegido(_ u: URL, fin: ((Int, Int, Int) -> Void)? = nil) {
        con { cancelar = false; foto_.tarea = "Preparando el análisis…"; foto_.resumen = "" }
        alCambiar()
        DispatchQueue.global(qos: .utility).async { [self] in
            let dir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, tope = 50_000
            let rutas = dir ? archivosDentro(u.path, tope: tope) : [u.path]
            let r = analizar(rutas, despacio: false)
            con {
                foto_.resumen = (cancelar ? "Análisis detenido. " : "") + "\(u.lastPathComponent): \(rutas.count == 1 ? "1 archivo" : "\(rutas.count) archivos"), "
                    + (r.2 == 0 ? "sin coincidencias" : r.2 == 1 ? "1 coincidencia" : "\(r.2) coincidencias") + (r.1 > 0 ? ". \(r.1) no se analizaron enteros: vacíos, muy grandes, en iCloud o sin permiso" : "")
                    + (rutas.count == tope ? ". Se paró en \(tope) archivos" : "") + "."
                cancelar = false
            }
            alCambiar()
            fin?(r.0, r.1, r.2)
        }
    }
    func detener() { con { cancelar = true } }

    // MARK: Hechos: comportamiento y señuelos

    private func hechos(_ ruta: String) -> HechosArchivo {
        if let x = con({ hechosDe[ruta] }), Date().timeIntervalSince(x.1) < 120 { return x.0 }
        guard ruta.hasPrefix("/"), !enCarpetaProtegida(ruta) else { return HechosArchivo() }
        let h = HechosArchivo(descarga: fechaDeDescarga(ruta) ?? fechaDeDescarga(appDe(ruta)), creado: nacimiento(ruta))
        con { if hechosDe.count > 3000 { hechosDe.removeAll() }; hechosDe[ruta] = (h, Date()) }
        return h
    }
    private func linea(_ p: Proceso, _ e: Estado, _ m: Memoria) -> [Suceso] {
        reconstruir(p, e, destinos: Array(m.destinos.values), acciones: m.acciones, hechos: hechos, abiertos: archivosAbiertos, cercanos: cambiosCercanos)
    }

    private func mirarHechos(_ e: Estado, _ m: Memoria, _ ahora: Date) {
        var cambio = false
        if con({ g.ajustes.comportamiento }) {
            for p in e.procesos where p.mio && !(p.v.marcado && p.v.clase != .sospechoso) {
                let s = señalesDe(p, e, ahora: ahora, hechos: hechos)
                guard let n = juzgar(s) else { continue }
                let clave = "comportamiento|" + identidad(p.ruta, p.nombre), previo = con { g.incidentes.first { $0.clave == clave } }
                let señales = Señal.allCases.filter(s.contains).map(\.rawValue)
                // Mientras siga en marcha se suma lo nuevo una vez por minuto.
                if let previo, previo.señales == señales, ahora.timeIntervalSince(previo.sucesos.last?.fecha ?? .distantPast) < 60 { continue }
                let nuevo = Incidente(clave: clave, programa: p.nombre, ruta: p.ruta, nivel: min(n, previo?.nivel ?? n), señales: Array(NSOrderedSet(array: (previo?.señales ?? []) + señales)) as! [String],
                                      fecha: previo?.fecha ?? ahora, sucesos: sumar(previo?.sucesos ?? [], linea(p, e, m)), sospechosos: [p.pid])
                if nuevo != previo { poner(nuevo); cambio = true }
            }
        }
        for s in con({ g.señuelos }) where s.como == .bien {
            let como = Señuelos.mirar(s)
            guard como != .bien else { continue }
            let quien = sospechosos(e, ahora)
            con { if let i = g.señuelos.firstIndex(where: { $0.ruta == s.ruta }) { g.señuelos[i].como = como } }
            let que = como == .falta ? "Desapareció o cambió de nombre" : "Cambió el contenido de"
            poner(Incidente(clave: "senuelo|" + s.ruta, programa: (s.ruta as NSString).lastPathComponent, ruta: s.ruta, nivel: .alta, señales: ["\(que) un archivo señuelo. Si no fuiste tú, un programa puede estar cambiando tus archivos."], fecha: ahora,
                            sucesos: ([Suceso(fecha: ahora, tipo: .archivo, texto: "\(que) \((s.ruta as NSString).lastPathComponent)")]
                                      + quien.map { Suceso(fecha: $0.inicio > 0 ? hora($0.inicio) : ahora, tipo: .programa, texto: "\($0.nombre) (PID \($0.pid)) estaba en marcha", posible: true) }).sorted { $0.fecha < $1.fecha }, sospechosos: quien.map(\.pid)))
            cambio = true
        }
        if cambio { guardar(); alCambiar() }
    }
    /// macOS no dice quién cambió un archivo. Se proponen los menos fiables, los recién abiertos y los que más trabajan.
    private func sospechosos(_ e: Estado, _ ahora: Date) -> [Proceso] {
        func nota(_ p: Proceso) -> Double { (p.firma.sinIdentidad ? 100 : 0) + (p.inicio > 0 && ahora.timeIntervalSince(hora(p.inicio)) < 900 ? 50 : 0) + min(p.cpu, 100) / 2 }
        return Array(e.procesos.filter { motivoBloqueo(pid: $0.pid, ruta: $0.ruta, uid: $0.uid) == nil && $0.firma.tipo != .apple && !$0.zombi }.sorted { nota($0) > nota($1) }.prefix(6))
    }
    private func poner(_ i: Incidente) {
        con {
            g.incidentes.removeAll { $0.clave == i.clave }
            g.incidentes.append(i)
            if g.incidentes.count > 40 { g.incidentes.sort { $0.fecha > $1.fecha }; g.incidentes.removeLast(g.incidentes.count - 40) }
        }
    }

    /// Línea de tiempo de un programa cualquiera, a petición de la persona.
    func pedirLinea(_ p: Proceso, fin: @escaping (String) -> Void) {
        colaHechos.async { [self] in
            guard let (e, m) = con({ ultimo }) else { return }
            let clave = "comportamiento|" + identidad(p.ruta, p.nombre), previo = con { g.incidentes.first { $0.clave == clave } }
            let s = Señal.allCases.filter(señalesDe(p, e, ahora: Date(), hechos: hechos).contains).map(\.rawValue)
            poner(Incidente(clave: clave, programa: p.nombre, ruta: p.ruta, nivel: previo?.nivel ?? .baja, señales: previo?.señales ?? s, fecha: previo?.fecha ?? Date(), sucesos: sumar(previo?.sucesos ?? [], linea(p, e, m)),
                            pedido: previo?.pedido ?? true, sospechosos: [p.pid]))
            guardar(); alCambiar(); fin(clave)
        }
    }
    func quitarIncidente(_ clave: String) { con { g.incidentes.removeAll { $0.clave == clave } }; guardar(); alCambiar() }

    /// Solo se llama después de la confirmación, con la lista de archivos a la vista.
    func ponerSeñuelos(_ si: Bool, rutas: [String] = Señuelos.planeados()) -> Resultado {
        if si {
            let ya = Set(con { g.señuelos.filter { $0.como == .bien }.map(\.ruta) })
            let (n, fallos) = Señuelos.crear(rutas.filter { !ya.contains($0) })
            con { g.señuelos.removeAll { x in n.contains { $0.ruta == x.ruta } }; g.señuelos += n }
            guardar(); alCambiar()
            return Resultado(ok: fallos.isEmpty && !n.isEmpty, texto: "\(n.count == 1 ? "1 archivo señuelo creado" : "\(n.count) archivos señuelo creados")." + (fallos.isEmpty ? "" : " No se pudo: " + fallos.joined(separator: "; ") + "."))
        }
        let antes = con { g.señuelos }, quedan = Señuelos.quitar(antes)
        con { g.señuelos = quedan }
        guardar(); alCambiar()
        return Resultado(ok: quedan.isEmpty, texto: quedan.isEmpty ? "Archivos señuelo quitados." : "\(quedan.count == 1 ? "1 señuelo no se quitó porque cambió" : "\(quedan.count) señuelos no se quitaron porque cambiaron"). Revísalo antes de borrarlo tú.")
    }
    func olvidarSeñuelo(_ ruta: String) { con { g.señuelos.removeAll { $0.ruta == ruta }; g.incidentes.removeAll { $0.clave == "senuelo|" + ruta } }; guardar(); alCambiar() }
}

// MARK: - Asuntos por revisar

func hallazgosDeGuardia(_ e: Estado) -> [Hallazgo] {
    let f = e.guardia
    var h: [Hallazgo] = f.coincidencias.map {
        Hallazgo(id: "malware:\($0.ruta)|\($0.sello)", nivel: .alta, titulo: "\($0.nombre) coincide con malware conocido", detalle: $0.ruta + "\n" + $0.motivos.joined(separator: "\n"),
                 consejo: "Puede ser una falsa alarma, pero no lo abras hasta comprobarlo. Con ⋯ puedes ponerlo en cuarentena, y se puede restaurar.", clave: "archivo|" + $0.ruta)
    }
    var ya: Set<String> = []
    for c in e.conexiones { if let t = f.malas[c.id], ya.insert("\(c.ruta)|\(c.ip)").inserted {
        h.append(Hallazgo(id: "lista:\(identidad(c.ruta, c.programa)):\(c.ip)", nivel: .alta, titulo: "\(c.programa) se conecta a una dirección de una lista de amenazas", detalle: "\(c.ip):\(c.puerto)\n\(t)",
                          consejo: "Las listas también se equivocan. Si no reconoces el programa, ciérralo con ⋯ y analiza su archivo.", clave: c.claveMarca))
    } }
    h += f.incidentes.filter { !$0.pedido }.map {
        Hallazgo(id: $0.clave.replacingOccurrences(of: "|", with: ":", options: [], range: $0.clave.range(of: "|")), nivel: $0.nivel, titulo: $0.clave.hasPrefix("senuelo|") ? "Un archivo señuelo ha cambiado" : "\($0.programa) se comporta de forma sospechosa",
                 detalle: $0.ruta + "\n" + $0.señales.joined(separator: "\n"), consejo: $0.clave.hasPrefix("senuelo|") ? "Mira en Protección qué programas estaban en marcha. Puedes pausarlos mientras lo compruebas." : "Mira su línea de tiempo en Protección. Ninguna de estas señales prueba nada por separado.", clave: "incidente|" + $0.clave)
    }
    return h
}
