import Darwin
import Foundation

/// Servidor ficticio en 127.0.0.1: contesta siempre lo mismo y apunta la primera línea de cada petición.
private final class ServidorDePrueba {
    let puerto: Int, fd: Int32
    private final class Apuntes { var x: [String] = [] }
    private let apuntes = Apuntes()
    var pedidas: [String] { apuntes.x }
    init(_ respuesta: @escaping (String) -> Data) {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        fd = s
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(s, $0, n); listen(s, 8); getsockname(s, $0, &n) } }
        puerto = Int(UInt16(bigEndian: a.sin_port))
        let apuntes = apuntes
        DispatchQueue.global().async {
            while true {
                let c = accept(s, nil, nil)
                if c < 0 { return }
                var b = [UInt8](repeating: 0, count: 4096), uno: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &uno, 4)
                let k = read(c, &b, b.count), l = String(decoding: b[0..<max(0, k)], as: UTF8.self).components(separatedBy: "\r\n")[0]
                apuntes.x.append(l)
                let d = respuesta(l)
                var i = 0
                d.withUnsafeBytes { p in while i < d.count { let w = write(c, p.baseAddress! + i, d.count - i); if w <= 0 { break }; i += w } }
                close(c)
            }
        }
    }
    func parar() { shutdown(fd, SHUT_RDWR); close(fd) }
}

func probarInventario(_ ver: (String, Bool) -> Void) {
    let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString)
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    func t(_ s: String) -> Data { Data(s.utf8) }
    let casa = "/Users/ana/Proyectos/biblioteca"
    let json = """
    {"proyecto":"Biblioteca","carpeta":"\(casa)","agentes":[{"id":"indice","nombre":"Indexador","equipo":"1","proveedor":"x","modelo":"m1"},{"id":"arte","nombre":"Arte","modelo":"m2"}],
    "procesos":[{"id":"srv","nombre":"Servidor","coincide_comando":"herramientas/server.py","puerto":4501,"siempre_activo":true},{"id":"prod","coincide_comando":"-m biblioteca"},{"id":"cl","nombre":"Claude","coincide_comando":"claude -p"},
     {"id":"caf","coincide_comando":"caffeinate -is"},{"id":"mcp","nombre":"Servidor MCP biblioteca","coincide_comando":"herramientas/servidor_mcp.py"},{"id":"pan","nombre":"Panel","coincide_comando":"web.py","puerto":4502}],
    "inicios_automaticos":[{"id":"com.biblioteca.tarea","programa":"\(casa)/tarea.py"}],"inicios_retirados":["com.biblioteca.viejo"],"puertos_retirados":[4500],
    "servicios_externos":[{"id":"claude","host":"api.anthropic.com","estado":"en uso"},{"id":"openai","host":"api.openai.com","estado":"no conectado"},{"id":"mapas","host":"maps.google.com"}],
    "herramientas_locales":[{"id":"pandoc"}],"fuentes_para_la_app":{"salud":"http://127.0.0.1:4501/api/health","agentes":"http://127.0.0.1:4501/api/agents","config_agentes":"\(casa)/c.json"}}
    """
    let recetas = #"{"proyecto":"Recetas","carpeta":"/Users/ana/Proyectos/recetas","agentes":[{"id":"buscador","archivo":"cocina/buscador.py"},{"id":"menus","archivos":["cocina/menus.py","cocina/fotos.py"]}],"procesos":[{"id":"panel","nombre":"Panel de recetas","coincide_comando":"web.py","puerto":4502}],"herramientas_locales":[{"id":"pandoc"}]}"#
    guard let inv = try? leerInventario(t(json), nombre: "x"), let inv2 = try? leerInventario(t(recetas), nombre: "x") else { ver("inventario: se lee", false); return }
    ver("inventario: se lee entero", inv.agentes.count == 2 && inv.procesos.count == 6 && inv.fuentes.count == 3 && inv2.agentes[1].scripts.count == 2)
    func falla(_ s: String) -> Bool { (try? leerInventario(t(s), nombre: "x")) == nil }
    ver("inventario: dañado, vacío o demasiado general se rechaza", falla("{\"agentes\":[{\"nom") && falla("{}") && falla("[1]") && falla(json.replacingOccurrences(of: casa, with: "/Users")) && falla("{\"agentes\":[{\"nombre\":\"sin id\"}]}"))
    let direcciones = ["http://192.168.1.5:4501/a", "https://ejemplo.com:443/a", "http://127.0.0.1.ejemplo.com:80/a", "http://ana@127.0.0.1:80/a", "http://127.0.0.1/a", "file:///etc/passwd", "http://127.0.0.1:80/a\r\nX: 1"]
    ver("inventario: solo admite direcciones de este Mac", direcciones.allSatisfy { d in DireccionLocal(d) == nil } && falla(json.replacingOccurrences(of: "http://127.0.0.1:4501/api/health", with: direcciones[0])) && DireccionLocal("http://localhost:4501/api/x?a=1")?.ruta == "/api/x?a=1" && DireccionLocal("http://[::1]:9/")?.v6 == true)
    let sinDatos = try? leerInventario(t(json.replacingOccurrences(of: "\"proyecto\":\"Biblioteca\",\"carpeta\":\"\(casa)\",", with: "")), nombre: "inventario-biblioteca")
    ver("inventario: sin nombre ni carpeta los deduce", sinDatos?.proyecto == "Biblioteca" && sinDatos?.carpeta == casa)

    // MARK: Reconocer
    let py = "/opt/homebrew/bin/python3"
    ver("comando: se compara por argumentos, no por texto", coincideComando("herramientas/server.py", ["python3", "\(casa)/herramientas/server.py"], py) && coincideComando("-m biblioteca", ["python3", "-m", "biblioteca", "--x"], py) && coincideComando("claude -p", ["claude", "--model", "m", "-p"], "/x/versions/2.1") && coincideComando("caffeinate -is", ["caffeinate", "-is", "python3"], "/usr/bin/caffeinate")
        && !coincideComando("-m biblioteca", ["bash", "-c", "python3 -m biblioteca"], "/bin/bash") && !coincideComando("herramientas/server.py", ["vim", "herramientas/server.py"], "/usr/bin/vim") && !coincideComando("herramientas/server.py", ["python3", "otro.py", "herramientas/server.py"], py) && !coincideComando("claude -p", ["claude"], "/x/claude") && !coincideComando("-m biblioteca", ["python3", "-m", "biblioteca2"], py) && !coincideComando("web.py", ["python3", "miweb.py"], py))
    var e = Estado()
    let local = Firma(tipo: .local), us: UInt64 = 1
    func p(_ pid: Int, _ pp: Int, _ r: String, _ f: Firma = local) -> Proceso { Proceso(pid: pid, ppid: pp, usuario: "ana", cpu: 0, mb: 1, tiempo: "1", ruta: r, inicio: us, uid: getuid(), firma: f) }
    func pt(_ n: Int, _ pid: Int, _ prog: String = "python3") -> Puerto { Puerto(id: "\(n)|\(pid)", puerto: n, servicio: "", programa: prog, ruta: py, usuario: "", proto: "TCP", alcance: .local, pid: pid) }
    e.procesos = [p(10, 1, py), p(11, 1, py), p(12, 11, "/x/claude"), p(13, 1, "/x/claude"), p(14, 11, "/usr/bin/caffeinate"), p(15, 1, "/usr/bin/caffeinate"), p(16, 1, py), p(17, 1, py), p(18, 17, py), p(19, 1, py), p(20, 12, "/bin/zsh", Firma(tipo: .apple))]
    let pats: (Set<String>) -> HechosProceso = { HechosProceso(patrones: $0) }
    var hechos: [Int: HechosProceso] = [10: HechosProceso(patrones: ["herramientas/server.py"], script: casa + "/herramientas/server.py", carpeta: "/"), 11: HechosProceso(patrones: ["-m biblioteca"], script: "módulo biblioteca", carpeta: casa),
        12: HechosProceso(patrones: ["claude -p"], carpeta: "/otra"), 13: HechosProceso(patrones: ["claude -p"], carpeta: "/Users/ana/otra"), 14: pats(["caffeinate -is"]), 15: pats(["caffeinate -is"]),
        16: HechosProceso(patrones: ["herramientas/server.py"], script: "/Users/ana/copia/herramientas/server.py", carpeta: "/Users/ana/copia"), 17: HechosProceso(patrones: ["web.py"], script: "/Users/ana/Proyectos/recetas/web.py", carpeta: "/Users/ana/Proyectos/recetas"),
        18: HechosProceso(script: "/opt/homebrew/bin/pandoc", carpeta: "/", nombre: "pandoc"), 19: HechosProceso(script: "/Users/ana/otro/buscador.py", carpeta: "/Users/ana/otro", nombre: "buscador.py")]
    e.puertos = [pt(4501, 10), pt(4502, 17)]
    let f = reconocer([inv, inv2], e) { hechos[$0.pid] ?? HechosProceso() }, g = f.grupos[0], g2 = f.grupos[1]
    ver("reconocer: script, módulo y lo que lanzan", g.procesos["srv"] == [Visto(pid: 10, seguro: true)] && g.procesos["prod"] == [Visto(pid: 11, seguro: true)] && g.procesos["cl"] == [Visto(pid: 12, seguro: true)] && g.procesos["caf"]?.contains(Visto(pid: 14, seguro: true)) == true)
    ver("reconocer: el mismo comando en otra carpeta no cuenta", f.reconocidos[16] == nil && f.reconocidos[13] == nil && f.deProyecto[13] == nil && f.reconocidos[19] == nil && g2.agentes["buscador"] == nil)
    ver("reconocer: lo que no se puede demostrar es solo probable", g.procesos["caf"]?.contains(Visto(pid: 15, seguro: false)) == true && f.reconocidos[15] == nil)
    ver("reconocer: el panel va a su proyecto y las herramientas también", g.procesos["pan"] == nil && g.enOtro["pan"] == "Recetas" && g2.procesos["panel"] == [Visto(pid: 17, seguro: true)] && g2.herramientas["pandoc"] == 1 && f.deProyecto[20] == "Biblioteca" && f.deProyecto[18] == "Recetas")
    ver("reconocer: varios módulos en un programa no se adivinan", g2.agentes.isEmpty && g2.enMarcha)
    hechos[19] = HechosProceso(script: "/Users/ana/Proyectos/recetas/cocina/buscador.py", carpeta: "/")
    let sep = reconocer([inv, inv2], e) { hechos[$0.pid] ?? HechosProceso() }
    ver("reconocer: un agente con su propio proceso sí se asigna", sep.grupos[1].agentes == ["buscador": [19]] && sep.reconocidos[19]?.proyecto == "Recetas")
    let solo = reconocer([inv], e) { hechos[$0.pid] ?? HechosProceso() }
    ver("reconocer: con el puerto declarado y otra carpeta es probable", solo.grupos[0].procesos["pan"] == [Visto(pid: 17, seguro: false)])

    // Colores: lo declarado es conocido, pero nunca tapa una alerta ni una marca.
    e.inventario = f
    e.procesos[0].firma = Firma(tipo: .sinFirma); e.procesos[1].firma = Firma(tipo: .invalida)
    func item(_ et: String, _ orden: String) -> ItemInicio { ItemInicio(archivo: "/L/\(et).plist", tipo: "", etiqueta: et, programa: orden.components(separatedBy: " ")[0], orden: orden, interprete: true) }
    e.inicio = [item("com.biblioteca.tarea", "\(casa)/tarea.py")]
    e.inventario.inicios = [e.inicio[0].id: "Biblioteca"]
    _ = recalcular(&e, [:])
    let ids = e.hallazgos.map(\.id)
    ver("colores: lo declarado es «Conocido» y no sale para revisar", e.procesos[0].v.clase == .conocido && e.procesos[0].v.motivo.contains("inventario") && e.inicio[0].v.motivo.contains("inventario") && !e.hallazgos.contains { $0.id.hasPrefix("firma:") && $0.nivel != .alta && $0.clave == e.procesos[0].claveMarca } && !ids.contains { $0.hasPrefix("inicio:com.biblioteca") })
    ver("colores: una alerta roja sigue siendo roja", e.procesos[1].v.clase == .sospechoso && e.hallazgos.contains { $0.nivel == .alta && $0.id.hasPrefix("firma:") })
    _ = recalcular(&e, [e.procesos[0].claveMarca: Marca(clase: .legitimo, nombre: "x", firmas: [e.procesos[0].firma.sello])])
    ver("colores: manda la marca de la persona", e.procesos[0].v.clase == .legitimo && e.procesos[0].v.marcado)

    // MARK: Diferencias
    var gd = g
    var vivo = EnVivo()
    vivo.roles = ["indice": RolVivo(nombre: "Indexador", proveedor: "x", modelo: "m9"), "arte": RolVivo(nombre: "Arte", proveedor: "y", modelo: "m2"), "nuevo": RolVivo(nombre: "Nuevo", modelo: "z")]
    gd.vivo = vivo
    e.inicio = [item("com.biblioteca.tarea", "/bin/otra"), item("com.biblioteca.viejo", "x"), item("com.biblioteca.extra", "x"), item("com.otra.cosa", "x")]
    e.puertos = [pt(4501, 16), pt(4500, 99, "raro")]
    let ahora = Date(), dif = diferencias(gd, e, paradoDesde: ["Biblioteca|srv": ahora.addingTimeInterval(-130)], ahora: ahora), cl = dif.map(\.clave)
    ver("diferencias: papel nuevo y cambio de modelo", cl.filter { $0.hasPrefix("rol|") } == ["rol|nuevo"] && cl.filter { $0.hasPrefix("modelo|") }.count == 1)
    ver("diferencias: inicios nuevo, cambiado y retirado que vuelve", cl.contains("vuelve|com.biblioteca.viejo") && cl.contains { $0.hasPrefix("nuevo|") && $0.contains("extra") } && cl.contains { $0.hasPrefix("cambio|com.biblioteca.tarea") } && !cl.contains { $0.contains("otra.cosa") })
    ver("diferencias: puerto retirado, puerto ocupado por otro y parado", cl.contains { $0.hasPrefix("retirado|4500") } && cl.contains { $0.hasPrefix("ocupado|4501") } && cl.contains("parado|srv") && !diferencias(gd, e, paradoDesde: ["Biblioteca|srv": ahora.addingTimeInterval(-60)], ahora: ahora).map(\.clave).contains("parado|srv"))
    var mem = Memoria()
    let todas: Set<String> = ["api", "inicio", "puertos", "parado"], uno = mem.avisosNuevos("V", dif, evaluadas: todas).count, dos = mem.avisosNuevos("V", dif, evaluadas: todas).count
    _ = mem.avisosNuevos("V", [], evaluadas: ["parado"])
    let tres = mem.avisosNuevos("V", dif, evaluadas: todas).map(\.fuente)
    ver("diferencias: cada una avisa una vez y otra si vuelve", uno == dif.count && dos == 0 && tres == ["parado"])

    // MARK: Peticiones
    let s = ServidorDePrueba { l in
        if l.contains("/redir") { return t("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/x\r\n\r\n") }
        if l.contains("/clave") { return t("HTTP/1.1 401 No\r\n\r\n{}") }
        if l.contains("/grande") { return t("HTTP/1.1 200 OK\r\n\r\n") + Data(repeating: 65, count: 300_000) }
        if l.contains("/api/health") { return t("HTTP/1.1 200 OK\r\n\r\n{\"ok\":true,\"keys\":{\"x\":true}}") }
        return t("HTTP/1.1 200 OK\r\n\r\n{\"config\":{\"roles\":{\"indice\":{\"label\":\"Indexador\",\"model\":\"m1\",\"provider\":\"x\",\"description\":\"TEXTO PRIVADO\"},\"otro_papel\":{\"model\":\"z\"}}}}")
    }
    func pide(_ r: String, _ tope: Int = 100_000) -> String { do { return String(decoding: try pedirLocal(DireccionLocal("http://127.0.0.1:\(s.puerto)\(r)")!, tope: tope), as: UTF8.self) } catch { return error.localizedDescription } }
    ver("peticiones: GET, sin seguir redirecciones, con tope y «sin acceso»", pide("/api/health").hasPrefix("{\"ok\"") && pide("/redir") == "respondió 302" && pide("/clave") == "sin acceso" && pide("/grande") == "respuesta demasiado grande" && s.pedidas.allSatisfy { $0.hasPrefix("GET ") })
    let ii = Inventarios(carpeta: tmp), arch = tmp.appendingPathComponent("inventario-biblioteca.json")
    try? t(json.replacingOccurrences(of: "4501", with: String(s.puerto))).write(to: arch)
    let imp = try? ii.importar(arch)
    e.puertos = [pt(s.puerto, 10)]
    var fi = reconocer(ii.lista, e) { hechos[$0.pid] ?? HechosProceso() }
    s.parar(); let previas = s.pedidas.count
    // Quien escucha no es el servidor declarado: no se le pide nada.
    e.puertos = [pt(s.puerto, 16)]
    ii.refrescar(fi, e, visible: true, ahora: Date())
    usleep(200_000)
    fi = ii.foto(e, ahora: Date())
    ver("peticiones: nada si el puerto lo tiene otro programa", imp?.proyecto == "Biblioteca" && s.pedidas.count == previas && fi.grupos.first?.vivo?.acceso == "El servidor no está en marcha.")
    var v = EnVivo()
    try? interpretarFuente("agentes", t(#"{"config":{"roles":{"indice":{"label":"Indexador","model":"m1","provider":"x","description":"TEXTO PRIVADO"}}}}"#), &v)
    try? interpretarFuente("telemetria", t(#"{"recent":[{"ts":"2026-01-15T20:43:46.123456+00:00","role":"indice","status":"ok","duration_s":3},{"ts":"2026-01-15T10:00:00+00:00","role":"indice","status":"error"},{"ts":"x","role":"mal"}]}"#), &v, ahora: fechaISO("2026-01-15T21:00:00Z")!)
    try? interpretarFuente("estado_en_vivo", t(#"{"running":true,"progress_pct":63,"started":"2026-01-15T16:11:30","info":{"title":"TEXTO PRIVADO"},"steps":[{"key":"indice","label":"Índice","state":"en_curso"}]}"#), &v)
    try? interpretarFuente("trabajos_programados", t(#"{"jobs":[{"status":"scheduled","scheduled_at":"2099-01-03T08:00","caption":"TEXTO PRIVADO"},{"status":"cancelled","scheduled_at":"2099-01-01T08:00"}]}"#), &v)
    ver("estado en vivo: solo los campos de estado", v.roles["indice"]?.modelo == "m1" && v.usos["indice"]?.bien == true && v.usos.count == 1 && v.trabajando && v.avance == 63 && v.clavePaso == "indice" && v.programados == 1 && v.proximo != nil && !"\(v)".contains("PRIVADO"))
    ver("estado en vivo: una respuesta rara no borra lo anterior", (try? interpretarFuente("agentes", t("<html>"), &v)) == nil && v.roles.count == 1)
    ii.quitar("Biblioteca")
    ver("inventario: se guarda una copia y se quita", ii.lista.isEmpty && fm.fileExists(atPath: arch.path) && ((try? fm.contentsOfDirectory(atPath: tmp.appendingPathComponent("Inventarios").path)) ?? ["x"]).isEmpty)
    ver("inventario: el servidor MCP toma su nombre", { let q = Inventarios(carpeta: tmp); try? t(json).write(to: arch); _ = try? q.importar(arch); return q.nombres(AjustesIA()).nombres["script|\(casa)/herramientas/servidor_mcp.py"] == "Servidor MCP biblioteca" && q.nombres(AjustesIA(nombres: ["script|\(casa)/herramientas/servidor_mcp.py": "Mío"])).nombres.values.contains("Mío") }())

    // MARK: Consumo sin perder detección
    let ex = FirmasGuardadas(tmp)
    ex.guardar(["a": Firma(tipo: .desarrollador, autor: "X"), "b": Firma(tipo: .invalida), "c": Firma(tipo: .sinFirma), "d": Firma(tipo: .pendiente)])
    ver("firmas guardadas: solo las buenas, y caducan", FirmasGuardadas(tmp).leer() == ["a": Firma(tipo: .desarrollador, autor: "X")] && FirmasGuardadas(tmp).leer(ahora: Date().addingTimeInterval(8 * 86400)).isEmpty && FirmasGuardadas(tmp).leer(ahora: Date().addingTimeInterval(-3600)).isEmpty)
    let fs = tmp.appendingPathComponent("sello").path
    try? t("uno").write(to: URL(fileURLWithPath: fs)); let s1 = sello([fs]), s1b = sello([fs])
    usleep(20_000); try? t("dos").write(to: URL(fileURLWithPath: fs)); let s2 = sello([fs]); try? fm.removeItem(atPath: fs)
    ver("relecturas: un archivo del mismo tamaño que cambia se detecta", s1 == s1b && s1 != s2 && sello([fs]) == "-")
    let lp = LectorProcesos(), v1 = (try? lp.leer()) ?? [], v2 = (try? lp.leer()) ?? [], yo = v2.first { $0.pid == Int(getpid()) }, uno1 = v1.first { $0.pid == 1 }
    ver("lectura directa: este proceso, launchd y un solo ps", yo?.ruta == rutaDePid(Int(getpid())) && yo?.mio == true && yo?.huella == true && (yo?.mb ?? 0) > 1 && uno1?.ruta == "/sbin/launchd" && uno1?.usuario == "root" && (uno1?.mb ?? 0) > 0 && lp.vecesPs == 1)
    let sp = ServidorDePrueba { _ in Data() }, vistosS = leerSockets(v2)
    ver("lectura directa: ve un puerto recién abierto", vistosS.contains { $0.pid == Int(getpid()) && $0.puertoLocal == String(sp.puerto) && $0.estado == "LISTEN" && $0.ipLocal == "127.0.0.1" })
    sp.parar()
    var ea = Estado(); ea.procesos = v2; ea.actualizado = Date(timeIntervalSince1970: 1_000_000)
    let hc = huellaVisible(.puertos, ea, Memoria(), []), hp = huellaVisible(.procesos, ea, Memoria(), [])
    ea.procesos[0].mb += 5
    var ej = ea; ej.puertos = [pt(1, 1)]
    ver("pantalla: se rehace solo si cambia lo que enseña", huellaVisible(.puertos, ea, Memoria(), []) == hc && huellaVisible(.procesos, ea, Memoria(), []) != hp && huellaVisible(.puertos, ej, Memoria(), []) != hc && huellaVisible(nil, ej, Memoria(), []) == huellaVisible(nil, ea, Memoria(), []))
    ver("tiempo en marcha con el formato de ps", enMarchaDesde(0, ahora: 65) == "01:05" && enMarchaDesde(0, ahora: 3 * 86400 + 3661) == "3-01:01:01" && enMarchaDesde(0, ahora: 7200) == "02:00:00")

    let enlace = tmp.appendingPathComponent("enlace").path, doc = NSHomeDirectory() + "/Documents/no-existe-monitor/x"
    symlink(NSHomeDirectory() + "/Documents/no-existe-monitor", enlace)
    ver("carpetas protegidas: tampoco se entra por un enlace, y no se comprueba la firma", enCarpetaProtegida(enlace + "/x") && enCarpetaProtegida(enlace) && enCarpetaProtegida("/Users/../" + doc.dropFirst()) && !enCarpetaProtegida(tmp.path + "/otro/x") && !enCarpetaProtegida("/usr/bin/true") && leerFirma(doc) == firmaProtegida && leerFirma(enlace + "/x") == firmaProtegida)
    unlink(enlace)

    let cerrada = tmp.appendingPathComponent("cerrada").path
    try? fm.createDirectory(atPath: cerrada, withIntermediateDirectories: false); chmod(cerrada, 0)
    ver("navegadores: una carpeta que no se deja leer se dice, no pasa por vacía", navegadoresCerrados([("A", cerrada), ("B", tmp.path), ("C", tmp.path + "/no")]) == ["A"] && notaSinLeer(["A"]).contains("Acceso total"))
    chmod(cerrada, 0o700)

    // MARK: Conexiones con API
    var d = Directorio()
    d.poner("Claude (Anthropic)", "Anthropic", ["203.0.113.1"], ahora); d.poner("Gemini", "Google", ["203.0.113.2"], ahora); d.poner("YouTube", "Google", ["203.0.113.2"], ahora); d.poner("OpenRouter", "OpenRouter", ["203.0.113.3"], ahora); d.poner("Mistral", "Mistral", ["203.0.113.3"], ahora)
    ver("API: probable, varios posibles y sin identificar", d.identificar("203.0.113.1", host: "").certeza == .probable && d.identificar("203.0.113.2", host: "") == Identificado(texto: "Google (varios servicios)", certeza: .varios, servicios: ["Gemini", "YouTube"])
        && d.identificar("203.0.113.3", host: "").texto == "Mistral, OpenRouter" && d.identificar("203.0.113.9", host: "").certeza == .sin && d.identificar("203.0.113.9", host: "a.1e100.net").certeza == .varios && d.identificar("203.0.113.9", host: "x.fbcdn.net").texto.hasPrefix("Meta") && d.identificar("203.0.113.9", host: "lb.github.com").texto == "GitHub" && d.identificar("203.0.113.9", host: "github.com.malo.example").certeza == .sin)
    let nt = interpretarNettop(",bytes_in,bytes_out,\nclaude.12,300,40,\ntcp4 10.0.0.2:5000<->203.0.113.1:443,300,40,\nClaude Helper.77,1,2,\ntcp6 fe80::1.6000<->2001:db8::1.443,10,20,\n")
    ver("API: datos por conexión según nettop", nt["12|TCP|5000|203.0.113.1|443"]?.entra == 300 && nt["77|TCP|6000|2001:db8::1|443"]?.sale == 20)
    var hoy = ahora, entra = 300, ipDe = ["api.anthropic.com": ["203.0.113.1"], "api.openai.com": ["203.0.113.4"]]
    let c = Contador(carpeta: tmp, resolver: { ipDe[$0] ?? [] }, nettop: { "claude.12,\(entra),0,\ntcp4 10.0.0.2:5000<->203.0.113.1:443,\(entra),0,\n" })
    func con(_ pid: Int, _ ip: String, _ l: Int) -> Conexion { Conexion(id: "\(pid)|TCP|\(l)|\(ip)|443", programa: pid == 12 ? "claude" : "node", ruta: "", entrante: false, ip: ip, puerto: 443, servicio: "", alcance: .internet, proto: "TCP", estado: "", pid: pid) }
    e.inventario = f; e.agentes = []
    e.conexiones = [con(12, "203.0.113.1", 5000), con(99, "203.0.113.1", 7000)]
    c.resolverSiToca([inv], ahora: hoy, esperar: true)
    var (r1, a1) = c.ver(e, [inv], ahora: hoy)
    ver("API: lo que abre un hijo cuenta para su proyecto", r1.filas.count == 1 && r1.filas.first?.de == "Biblioteca" && r1.filas.first?.programa == "claude" && r1.filas.first?.certeza == .probable && r1.filas.first?.abiertas == 1 && r1.dueños.count == 1)
    ver("API: al principio aprende sin avisar", a1.isEmpty && r1.aprendiendoHasta != nil && r1.filas.first?.bytes == 0)
    entra = 1300; hoy.addTimeInterval(31)
    (r1, a1) = c.ver(e, [inv], ahora: hoy)
    ver("API: la misma conexión cuenta una vez y suma lo nuevo", r1.filas.first?.nConexiones == 1 && r1.filas.first?.bytes == 1000)
    e.conexiones = [con(12, "203.0.113.4", 5001)]
    (r1, a1) = c.ver(e, [inv], ahora: hoy)
    ver("API: un servicio «no conectado» avisa como posible", a1.map(\.titulo) == ["Posible uso de OpenAI en Biblioteca"] && r1.filas.first { $0.servicio.hasPrefix("Claude") }?.estado == "Vista antes")
    hoy = ahora.addingTimeInterval(4 * 86400); ipDe["api.mistral.ai"] = ["203.0.113.6"]
    c.resolverSiToca([inv], ahora: hoy, esperar: true)
    e.conexiones = [con(12, "203.0.113.6", 5002)]
    let a2 = c.ver(e, [inv], ahora: hoy).1.map(\.titulo), a3 = c.ver(e, [inv], ahora: hoy).1
    ver("API: después avisa una vez de cada servicio nuevo", a2 == ["Biblioteca usa Mistral por primera vez"] && a3.isEmpty)
    c.guardar()
    let c2 = Contador(carpeta: tmp, resolver: { _ in [] }, nettop: { "" }); c2.cargar()
    let vieja = c2.ver(Estado(), [], ahora: hoy).0.filas.count, limpia = c2.ver(Estado(), [], ahora: ahora.addingTimeInterval(32 * 86400)).0.filas.count
    ver("API: se guarda 30 días", vieja == 3 && limpia == 1 && (datosDeArchivo(tmp.path + "/conexiones-api.json")?.st_mode ?? 0) & 0o777 == 0o600)
}

/// Qué se reconoce de los inventarios en este Mac. Solo lectura. Uso: monitor --reconocer <archivo>…
func informeInventario(_ rutas: [String]) {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString), ii = Inventarios(carpeta: tmp), c = Contador(carpeta: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    for r in rutas { do { try ii.importar(URL(fileURLWithPath: r)) } catch { print(r, error.localizedDescription) } }
    var e = Estado()
    e.procesos = (try? leerProcesos()) ?? []; e.inicio = leerInicio()
    if let r = try? leerRed(e.procesos) { (e.conexiones, e.puertos, e.redParcial) = r }
    for i in e.procesos.indices { e.procesos[i].firma = Firma(tipo: .local) }
    e.fichas = LectorIA().fichas(e.procesos, ii.nombres(AjustesIA()))
    e.inventario = ii.foto(e, ahora: Date())
    ii.refrescar(e.inventario, e, visible: true, ahora: Date()); sleep(3)
    e.inventario = ii.foto(e, ahora: Date()); e.agentes = armarAgentes(e)
    for i in e.conexiones.indices where e.conexiones[i].alcance == .internet { e.conexiones[i].host = resolverNombre(e.conexiones[i].ip) }
    c.resolverSiToca(ii.lista, ahora: Date(), esperar: true)
    for g in e.inventario.grupos {
        print("== \(g.inv.proyecto): \(g.inv.agentes.count) agentes")
        for q in g.inv.procesos { print("  \(q.id): " + ((g.procesos[q.id] ?? []).map { "\($0.pid)\($0.seguro ? "" : " (probable)")" }.joined(separator: ", ")) + (g.enOtro[q.id].map { "en \($0)" } ?? "")) }
        print("  agentes con proceso: \(g.agentes), herramientas en uso: \(g.herramientas), diferencias: \(g.avisos.map(\.titulo))")
        if let v = g.vivo { print("  vivo: acceso «\(v.acceso)», salud \(v.salud.map(String.init) ?? "-"), trabajando \(v.trabajando), roles \(v.roles.count), con actividad \(v.usos.keys.filter { k in g.inv.agentes.contains { $0.id == k } }.count), programados \(v.programados)") }
    }
    for (k, n) in Dictionary(grouping: c.ver(e, ii.lista, ahora: Date()).0.filas, by: { "\($0.de) → \($0.servicio) [\($0.certeza.rawValue)] por \($0.programa)" }).mapValues({ $0.reduce(0) { $0 + $1.abiertas } }).sorted(by: { $0.key < $1.key }) { print("  API \(k): \(n)") }
}
