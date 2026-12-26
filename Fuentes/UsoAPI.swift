import Darwin
import Foundation

// Conexiones de los agentes con servicios de internet. Se comparan direcciones: no se ve el contenido ni se descifra nada.

struct ServicioConocido { let nombre: String, familia: String, hosts: [String]; var inversos: [String] = [] }

let serviciosConocidos: [ServicioConocido] = [
    ServicioConocido(nombre: "Claude (Anthropic)", familia: "Anthropic", hosts: ["api.anthropic.com", "claude.ai", "platform.claude.com"], inversos: ["anthropic.com"]),
    ServicioConocido(nombre: "OpenAI", familia: "OpenAI", hosts: ["api.openai.com", "chatgpt.com"], inversos: ["openai.com"]),
    ServicioConocido(nombre: "Gemini", familia: "Google", hosts: ["generativelanguage.googleapis.com", "cloudcode-pa.googleapis.com"]),
    ServicioConocido(nombre: "YouTube", familia: "Google", hosts: ["www.youtube.com", "youtube.googleapis.com"], inversos: ["youtube.com", "googlevideo.com"]),
    ServicioConocido(nombre: "Google", familia: "Google", hosts: ["www.googleapis.com", "oauth2.googleapis.com", "www.google.com"], inversos: ["1e100.net", "google.com", "googleapis.com"]),
    ServicioConocido(nombre: "ElevenLabs", familia: "ElevenLabs", hosts: ["api.elevenlabs.io"], inversos: ["elevenlabs.io"]),
    ServicioConocido(nombre: "Meta (Facebook e Instagram)", familia: "Meta", hosts: ["graph.facebook.com", "graph-video.facebook.com", "rupload.facebook.com", "graph.instagram.com"], inversos: ["facebook.com", "fbcdn.net", "instagram.com"]),
    ServicioConocido(nombre: "TikTok", familia: "TikTok", hosts: ["open.tiktokapis.com", "www.tiktok.com"], inversos: ["tiktokcdn.com", "tiktokapis.com"]),
    ServicioConocido(nombre: "GitHub", familia: "GitHub", hosts: ["github.com", "api.github.com", "codeload.github.com", "api.githubcopilot.com"], inversos: ["github.com"]),
    ServicioConocido(nombre: "Hugging Face", familia: "Hugging Face", hosts: ["huggingface.co"]),
    ServicioConocido(nombre: "Mistral", familia: "Mistral", hosts: ["api.mistral.ai"]),
    ServicioConocido(nombre: "OpenRouter", familia: "OpenRouter", hosts: ["openrouter.ai"]),
    ServicioConocido(nombre: "npm", familia: "npm", hosts: ["registry.npmjs.org"]),
    ServicioConocido(nombre: "Kick", familia: "Kick", hosts: ["kick.com", "api.kick.com"]),
    ServicioConocido(nombre: "Twitch", familia: "Twitch", hosts: ["api.twitch.tv", "gql.twitch.tv"], inversos: ["twitch.tv", "ttvnw.net"])]

enum Certeza: String, Codable { case probable = "Probable", varios = "Varios posibles", sin = "Sin identificar" }
struct Identificado: Equatable { var texto: String, certeza: Certeza, servicios: [String] = [] }

/// Direcciones de los servicios, según el DNS del sistema. Se acumulan durante un día porque cambian.
struct Directorio {
    var porIP: [String: [String: Date]] = [:], familias: [String: String] = [:]
    mutating func poner(_ servicio: String, _ familia: String, _ ips: [String], _ d: Date) { familias[servicio] = familia; for i in ips { porIP[i, default: [:]][servicio] = d } }
    mutating func limpiar(_ d: Date) { porIP = porIP.compactMapValues { let x = $0.filter { $0.value > d.addingTimeInterval(-86400) }; return x.isEmpty ? nil : x } }

    /// Que coincida una dirección nunca es seguro: varios servicios pueden compartirla.
    func identificar(_ ip: String, host: String) -> Identificado {
        let s = (porIP[ip]?.keys).map { $0.sorted() } ?? []
        if s.count == 1 { return Identificado(texto: s[0], certeza: .probable, servicios: s) }
        if s.count > 1 {
            let f = Set(s.map { familias[$0] ?? $0 })
            return Identificado(texto: f.count == 1 ? f.first! + " (varios servicios)" : s.prefix(3).joined(separator: ", ") + (s.count > 3 ? " y otros" : ""), certeza: .varios, servicios: s)
        }
        let h = host.lowercased()
        if !h.isEmpty, let k = serviciosConocidos.first(where: { $0.inversos.contains { h == $0 || h.hasSuffix("." + $0) } }) {
            // El nombre inverso de Google y Meta es el mismo para todos sus servicios.
            let varios = serviciosConocidos.filter { $0.familia == k.familia }.count > 1 && !h.contains("youtube") && !h.contains("googlevideo")
            return Identificado(texto: varios ? k.familia + " (varios servicios)" : k.nombre, certeza: varios ? .varios : .probable, servicios: varios ? [] : [k.nombre])
        }
        return Identificado(texto: "Sin identificar", certeza: .sin)
    }
}

/// Los hosts de los inventarios se suman a los conocidos.
func hostsPorServicio(_ invs: [Inventario]) -> [(nombre: String, familia: String, hosts: [String])] {
    var r = serviciosConocidos.map { (nombre: $0.nombre, familia: $0.familia, hosts: $0.hosts) }
    let ya = Set(r.flatMap(\.hosts))
    for i in invs { for s in i.servicios {
        let nuevos = s.hosts.filter { !ya.contains($0) && $0.contains(".") && !$0.contains("/") }
        guard !nuevos.isEmpty else { continue }
        // Una parte de otra familia (maps.google.com) sigue siendo de esa familia: comparten direcciones.
        let f = serviciosConocidos.first { k in nuevos.contains { h in k.inversos.contains { h.hasSuffix("." + $0) } } }?.familia ?? s.id
        let nombre = s.id.replacingOccurrences(of: "_", with: " ").capitalized
        if let n = r.firstIndex(where: { $0.nombre == nombre }) { r[n].hosts += nuevos } else { r.append((nombre, f, nuevos)) }
    } }
    return r
}

func direccionesDe(_ host: String) -> [String] {
    var p = addrinfo(), res: UnsafeMutablePointer<addrinfo>?
    p.ai_socktype = SOCK_STREAM
    guard getaddrinfo(host, nil, &p, &res) == 0 else { return [] }
    defer { freeaddrinfo(res) }
    var r: [String] = [], x = res
    while let a = x {
        var b = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 { r.append(String(cString: b)) }
        x = a.pointee.ai_next
    }
    return r
}

/// Bytes de cada conexión TCP desde que se abrió. nettop los da sin administrador.
func interpretarNettop(_ t: String) -> [String: (entra: Double, sale: Double)] {
    var r: [String: (entra: Double, sale: Double)] = [:], pid = ""
    for l in t.split(separator: "\n") {
        let c = l.split(separator: ",", omittingEmptySubsequences: false)
        guard c.count >= 3, let e = Double(c[c.count - 3 - (c.last!.isEmpty ? 0 : -1)]), let s = Double(c[c.count - 2 - (c.last!.isEmpty ? 0 : -1)]) else { continue }
        if let m = c[0].firstMatch(of: #/^tcp[46] (.+)<->(.+)$/#) {
            func partir(_ x: Substring) -> (String, String) { let sep: Character = m.0.hasPrefix("tcp6") ? "." : ":"; guard let i = x.lastIndex(of: sep) ?? x.lastIndex(of: ":") else { return ("", "") }; return (String(x[..<i]), String(x[x.index(after: i)...])) }
            let a = partir(m.1), b = partir(m.2)
            r["\(pid)|TCP|\(a.1)|\(b.0)|\(b.1)"] = (e, s)
        } else if let i = c[0].lastIndex(of: "."), Int(c[0][c[0].index(after: i)...]) != nil { pid = String(c[0][c[0].index(after: i)...]) }
    }
    return r
}

struct DiaUso: Codable, Equatable { var conexiones = 0, entra = 0.0, sale = 0.0 }
struct UsoAPI: Codable, Identifiable, Equatable {
    var id: String { [de, programa, servicio].joined(separator: "|") }
    let de: String, programa: String, servicio: String
    var certeza: Certeza, primera: Date, ultima: Date, dias: [String: DiaUso] = [:]
    var abiertas = 0
    enum CodingKeys: CodingKey { case de, programa, servicio, certeza, primera, ultima, dias }
    var total: DiaUso { dias.values.reduce(into: DiaUso()) { $0.conexiones += $1.conexiones; $0.entra += $1.entra; $0.sale += $1.sale } }
    func hoy(_ d: Date = Date()) -> DiaUso { dias[claveDia(d)] ?? DiaUso() }
    var estado: String { abiertas > 0 ? "Abierta ahora" + (abiertas > 1 ? " (\(abiertas))" : "") : "Vista antes" }
    var nConexiones: Int { total.conexiones }
    var bytes: Double { total.entra + total.sale }
}
private let formatoDia: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
func claveDia(_ d: Date) -> String { formatoDia.string(from: d) }

struct FotoAPI { var filas: [UsoAPI] = [], identificadas: [String: Identificado] = [:], dueños: [String: String] = [:], aprendiendoHasta: Date?, conBytes = false }

/// De quién es cada conexión: del proyecto que la lanzó o, si no, del agente.
func dueñoDe(_ pid: Int, _ e: Estado, _ deAgente: [Int: String]) -> String? { e.inventario.deProyecto[pid] ?? deAgente[pid] }

final class Contador {
    struct Guardado: Codable { var desde: Date?, usos: [UsoAPI] = [], conocidos: Set<String> = [], avisados: Set<String> = [] }
    static let aprendizaje: Double = 3 * 86400
    private let archivo: URL, resolver: (String) -> [String], nettop: () -> String, cola = DispatchQueue(label: "dns", qos: .utility), candado = NSLock()
    private var g = Guardado(), usos: [String: UsoAPI] = [:], vivas: Set<String> = [], bytes: [String: (entra: Double, sale: Double)] = [:], primera = true, sucio = false, ultimoNettop = Date.distantPast, conBytes = false
    private var directorio = Directorio(), ultimoDNS = Date.distantPast, hosts: Set<String> = []
    init(carpeta: URL, resolver: @escaping (String) -> [String] = direccionesDe, nettop: @escaping () -> String = { ejecutar("/usr/bin/nettop", ["-L", "1", "-n", "-x", "-m", "tcp", "-J", "bytes_in,bytes_out"], limite: 5).salida }) {
        archivo = carpeta.appendingPathComponent("conexiones-api.json"); self.resolver = resolver; self.nettop = nettop
    }
    func cargar() {
        guard let d = try? Data(contentsOf: archivo), let x = try? JSONDecoder().decode(Guardado.self, from: d) else { return }
        g = x; usos = Dictionary(x.usos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    func guardar() {
        guard sucio else { return }
        g.usos = Array(usos.values)
        guard let d = try? JSONEncoder().encode(g) else { return }
        try? d.write(to: archivo, options: .atomic)
        chmod(archivo.path, 0o600)
        sucio = false
    }
    /// Pregunta al DNS como mucho cada media hora y solo si algún agente está conectado.
    func resolverSiToca(_ invs: [Inventario], ahora: Date, esperar: Bool = false) {
        let s = hostsPorServicio(invs), todos = Set(s.flatMap(\.hosts))
        guard ahora.timeIntervalSince(ultimoDNS) > 1800 || todos != hosts else { return }
        ultimoDNS = ahora; hosts = todos
        let f = { [self] in
            for x in s { let ips = x.hosts.flatMap(resolver); candado.lock(); directorio.poner(x.nombre, x.familia, ips, ahora); candado.unlock() }
            candado.lock(); directorio.limpiar(ahora); candado.unlock()
        }
        if esperar { f() } else { cola.async(execute: f) }
    }

    func ver(_ e: Estado, _ invs: [Inventario], ahora: Date) -> (FotoAPI, [AvisoInv]) {
        var foto = FotoAPI(), avisos: [AvisoInv] = [], deAgente: [Int: String] = [:]
        for a in e.agentes { for p in a.procesos { deAgente[p.pid] = a.producto } }
        let suyas = e.conexiones.compactMap { c in c.alcance == .internet && !c.entrante ? dueñoDe(c.pid, e, deAgente).map { (c, $0) } : nil }
        if !suyas.isEmpty || !invs.isEmpty { resolverSiToca(invs, ahora: ahora) }
        candado.lock(); let dir = directorio; candado.unlock()
        if g.desde == nil, !suyas.isEmpty { g.desde = ahora; sucio = true }
        let dia = claveDia(ahora), aprendido = g.desde.map { ahora.timeIntervalSince($0) > Self.aprendizaje } ?? false
        var nuevos: [String: (entra: Double, sale: Double)]?
        if !suyas.isEmpty, ahora.timeIntervalSince(ultimoNettop) >= 30 { ultimoNettop = ahora; let r = interpretarNettop(nettop()); conBytes = !r.isEmpty; nuevos = r }
        for k in usos.keys where usos[k]!.abiertas > 0 { usos[k]!.abiertas = 0 }
        var ahoraVivas: Set<String> = []
        let nacidos = Dictionary(e.procesos.map { ($0.pid, $0.inicio) }, uniquingKeysWith: { a, _ in a })
        for (c, de) in suyas {
            let i = dir.identificar(c.ip, host: c.host), viva = "\(c.id)|\(nacidos[c.pid] ?? 0)"
            foto.identificadas[c.id] = i; foto.dueños[c.id] = de
            ahoraVivas.insert(viva)
            let k = [de, c.programa, i.texto].joined(separator: "|")
            var u = usos[k] ?? UsoAPI(de: de, programa: c.programa, servicio: i.texto, certeza: i.certeza, primera: ahora, ultima: ahora)
            u.certeza = i.certeza; u.ultima = ahora; u.abiertas += 1
            if !vivas.contains(viva) { u.dias[dia, default: DiaUso()].conexiones += 1; sucio = true }
            if let b = nuevos?[c.id] {
                // Lo que ya estaba abierto al arrancar la app se cuenta desde ese momento.
                let a = bytes[viva] ?? (primera ? b : (0, 0))
                if b.entra > a.entra || b.sale > a.sale { u.dias[dia, default: DiaUso()].entra += max(0, b.entra - a.entra); u.dias[dia]!.sale += max(0, b.sale - a.sale); sucio = true }
                bytes[viva] = b
            }
            usos[k] = u
            guard i.certeza == .probable else { continue }
            if g.conocidos.insert(de + "|" + i.texto).inserted {
                sucio = true
                if aprendido { avisos.append(AvisoInv(fuente: "uso", clave: "", titulo: "\(de) usa \(i.texto) por primera vez", detalle: "Posible, según la dirección. Se conectó \(c.programa).", nivel: .media)) }
            }
            if let inv = invs.first(where: { $0.proyecto == de }), let s = inv.servicios.first(where: { s in s.sinConectar && s.hosts.contains { h in i.servicios.contains { n in serviciosConocidos.first { $0.nombre == n }?.hosts.contains(h) ?? (n.lowercased() == s.id.replacingOccurrences(of: "_", with: " ")) } } }),
               g.avisados.insert(de + "|" + s.id).inserted { sucio = true; avisos.append(AvisoInv(fuente: "uso", clave: "", titulo: "Posible uso de \(i.texto) en \(de)", detalle: "Tu inventario dice: \(s.estado ?? ""). Se conectó \(c.programa).", nivel: .media)) }
        }
        vivas = ahoraVivas; bytes = bytes.filter { ahoraVivas.contains($0.key) }
        if nuevos != nil { primera = false }
        let limite = ahora.addingTimeInterval(-30 * 86400), diaLimite = claveDia(limite)
        for (k, u) in usos where u.ultima < limite || u.dias.keys.contains(where: { $0 < diaLimite }) { var v = u; v.dias = u.dias.filter { $0.key >= diaLimite }; usos[k] = u.ultima < limite ? nil : v; sucio = true }
        foto.filas = usos.values.sorted { ($0.de, $0.servicio, $0.programa) < ($1.de, $1.servicio, $1.programa) }
        foto.conBytes = conBytes
        foto.aprendiendoHasta = aprendido ? nil : g.desde?.addingTimeInterval(Self.aprendizaje)
        return (foto, avisos)
    }
}
