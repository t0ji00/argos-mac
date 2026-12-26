import Foundation

private let accesoRemoto = [
    ("anydesk", "AnyDesk"), ("teamviewer", "TeamViewer"), ("rustdesk", "RustDesk"), ("screenconnect", "ScreenConnect"),
    ("connectwise", "ConnectWise"), ("logmein", "LogMeIn"), ("splashtop", "Splashtop"), ("ultraviewer", "UltraViewer"),
    ("supremo", "Supremo"), ("remoting_me2me_host", "Escritorio remoto de Chrome"), ("vncserver", "VNC"), ("meshagent", "MeshAgent")]
private let carpetasRaras = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/private/var/folders/", "/Users/Shared/",
                             NSHomeDirectory() + "/Downloads/", NSHomeDirectory() + "/.Trash/"]
let puertosDelicados: Set<Int> = [22, 23, 445, 3283, 3306, 3389, 5432, 5900, 6379, 27017]
let destinosRaros = [23: "Telnet", 3333: "minería de criptomonedas", 4444: "herramientas de control remoto",
                             6667: "IRC", 14444: "minería de criptomonedas"]

/// Recuerda resultados de texto que se piden cientos de veces en cada revisión con las mismas rutas.
final class Recuerdo<V> {
    private var datos: [String: V] = [:]
    private let candado = NSLock(), calcular: (String) -> V
    init(_ f: @escaping (String) -> V) { calcular = f }
    func callAsFunction(_ k: String) -> V {
        candado.lock()
        defer { candado.unlock() }
        if let v = datos[k] { return v }
        if datos.count > 20_000 { datos.removeAll() }
        let v = calcular(k)
        datos[k] = v
        return v
    }
}

/// Identidad estable de un programa: la app, sin números de versión, para no avisar tras cada actualización.
func identidad(_ ruta: String, _ nombre: String) -> String {
    ruta.isEmpty ? nombre : identidadDeRuta(ruta)
}
private let identidadDeRuta = Recuerdo<String> { ruta in
    var r = ruta
    if let i = ruta.range(of: ".app/") { r = String(ruta[..<i.lowerBound]) + ".app" }
    return r.replacingOccurrences(of: #"/v?\d+(\.\d+)+[^/]*(?=/)"#, with: "/*", options: .regularExpression)
}

func controlRemoto(_ ruta: String) -> (clave: String, nombre: String)? {
    remotoDeRuta(ruta)
}
private let remotoDeRuta = Recuerdo<(clave: String, nombre: String)?> { ruta in
    let bajo = ruta.lowercased()
    return accesoRemoto.first { bajo.contains($0.0) }.map { (clave: $0.0, nombre: $0.1) }
}
func enCarpetaRara(_ ruta: String) -> Bool { carpetasRaras.contains { ruta.hasPrefix($0) } }

/// Lo marcado por la persona no se repite como asunto; lo que marcó como sospechoso sale con su propio aviso.
func analizar(_ e: Estado, _ marcas: [String: Marca] = [:]) -> [Hallazgo] {
    var h: [String: Hallazgo] = [:]
    func poner(_ id: String, _ nivel: Nivel, _ titulo: String, _ detalle: String, _ consejo: String, clave: String = "", marcado: Bool = false, declarado: Bool = false) {
        if h[id] == nil, !marcado, !declarado || nivel == .alta { h[id] = Hallazgo(id: id, nivel: nivel, titulo: titulo, detalle: detalle, consejo: consejo, clave: clave) }
    }
    for p in e.protecciones where p.activo == false {
        poner("prot:" + p.id, p.nivel, p.nombre + ": desactivado", "", p.consejo)
    }
    for (clave, m) in marcas where m.clase == .sospechoso {
        poner("marca:" + clave, .alta, "Marcaste como sospechoso: " + m.nombre, "",
              "Marcarlo no lo bloquea ni lo cierra. Si no lo reconoces, usa ⋯ para cerrarlo, ponerlo en cuarentena o ver cómo quitarlo; si ya lo revisaste, cambia su color.", clave: clave)
    }
    // Un puñado de procesos terminados es normal. Muchos del mismo programa apuntan a un fallo suyo, no a un peligro.
    for (padre, x) in Dictionary(grouping: e.procesos.filter { $0.zombi && !$0.padre.isEmpty }, by: \.ppid) where x.count >= 20 {
        poner("terminados:\(x[0].padre)", .baja, "\(x[0].padre) acumula procesos terminados", "\(x.count) procesos", "Posible fallo de ese programa, no un peligro. Se arregla al cerrarlo y volver a abrirlo.",
              clave: e.procesos.first { $0.pid == padre && !$0.zombi }?.claveMarca ?? "")
    }
    for p in e.procesos where !p.zombi {
        let id = identidad(p.ruta, p.nombre)
        if let r = controlRemoto(p.ruta) {
            poner("remoto:" + r.clave, .media, r.nombre + " está en marcha", p.ruta,
                  "Permite controlar tu Mac a distancia. Si no lo usas o no lo instalaste tú, desinstálalo.", clave: p.claveMarca, marcado: p.v.marcado, declarado: e.inventario.reconocidos[p.pid] != nil)
        }
        if p.firma.sinIdentidad, enCarpetaRara(p.ruta) {
            poner("raro:" + id, .alta, p.nombre + " se ejecuta desde una carpeta poco habitual", p.ruta,
                  "Los programas legítimos casi nunca viven ahí y este no tiene un desarrollador verificado.", clave: p.claveMarca, marcado: p.v.marcado, declarado: e.inventario.reconocidos[p.pid] != nil)
        } else if p.firma.tipo == .sinFirma {
            poner("firma:" + id, .media, p.nombre + " no tiene firma", p.ruta, "No se puede saber quién lo hizo. Es normal en programas que compilaste tú.", clave: p.claveMarca, marcado: p.v.marcado, declarado: e.inventario.reconocidos[p.pid] != nil)
        } else if p.firma.tipo == .invalida {
            poner("firma:" + id, .alta, p.nombre + " tiene una firma que no es válida", p.ruta + "\n" + p.firma.autor,
                  "El programa pudo cambiar después de firmarse. Reinstálalo desde su web oficial.", clave: p.claveMarca, marcado: p.v.marcado, declarado: e.inventario.reconocidos[p.pid] != nil)
        } else if p.firma.tipo == .noExiste {
            poner("borrado:" + id, .baja, p.nombre + " sigue en memoria, pero su archivo ya no está en el disco", p.ruta,
                  "Es normal si acabas de actualizar o borrar una app: ciérrala y ábrela de nuevo. Si no es el caso, averigua qué es.", clave: p.claveMarca, marcado: p.v.marcado, declarado: e.inventario.reconocidos[p.pid] != nil)
        }
    }
    for p in e.puertos where p.expuesto && p.proto == "TCP" && puertosDelicados.contains(p.puerto) {
        poner("puerto:\(p.puerto)", .media, "Puerto \(p.puerto) abierto a la red: \(p.servicio)", "Lo abre \(p.programa)",
              "Otros equipos de tu red pueden intentar entrar. Si no lo necesitas, desactívalo.", clave: p.claveMarca, marcado: p.v.marcado)
    }
    for c in e.conexiones where c.alcance == .internet {
        let id = identidad(c.ruta, c.programa)
        if c.entrante {
            poner("entrante:\(id):\(c.puerto)", .alta, "Conexión entrante desde internet a \(c.programa)", "\(c.ip) al puerto \(c.puerto)",
                  "Es raro en una red doméstica. Comprueba si reconoces ese programa.", clave: c.claveMarca, marcado: c.v.marcado)
        } else if let uso = destinosRaros[c.puerto] {
            poner("destino:\(id):\(c.puerto)", .media, "\(c.programa) se conecta al puerto \(c.puerto)", "\(c.ip):\(c.puerto)",
                  "Ese puerto se asocia a \(uso). Puede ser inocente, pero conviene revisarlo.", clave: c.claveMarca, marcado: c.v.marcado)
        }
    }
    for i in e.inicio {
        let id = "inicio:" + i.id, detalle = i.archivo + "\n" + i.ordenVisible
        if i.interprete {
            poner(id, .media, i.etiqueta + " ejecuta un script al iniciar", detalle,
                  "Muchos programas legítimos lo hacen, y el malware también. Mira si lo reconoces.", clave: i.claveMarca, marcado: i.v.marcado, declarado: e.inventario.inicios[i.id] != nil)
        } else if i.firma.sinIdentidad, i.firma.tipo != .local || enCarpetaRara(i.programa) {
            let rojo = i.firma.tipo == .invalida || enCarpetaRara(i.programa)
            if i.firma.tipo == .noExiste, !rojo {
                poner(id, .baja, i.etiqueta + " apunta a un programa que ya no existe", detalle, "Suele ser un resto de algo que desinstalaste.", clave: i.claveMarca, marcado: i.v.marcado, declarado: e.inventario.inicios[i.id] != nil)
            } else {
                poner(id, rojo ? .alta : .media, i.etiqueta + (rojo ? " arranca solo y tiene una señal de alerta" : " arranca solo y no tiene firma válida"), detalle,
                      rojo ? i.v.motivo : "Comprueba si reconoces el programa.", clave: i.claveMarca, marcado: i.v.marcado, declarado: e.inventario.inicios[i.id] != nil)
            }
        }
    }
    for x in hallazgosDeGuardia(e) { h[x.id] = x }
    for x in hallazgosDeAgentes(e) where h[x.id] == nil { h[x.id] = x }
    return h.values.sorted { ($0.nivel, $0.titulo) < ($1.nivel, $1.titulo) }
}

/// Lo que se guarda en disco entre sesiones.
struct Memoria: Codable {
    var eventos: [Evento] = []
    var vistos: [String: Set<String>] = [:]
    var ignorados: Set<String> = []
    var destinos: [String: Destino] = [:]
    var marcas: [String: Marca] = [:]
    var acciones: [RegistroAccion] = []
    var agentes = AjustesIA()

    init() {}
    /// Campo por campo: un historial de una versión anterior no tiene los campos nuevos y no debe darse por dañado.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        eventos = try c.decodeIfPresent([Evento].self, forKey: .eventos) ?? []
        vistos = try c.decodeIfPresent([String: Set<String>].self, forKey: .vistos) ?? [:]
        ignorados = try c.decodeIfPresent(Set<String>.self, forKey: .ignorados) ?? []
        destinos = try c.decodeIfPresent([String: Destino].self, forKey: .destinos) ?? [:]
        marcas = try c.decodeIfPresent([String: Marca].self, forKey: .marcas) ?? [:]
        acciones = try c.decodeIfPresent([RegistroAccion].self, forKey: .acciones) ?? []
        agentes = try c.decodeIfPresent(AjustesIA.self, forKey: .agentes) ?? AjustesIA()
    }

    /// Cambia con lo nuevo, no con la hora en que se vio algo por última vez.
    var huella: Int {
        var h = Hasher()
        h.combine(eventos.count); h.combine(eventos.last?.id); h.combine(ignorados); h.combine(acciones.count); h.combine(Set(marcas.keys)); h.combine(vistos); h.combine(agentes.nombres); h.combine(agentes.quitados)
        for m in marcas.values.map({ "\($0.nombre)\($0.clase)" }).sorted() { h.combine(m) }
        return h.finalize()
    }

    /// La primera vez solo aprende lo que ya hay; después devuelve lo que no se había visto.
    mutating func novedades<T>(_ tipo: String, _ items: [(String, T)]) -> [T] {
        let primera = vistos[tipo] == nil
        var conocidos = vistos[tipo] ?? [], nuevas: [T] = []
        for (k, v) in items where conocidos.insert(k).inserted { nuevas.append(v) }
        vistos[tipo] = conocidos
        return primera ? [] : nuevas
    }

    mutating func marcar(_ nuevas: [String: Marca?]) {
        for (k, v) in nuevas {
            marcas[k] = v
            // Lo acaba de decidir la persona: no es una novedad que notificar, y un «Lo reconozco» antiguo no debe taparlo.
            vistos["hallazgo"]?.insert("marca:" + k)
            ignorados.remove("marca:" + k)
            vistos["marca"] = vistos["marca"]?.filter { !$0.hasPrefix(k + "|") }
        }
    }

    /// Cada cambio de firma se avisa una sola vez.
    mutating func marcasRotas(_ r: [MarcaRota]) -> [MarcaRota] {
        r.filter { vistos["marca", default: []].insert($0.clave + "|" + $0.firma.sello).inserted }
    }

    mutating func limpiar(antesDe limite: Date) {
        eventos.removeAll { $0.fecha < limite }
        acciones.removeAll { $0.fecha < limite }  // lo que siga en cuarentena se lista igual, por su propia ficha
        destinos = destinos.filter { $0.value.ultima >= limite }
    }
}
