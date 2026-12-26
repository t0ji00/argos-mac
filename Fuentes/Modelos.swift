import Darwin
import Foundation

enum Nivel: Int, Codable, Comparable {
    case alta = 0, media, baja
    static func < (a: Nivel, b: Nivel) -> Bool { a.rawValue < b.rawValue }
    var texto: String { ["Alta", "Media", "Baja"][rawValue] }
}

enum TipoFirma: String {
    case apple = "Apple", desarrollador = "Verificada", local = "Sin desarrollador", sinFirma = "Sin firma"
    case invalida = "No válida", noExiste = "No existe", pendiente = "Comprobando…", desconocida = "Desconocida"
}

struct Firma: Equatable {
    var tipo: TipoFirma
    var autor = ""
}

/// Igual que lastPathComponent, sin pasar por Foundation: se pide miles de veces por revisión.
func ultimoTramo(_ r: String) -> String {
    let u = r.utf8
    guard u.last != 47, let i = u.lastIndex(of: 47) else { return (r as NSString).lastPathComponent }
    return String(r[u.index(after: i)...])
}

struct Proceso: Identifiable {
    var id: Int { pid }
    let pid: Int, ppid: Int
    let usuario: String, cpu: Double
    var mb: Double
    let tiempo: String, ruta: String
    var huella = false  // falso: `mb` es memoria residente
    var lee: Double?, escribe: Double?  // disco por segundo; macOS solo lo da de tus procesos
    var inicio: UInt64 = 0, uid: UInt32?, parado = false  // solo se saben de tus procesos
    /// Ya terminó y espera a que lo recoja quien lo abrió. Lo dice el sistema, no el nombre.
    var zombi = false, padre = ""
    var explicacionTerminado: String {
        "Ya terminó: no ejecuta nada ni usa memoria. Lo abrió \(padre.isEmpty ? "un programa que no se ve" : padre) y desaparece cuando ese programa lo recoge o se cierra."
    }
    var mio: Bool { uid == getuid() }
    var textoMemoria: String { enMB(mb) + (huella ? "" : " RSS") }
    var v = Veredicto()
    /// El ejecutable de Argos se llama «monitor»: se enseña con el nombre de la app.
    static let propio = Bundle.main.executablePath ?? ""
    var nombre: String { zombi ? "Proceso terminado" : ruta == Self.propio ? "Argos" : ruta.hasPrefix("/") ? ultimoTramo(ruta) : ruta }
    var firma = Firma(tipo: .pendiente)
    var textoFirma: String { firma.tipo.rawValue }
}

enum Alcance: String {
    case internet = "Internet", red = "Red local", local = "Este Mac", todas = "Toda la red"
}

/// Un socket tal como lo cuentan lsof o netstat.
struct Socket: Equatable {
    var pid = 0, nombre = "", usuario = "", proto = "TCP"
    var ipLocal = "", puertoLocal = "", ipRemota = "", puertoRemoto = "", estado = ""
}

struct Conexion: Identifiable {
    let id: String
    let programa: String, ruta: String, entrante: Bool, ip: String, puerto: Int
    let servicio: String, alcance: Alcance, proto: String, estado: String
    var host = ""
    var pid = 0
    var pareja = ""  // en las que van dentro de este Mac, el programa del otro extremo
    var firma = Firma(tipo: .pendiente)
    var direccion: String { entrante ? "Entrante" : "Saliente" }
    var textoPareja: String { !pareja.isEmpty ? pareja : alcance == .local ? "No visible" : destino }
    var destino: String { host.isEmpty ? ip : host }
    var textoAlcance: String { alcance.rawValue }
    var textoFirma: String { firma.tipo.rawValue }
    var v = Veredicto()
}

struct Puerto: Identifiable {
    let id: String
    let puerto: Int, servicio: String, programa: String, ruta: String, usuario: String, proto: String, alcance: Alcance
    var pid = 0
    var firma = Firma(tipo: .pendiente)
    var expuesto: Bool { alcance != .local }
    var acceso: String { expuesto ? "Toda la red" : "Solo este Mac" }
    var textoFirma: String { firma.tipo.rawValue }
    var v = Veredicto()
}

private let ordenLimpia = Recuerdo<String> { ordenSinClaves($0) }

struct ItemInicio: Identifiable {
    var id: String { archivo + "|" + orden }
    let archivo: String, tipo: String, etiqueta: String, programa: String, orden: String, interprete: Bool
    var estado = "", desde: Date?
    var ordenDesde: Date { desde ?? .distantPast }
    var ordenVisible: String { ordenLimpia(orden) }
    var firma = Firma(tipo: .desconocida)
    var textoFirma: String { firma.tipo.rawValue }
    var v = Veredicto()
}

/// Nunca contiene el valor de la cookie: ni se consulta ni se guarda.
struct Cookie: Identifiable {
    let id: String
    let navegador: String, perfil: String, sitio: String, nombre: String
    let caduca: Date?, soloHTTPS: Bool, ocultaAScripts: Bool, rastreo: Bool
    var ordenCaduca: Date { caduca ?? .distantPast }
    var textoTipo: String { rastreo ? "Rastreo" : "" }
    var textoHTTPS: String { soloHTTPS ? "Sí" : "No" }
    var textoOculta: String { ocultaAScripts ? "Sí" : "No" }
    var v = Veredicto()
}

struct Extension_: Identifiable {
    var id: String { navegador + "|" + perfil + "|" + clave }
    let navegador: String, perfil: String, clave: String, nombre: String, version: String
    let todosLosSitios: Bool, permisos: String
    var acceso: String { todosLosSitios ? "Lee todos los sitios" : "Limitado" }
    var v = Veredicto()
}

struct Proteccion: Identifiable {
    let id: String, nombre: String, nivel: Nivel, activo: Bool?, consejo: String
}

struct Hallazgo: Identifiable {
    let id: String, nivel: Nivel, titulo: String, detalle: String, consejo: String
    var clave = ""  // el elemento que lo causa, para actuar sobre él
}

struct Evento: Identifiable, Codable {
    var id = UUID()
    var fecha = Date()
    var nivel: Nivel, titulo: String, detalle: String
    var ir: String?, busca: String?  // dónde verlo
}

struct Destino: Identifiable, Codable {
    var id: String { [programa, ip, String(puerto), String(entrante)].joined(separator: "|") }
    let programa: String, ip: String, puerto: Int, entrante: Bool
    var host = ""
    let primera: Date
    var ultima: Date
    var direccion: String { entrante ? "Entrante" : "Saliente" }
    var nombre: String { host.isEmpty ? ip : host }
}

struct Estado {
    var procesos: [Proceso] = [], conexiones: [Conexion] = [], puertos: [Puerto] = [], inicio: [ItemInicio] = []
    var protecciones: [Proteccion] = [], extensiones: [Extension_] = [], hallazgos: [Hallazgo] = []
    var cookies: [Cookie] = [], avisosCookies: [String] = [], navegadoresSinLeer: [String] = [], errores: [String: String] = [:]
    var redParcial = false
    var fichas: [Int: FichaIA] = [:], agentes: [Agente] = [], mcp: [ServidorMCP] = []
    var memoria: MemoriaMac?, trafico = Trafico()
    var guardia = FotoGuardia(), inventario = FotoInventario(), api = FotoAPI()
    var actualizado: Date?
}
