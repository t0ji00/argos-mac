import CryptoKit
import Foundation
import Security

// Listas y reglas que se descargan enteras y se comparan aquí. Nunca se envía ninguna dirección, huella, nombre ni archivo.

enum Lista: String, CaseIterable, Codable, Identifiable {
    case elastic, spamhaus, bazaar, threatfox
    var id: String { rawValue }
    var nombre: String { ["elastic": "Reglas de Elastic para macOS", "spamhaus": "Spamhaus DROP", "bazaar": "MalwareBazaar", "threatfox": "ThreatFox"][rawValue]! }
    var sirve: String {
        switch self {
        case .elastic: return "Reglas para reconocer malware conocido de macOS dentro de un archivo."
        case .spamhaus: return "Redes enteras controladas por delincuentes, para comparar tus conexiones."
        case .bazaar: return "Huellas de archivos de malware, para comparar los de tu Mac."
        case .threatfox: return "Direcciones y puertos usados por malware, para comparar tus conexiones."
        }
    }
    var credito: String {
        switch self {
        case .elastic: return "© Elasticsearch B.V. Elastic License 2.0. Se guardan sin modificar, junto a su licencia."
        case .spamhaus: return "© The Spamhaus Project SLU."
        case .bazaar, .threatfox: return "abuse.ch. Gratis para uso no comercial."
        }
    }
    var web: String {
        ["elastic": "https://github.com/elastic/protections-artifacts", "spamhaus": "https://www.spamhaus.org/blocklists/do-not-route-or-peer/",
         "bazaar": "https://bazaar.abuse.ch", "threatfox": "https://threatfox.abuse.ch"][rawValue]!
    }
    var necesitaClave: Bool { self == .bazaar || self == .threatfox }
    /// Como mucho una descarga al día. Las reglas cambian poco: una vez por semana.
    var cada: TimeInterval { self == .elastic ? 7 * 86400 : 86400 }
}

struct FichaLista: Codable, Equatable {
    var fecha: Date?, intento: Date?, entradas = 0, descartadas = 0, error = ""
}

// MARK: - Descarga

/// Solo HTTPS, sin salir del servidor pedido, con tope de tamaño y sin guardar nada en cachés: la dirección puede llevar la clave.
final class Descargador: NSObject, URLSessionDownloadDelegate {
    private let tope: Int64, espera = DispatchSemaphore(value: 0), servidor: String
    private var destino: URL?, fallo: String?
    private init(_ tope: Int64, _ servidor: String) { self.tope = tope; self.servidor = servidor }

    /// El error nunca lleva la dirección.
    static func bajar(_ u: String, tope: Int64, clave: String = "") throws -> URL {
        guard let url = URL(string: u.replacingOccurrences(of: "{clave}", with: clave)), url.scheme == "https", let h = url.host else { throw Fallo("dirección no válida") }
        let d = Descargador(tope, h), c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 900
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        c.httpAdditionalHeaders = ["User-Agent": "Argos"]
        let s = URLSession(configuration: c, delegate: d, delegateQueue: nil)
        s.downloadTask(with: url).resume()
        d.espera.wait()
        s.invalidateAndCancel()
        guard d.fallo == nil, let r = d.destino else {
            if let r = d.destino { try? FileManager.default.removeItem(at: r) }
            throw Fallo(d.fallo ?? "no llegó nada")
        }
        return r
    }

    static func explicar(_ codigo: Int) -> String {
        switch codigo {
        case 401, 403: return "el servidor no acepta la clave o el acceso (\(codigo))"
        case 404: return "esa lista ya no está en esa dirección (404)"
        case 429: return "demasiadas descargas: se volverá a intentar mañana (429)"
        default: return "el servidor respondió \(codigo)"
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest q: URLRequest, completionHandler f: @escaping (URLRequest?) -> Void) {
        let vale = q.url?.scheme == "https" && q.url?.host == servidor
        if !vale { fallo = "el servidor manda a otra dirección, y no se sigue" }
        f(vale ? q : nil)
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite e: Int64) {
        if n > tope || e > tope { fallo = "es más grande de lo esperado"; t.cancel() }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        let codigo = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        guard codigo == 200 else { fallo = fallo ?? Self.explicar(codigo); return }
        let r = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-lista-" + UUID().uuidString)
        do { try FileManager.default.moveItem(at: u, to: r); destino = r } catch { fallo = "no se pudo guardar" }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e, fallo == nil { fallo = (e as? URLError)?.code == .notConnectedToInternet ? "no hay internet" : "no se pudo conectar (\((e as NSError).code))" }
        espera.signal()
    }
}

/// Descomprime a la salida estándar, sin crear archivos y con tope. `trozo` devuelve false para parar.
func descomprimir(_ zip: URL, _ patron: String, tope: Int, trozo: (Data) -> Bool) throws {
    let p = Process(), tubo = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    p.arguments = ["-p", zip.path, patron]
    p.standardOutput = tubo; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    try p.run()
    var total = 0, cortado = false
    while true {
        let d = tubo.fileHandleForReading.availableData
        if d.isEmpty { break }
        total += d.count
        if total > tope || !trozo(d) { cortado = true; p.terminate(); break }
    }
    p.waitUntilExit()
    if cortado { throw Fallo("el contenido es más grande de lo esperado") }
    guard p.terminationStatus == 0 else { throw Fallo("el archivo comprimido está dañado") }
}

// MARK: - Direcciones

struct IP: Equatable, Hashable {
    let alto: UInt64, bajo: UInt64, v4: Bool
    init?(_ t: String) {
        let s = t.components(separatedBy: "%")[0]
        var a = in_addr(), b = in6_addr()
        if inet_pton(AF_INET, s, &a) == 1 { alto = 0; bajo = UInt64(UInt32(bigEndian: a.s_addr)); v4 = true; return }
        guard inet_pton(AF_INET6, s, &b) == 1 else { return nil }
        let x = withUnsafeBytes(of: &b) { p in (p.loadUnaligned(as: UInt64.self).bigEndian, p.loadUnaligned(fromByteOffset: 8, as: UInt64.self).bigEndian) }
        if x.0 == 0, x.1 >> 32 == 0xFFFF { alto = 0; bajo = x.1 & 0xFFFF_FFFF; v4 = true; return }  // ::ffff:1.2.3.4
        alto = x.0; bajo = x.1; v4 = false
    }
}

struct Red: Equatable {
    let base: IP, bits: Int, texto: String
    init?(_ t: String) {
        let p = t.components(separatedBy: "/")
        guard p.count == 2, let b = IP(p[0]), let n = Int(p[1]), n >= 1, n <= (b.v4 ? 32 : 128) else { return nil }
        base = b; bits = n; texto = t
    }
    func contiene(_ x: IP) -> Bool {
        guard x.v4 == base.v4 else { return false }
        if x.v4 { return (x.bajo ^ base.bajo) >> UInt64(32 - bits) == 0 }
        if bits <= 64 { return (x.alto ^ base.alto) >> UInt64(64 - bits) == 0 }
        return x.alto == base.alto && (bits == 128 ? x.bajo == base.bajo : (x.bajo ^ base.bajo) >> UInt64(128 - bits) == 0)
    }
}

/// Una línea por red y una última con el recuento. Si no cuadra, la lista entera se da por dañada.
func interpretarDrop(_ d: Data, minimo: Int = 20) throws -> [Red] {
    var r: [Red] = [], anunciadas: Int?
    for l in d.split(separator: 10) where !l.allSatisfy({ $0 == 32 || $0 == 13 }) {
        guard let o = try? JSONSerialization.jsonObject(with: Data(l)) as? [String: Any] else { throw Fallo("la lista está dañada") }
        if o["type"] as? String == "metadata" { anunciadas = o["records"] as? Int; continue }
        guard let c = o["cidr"] as? String, let x = Red(c) else { throw Fallo("la lista está dañada") }
        // Una red enorme por error marcaría medio internet.
        guard x.bits >= (x.base.v4 ? 8 : 16) else { throw Fallo("la lista trae una red demasiado grande") }
        r.append(x)
    }
    guard let anunciadas, anunciadas == r.count else { throw Fallo("la lista está incompleta") }
    guard r.count >= minimo else { throw Fallo("la lista tiene muy pocas entradas") }
    return r
}

/// Direcciones con puerto de un CSV de ThreatFox. Solo se guarda eso.
func interpretarThreatFox(_ t: Data) -> Set<String> {
    var r: Set<String> = []
    for l in t.split(separator: 10) where l.first != 35 {
        let s = String(decoding: l, as: UTF8.self)
        guard s.contains("ip:port") else { continue }
        for c in s.components(separatedBy: ",") {
            let x = c.trimmingCharacters(in: CharacterSet(charactersIn: " \"\r"))
            guard let i = x.lastIndex(of: ":"), let p = Int(x[x.index(after: i)...]), (1...65535).contains(p), IP(String(x[..<i]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) != nil else { continue }
            r.insert(x)
            break
        }
    }
    return r
}

// MARK: - Huellas

struct Huella256: Hashable, Comparable {
    let a: UInt64, b: UInt64, c: UInt64, d: UInt64
    static func < (x: Huella256, y: Huella256) -> Bool { (x.a, x.b, x.c, x.d) < (y.a, y.b, y.c, y.d) }
    init?(hexa h: some Collection<UInt8>) {
        guard h.count == 64 else { return nil }
        var v: [UInt64] = [0, 0, 0, 0], i = 0
        for x in h {
            guard let n = Self.cifra(x) else { return nil }
            v[i / 16] = v[i / 16] << 4 | UInt64(n); i += 1
        }
        (a, b, c, d) = (v[0], v[1], v[2], v[3])
    }
    init(_ p: UnsafeRawPointer) {
        a = p.loadUnaligned(as: UInt64.self).bigEndian; b = p.loadUnaligned(fromByteOffset: 8, as: UInt64.self).bigEndian
        c = p.loadUnaligned(fromByteOffset: 16, as: UInt64.self).bigEndian; d = p.loadUnaligned(fromByteOffset: 24, as: UInt64.self).bigEndian
    }
    static func cifra(_ x: UInt8) -> UInt8? {
        switch x { case 48...57: return x - 48; case 97...102: return x - 87; case 65...70: return x - 55; default: return nil }
    }
}

/// La primera huella SHA-256 de cada línea de un CSV, leído a trozos.
struct LectorHuellas {
    private(set) var huellas: Set<Huella256> = []
    private var linea: [UInt8] = []
    mutating func leer(_ d: Data) {
        for x in d { if x == 10 { cerrar() } else if linea.count < 4096 { linea.append(x) } }
    }
    mutating func cerrar() {
        defer { linea.removeAll(keepingCapacity: true) }
        guard linea.first != 35 else { return }
        for c in linea.split(whereSeparator: { Huella256.cifra($0) == nil }) where c.count == 64 { if let h = Huella256(hexa: c) { huellas.insert(h); return } }
    }
}

/// Lista ordenada en un archivo de 32 bytes por entrada: se busca sin cargarla en memoria.
struct TablaHuellas {
    let datos: Data
    var cantidad: Int { datos.count / 32 }
    init?(_ u: URL) {
        guard let d = try? Data(contentsOf: u, options: .mappedIfSafe), !d.isEmpty, d.count % 32 == 0 else { return nil }
        datos = d
    }
    static func guardar(_ h: Set<Huella256>, en u: URL) throws {
        var d = Data(capacity: h.count * 32)
        for x in h.sorted() { for v in [x.a, x.b, x.c, x.d] { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } } }
        try d.write(to: u, options: .atomic); chmod(u.path, 0o600)
    }
    var todas: Set<Huella256> { datos.withUnsafeBytes { p in Set((0..<cantidad).map { Huella256(p.baseAddress! + $0 * 32) }) } }
    func contiene(_ hexa: String) -> Bool {
        guard let h = Huella256(hexa: Array(hexa.utf8)) else { return false }
        return datos.withUnsafeBytes { p in
            var a = 0, b = cantidad
            while a < b { let m = (a + b) / 2, x = Huella256(p.baseAddress! + m * 32); if x == h { return true }; if x < h { a = m + 1 } else { b = m } }
            return false
        }
    }
}

// MARK: - Clave de abuse.ch

/// Vive solo en el Llavero de macOS.
struct Llavero {
    var servicio = "local.monitor-seguridad.abuse.ch"
    private var base: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servicio, kSecAttrAccount as String: "Auth-Key"] }
    /// No la lee: así macOS no pregunta.
    var hay: Bool { SecItemCopyMatching(base.merging([kSecReturnAttributes as String: true]) { a, _ in a } as CFDictionary, nil) == errSecSuccess }
    func leer() -> String? {
        var r: CFTypeRef?
        guard SecItemCopyMatching(base.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// Solo letras, números y guiones: la clave va dentro de una dirección web.
    static func valida(_ c: String) -> Bool { (16...128).contains(c.count) && c.utf8.allSatisfy { Lista_esClave($0) } }
    func guardar(_ c: String) -> Bool {
        borrar()
        return SecItemAdd(base.merging([kSecValueData as String: Data(c.utf8), kSecAttrLabel as String: "Argos: clave de abuse.ch"]) { a, _ in a } as CFDictionary, nil) == errSecSuccess
    }
    func borrar() { SecItemDelete(base as CFDictionary) }
}
private func Lista_esClave(_ x: UInt8) -> Bool { (48...57).contains(x) || (65...90).contains(x) || (97...122).contains(x) || x == 45 || x == 95 }

// MARK: - Carpeta de listas

/// Lo descargado, comprobado y listo. Una descarga que no pasa la comprobación no toca la última buena.
struct Listas {
    let carpeta: URL
    var bajar: (String, Int64, String) throws -> URL = { try Descargador.bajar($0, tope: $1, clave: $2) }
    func archivo(_ n: String) -> URL { carpeta.appendingPathComponent(n) }

    private func poner(_ d: Data, _ n: String) throws {
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try d.write(to: archivo(n), options: .atomic); chmod(archivo(n).path, 0o600)
    }

    /// Entradas y descartadas. Lanza `Fallo`, siempre sin la dirección ni la clave.
    func actualizar(_ l: Lista, clave: String) throws -> (Int, Int) {
        let fm = FileManager.default
        if l.necesitaClave, clave.isEmpty { throw Fallo("Falta la clave") }
        func traer(_ u: String, _ mb: Int64) throws -> URL { try bajar(u, mb * 1_048_576, clave) }
        switch l {
        case .elastic:
            let z = try traer("https://codeload.github.com/elastic/protections-artifacts/zip/refs/heads/main", 60)
            defer { try? fm.removeItem(at: z) }
            var reglas = Data(), licencia = Data()
            try descomprimir(z, "*/yara/rules/MacOS_*.yar", tope: 20_000_000) { reglas += $0; return true }
            try descomprimir(z, "*/LICENSE.txt", tope: 200_000) { licencia += $0; return true }
            let j = try leerReglas(reglas, fuente: "Elastic")
            guard j.reglas.count >= 20, j.reglas.count > j.descartadas.count, Buscador.cabe([j]), !licencia.isEmpty else { throw Fallo("las reglas no tienen el formato esperado") }
            try poner(licencia, "elastic-LICENSE.txt")
            try poner(reglas, "elastic.yar")
            return (j.reglas.count, j.descartadas.count)
        case .spamhaus:
            var partes: [(Data, String)] = [], n = 0
            for v in ["v4", "v6"] {
                let u = try traer("https://www.spamhaus.org/drop/drop_\(v).json", 5)
                defer { try? fm.removeItem(at: u) }
                let d = try Data(contentsOf: u)
                n += try interpretarDrop(d).count
                partes.append((d, "drop_\(v).json"))  // con su línea de derechos y fecha
            }
            for (d, n) in partes { try poner(d, n) }
            return (n, 0)
        case .bazaar:
            var h = LectorHuellas()
            let previa = TablaHuellas(archivo("huellas.bin"))
            // La primera vez, la lista completa; después, las de los últimos dos días, que se suman.
            if previa == nil, let z = try? traer("https://mb-api.abuse.ch/v2/files/exports/{clave}/full.csv.zip", 500) {
                defer { try? fm.removeItem(at: z) }
                try descomprimir(z, "*.csv", tope: 4_000_000_000) { h.leer($0); return h.huellas.count < 5_000_000 }
            } else {
                let u = try traer("https://mb-api.abuse.ch/v2/files/exports/{clave}/recent.csv", 50)
                defer { try? fm.removeItem(at: u) }
                h.leer(try Data(contentsOf: u))
            }
            h.cerrar()
            guard h.huellas.count >= 10 else { throw Fallo("la lista no tiene el formato esperado") }
            let todas = h.huellas.union(previa?.todas ?? [])
            try fm.createDirectory(at: carpeta, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try TablaHuellas.guardar(todas, en: archivo("huellas.bin"))
            return (todas.count, 0)
        case .threatfox:
            let z = try traer("https://threatfox-api.abuse.ch/v2/files/exports/{clave}/full.csv.zip", 100)
            defer { try? fm.removeItem(at: z) }
            var d = Data()
            try descomprimir(z, "*.csv", tope: 400_000_000) { d += $0; return true }
            let r = interpretarThreatFox(d)
            guard r.count >= 10 else { throw Fallo("la lista no tiene el formato esperado") }
            try poner(Data(r.sorted().joined(separator: "\n").utf8), "threatfox.txt")
            return (r.count, 0)
        }
    }
}

/// Compara direcciones con las listas que ya están en el disco.
struct Reputacion {
    var redes: [Red] = [], pares: Set<String> = []
    init() {}
    init(_ l: Listas) {
        for v in ["v4", "v6"] { redes += (try? Data(contentsOf: l.archivo("drop_\(v).json"))).flatMap { try? interpretarDrop($0) } ?? [] }
        pares = Set((try? String(contentsOf: l.archivo("threatfox.txt"), encoding: .utf8))?.components(separatedBy: "\n") ?? [])
    }
    func mirar(_ ip: String, _ puerto: Int) -> (lista: Lista, detalle: String)? {
        guard let x = IP(ip) else { return nil }
        if pares.contains("\(ip):\(puerto)") || (!x.v4 && pares.contains("[\(ip)]:\(puerto)")) { return (.threatfox, "misma dirección y puerto") }
        return redes.first { $0.contiene(x) }.map { (.spamhaus, "dentro de la red \($0.texto)") }
    }
}
