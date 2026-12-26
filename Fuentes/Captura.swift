import AppKit
import SwiftUI

@MainActor private func ejemplo() -> Modelo {
    let m = Modelo(demo: true)
    let apple = Firma(tipo: .apple, autor: "Volumen de sistema"), dev = Firma(tipo: .desarrollador, autor: "Empresa de Ejemplo (ABCDE12345)")
    var e = Estado()
    e.redParcial = true
    e.actualizado = Date()
    e.procesos = (1...690).map { Proceso(pid: 100 + $0, ppid: 1, usuario: "ana", cpu: Double($0 % 9), mb: 40, tiempo: "10:00",
                                         ruta: "/Applications/Ejemplo \($0).app/Contents/MacOS/Ejemplo \($0)", firma: $0 % 3 == 0 ? dev : apple) }
        + [Proceso(pid: 9, ppid: 1, usuario: "ana", cpu: 0, mb: 1, tiempo: "1", ruta: "/private/tmp/prueba", firma: Firma(tipo: .sinFirma))]
    e.conexiones = (1...60).map { Conexion(id: "\($0)", programa: "Ejemplo \($0)", ruta: "/Applications/Ejemplo \($0).app", entrante: $0 % 9 == 0, ip: "192.0.2.\($0)",
                                           puerto: 443, servicio: "Web segura", alcance: $0 % 9 == 0 ? .red : .internet, proto: "TCP", estado: "ESTABLISHED",
                                           host: $0 % 2 == 0 ? "servidor\($0).example.com" : "", firma: dev) }
    e.puertos = [22, 5000, 7000, 8080].map { Puerto(id: "\($0)", puerto: $0, servicio: nombresPuertos[$0] ?? "", programa: "Ejemplo", ruta: "/Applications/Ejemplo.app",
                                                    usuario: "ana", proto: "TCP", alcance: .todas, firma: dev) }
    e.inicio = (1...12).map { ItemInicio(archivo: "/Library/LaunchAgents/com.example.\($0).plist", tipo: "Todos los usuarios", etiqueta: "com.example.\($0)", programa: "/x",
                                        orden: "/x --agente", interprete: false, firma: $0 == 1 ? Firma(tipo: .noExiste) : dev) }
    e.cookies = (1...50).map { Cookie(id: "\($0)", navegador: "Chrome", perfil: "Default", sitio: "sitio\($0).example.com", nombre: "sesion", caduca: Date(),
                                      soloHTTPS: true, ocultaAScripts: true, rastreo: $0 % 4 == 0) }
    e.extensiones = (1...6).map { Extension_(navegador: "Chrome", perfil: "Default", clave: "clave\($0)", nombre: "Extensión \($0)", version: "1.\($0)",
                                             todosLosSitios: $0 % 2 == 0, permisos: "storage, tabs") }
    e.protecciones = [("filevault", "Cifrado del disco (FileVault)", true), ("firewall", "Cortafuegos", false), ("gatekeeper", "Control de apps (Gatekeeper)", true),
                      ("sip", "Integridad del sistema (SIP)", nil)]
        .map { Proteccion(id: $0.0, nombre: $0.1, nivel: .media, activo: $0.2, consejo: "Otros equipos de tu red pueden intentar conectarse.") }
    e.memoria = MemoriaMac(usada: 11_300, total: 16_384, presion: 1)
    for i in e.procesos.indices { e.procesos[i].mb = Double((i * 97) % 2300) + 3; e.procesos[i].huella = i % 4 != 0 }
    e.procesos[3].firma = Firma(tipo: .invalida, autor: "Firma dañada")
    e.procesos[5].firma = Firma(tipo: .pendiente)
    e.procesos[7].firma = Firma(tipo: .sinFirma)
    e.procesos[11].firma = Firma(tipo: .local, autor: "Sin identidad de desarrollador")
    for (n, i) in [3, 0, 11, 1, 5, 7, 690].enumerated() { e.procesos[i].mb = 2600 - Double(n * 30); e.procesos[i].huella = true }  // un poco de todo arriba
    e.conexiones[2].firma = Firma(tipo: .local, autor: "Sin identidad de desarrollador")
    e.conexiones[4].firma = Firma(tipo: .desconocida)
    // Un agente con lo que ha lanzado, otro dentro, y conexiones locales.
    let ruta = "/Applications/Claude.app/Contents/MacOS/Claude", cli = "/opt/homebrew/bin/claude", autor = Firma(tipo: .desarrollador, autor: "Anthropic PBC (EJEMPLO)")
    func p(_ pid: Int, _ padre: Int, _ r: String, _ f: Firma, _ mb: Double) -> Proceso {
        Proceso(pid: pid, ppid: padre, usuario: "ana", cpu: 3.2, mb: mb, tiempo: "02:10:00", ruta: r, huella: true, inicio: UInt64(pid), uid: getuid(), parado: pid == 9005, firma: f)
    }
    e.procesos += [p(9001, 1, ruta, autor, 420), p(9002, 9001, "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper", autor, 180), p(9003, 9001, cli, autor, 310),
                   p(9004, 9003, "/bin/zsh", apple, 4), p(9006, 9004, "/private/tmp/compilado", Firma(tipo: .sinFirma), 12), p(9005, 1, "/Applications/Ollama.app/Contents/MacOS/Ollama", Firma(tipo: .desarrollador, autor: "Infra Technologies, Inc (EJEMPLO)"), 900)]
    e.fichas = [9001: FichaIA(producto: "Claude", orden: ruta, carpeta: "/", firmado: true), 9002: FichaIA(orden: "Claude Helper --type=gpu-process"), 9003: FichaIA(producto: "Claude Code", orden: ordenSinClaves(["claude", "--api-key", "x"]), carpeta: "/Users/ana/Proyectos/ejemplo", firmado: true),
                9004: FichaIA(orden: "/bin/zsh -c npm test"), 9006: FichaIA(orden: "/private/tmp/compilado --prueba"), 9005: FichaIA(producto: "Ollama", orden: "Ollama", carpeta: "/", firmado: true)]
    e.procesos += [p(9010, 9003, "/opt/homebrew/bin/node", Firma(tipo: .local), 60), p(9011, 1, "/opt/homebrew/bin/python3", Firma(tipo: .local), 90)]
    e.fichas[9010] = FichaIA(producto: "mcp-archivos", tipo: .mcp, clave: "script|/x/mcp-archivos/index.js", orden: "node /x/mcp-archivos/index.js", carpeta: "/", esScript: true)
    e.fichas[9011] = FichaIA(producto: "agente.py", tipo: .posible, clave: "script|/x/agente.py", orden: "python3 /x/agente.py", carpeta: "/", esScript: true)
    e.mcp = [ServidorMCP(nombre: "archivos", programa: "npx", agente: "Claude"), ServidorMCP(nombre: "tareas", programa: "Servidor remoto (dirección no mostrada)", agente: "Codex")]
    e.puertos.append(Puerto(id: "ia", puerto: 11434, servicio: "", programa: "Ollama", ruta: "/Applications/Ollama.app/Contents/MacOS/Ollama", usuario: "ana", proto: "TCP", alcance: .todas, pid: 9005, firma: autor))
    func local(_ i: Int, _ a: String, _ b: String, _ entra: Bool) -> Conexion {
        Conexion(id: "l\(i)\(entra)", programa: a, ruta: "/Applications/\(a).app/Contents/MacOS/\(a)", entrante: entra, ip: "127.0.0.1", puerto: 3000 + i, servicio: "", alcance: .local, proto: "TCP", estado: "ESTABLISHED", pid: 9003, pareja: b, firma: dev)
    }
    for i in 1...5 { e.conexiones += [local(i, "Editor", "Servidor (PID \(80 + i))", false), local(i, "Servidor", "Editor (PID 9003)", true)] }
    e.conexiones.append(local(9, "Impresora", "", false))
    ponerEjemplosNuevos(&e)
    _ = recalcular(&e, [:])
    var mm = Memoria()
    mm.marcar(crearMarcas([e.procesos[7], e.procesos[9]], .legitimo, e)); mm.marcar(crearMarcas([e.conexiones[1]], .sospechoso, e))
    mm.marcar(crearMarcas([e.cookies[3]], .conocido, e)); mm.marcar(crearMarcas([e.extensiones[1]], .legitimo, e))
    _ = recalcular(&e, mm.marcas)
    m.marcas = mm.marcas
    m.estado = e
    let guardada = Retirado(tipo: .cuarentena, nombre: "Ejemplo.app", origen: "/Applications/Ejemplo.app", modo: 0o755, uid: 501, gid: 20, inodo: 1)
    m.retirados = [guardada]
    m.acciones = [RegistroAccion(accion: "Cuarentena", objeto: "Ejemplo.app", ruta: "/Applications/Ejemplo.app", resultado: "Ejemplo.app está en cuarentena y ninguno de sus procesos sigue abierto.", ok: true, retirado: guardada.id),
                  RegistroAccion(accion: "Cerrar", objeto: "Editor (PID 88)", ruta: "/Applications/Editor.app/Contents/MacOS/Editor", resultado: "Editor sigue abierto: recibió la orden de cerrarse y no la ha cumplido.", ok: false),
                  RegistroAccion(accion: "Pausar", objeto: "Ollama (PID 9005)", ruta: "/Applications/Ollama.app/Contents/MacOS/Ollama", resultado: "Ollama está en pausa.", ok: true, pausados: [SelloProceso(pid: 9005, inicio: 9005, ruta: "")])]
    m.agentesManuales = AjustesIA(nombres: ["script|/x/mi.py": "mi.py"], quitados: ["programa|/x/otro": "otro"])
    ponerRendimiento(m)
    m.notificaciones = false
    m.arranque = false
    m.ignorados = ["inicio:" + e.inicio[0].id]
    m.eventos = (1...7).map { Evento(fecha: Date().addingTimeInterval(Double(-$0) * 4000), nivel: $0 % 2 == 0 ? .media : .baja,
                                     titulo: "Ejemplo \($0) se conectó a internet por primera vez", detalle: "192.0.2.\($0):443") }
    return m
}

/// La tabla de más a la izquierda. Otra puede tener por casualidad tantas filas como secciones hay.
@MainActor private func barraLateral(_ v: NSView) -> NSTableView? {
    func todas(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(todas) }
    return todas(v).compactMap { $0 as? NSTableView }.filter { $0.numberOfRows == Seccion.allCases.count }.min { $0.convert($0.bounds, to: v).minX < $1.convert($1.bounds, to: v).minX }
}

/// 24 horas inventadas, con un rato en que el Mac dormía y otro sin leer la gráfica.
@MainActor private func ponerRendimiento(_ m: Modelo) {
    let ahora = Date(), t0 = ahora.timeIntervalSince1970, gb = 1e9
    func onda(_ t: Double, _ periodo: Double, _ fase: Double = 0) -> Double { 0.5 + 0.35 * sin(t / periodo * 2 * .pi + fase) + 0.15 * sin(t / periodo * 7.3 + fase) }
    func punto(_ t: Double) -> PuntoRend {
        let cpu = 20 + 60 * onda(t, 5200), sinGPU = (t0 - t) > 9 * 3600 && (t0 - t) < 11 * 3600
        return PuntoRend(t: t, v: [cpu, sinGPU ? nil : max(0, 70 * onda(t, 8000, 2)), 60 + 20 * onda(t, 40_000), (t0 - t) > 15 * 3600 && (t0 - t) < 16 * 3600 ? 1 : 0,
                                   3e7 * pow(onda(t, 1900), 3), 1.4e7 * pow(onda(t, 1100, 1), 2), 6e6 * pow(onda(t, 700), 4), 8e5 * onda(t, 2300, 3), 6 + 14 * cpu / 100, 68, (t0 - t) < 1200 ? 1 : 0, 900,
                                   48 + 38 * onda(t, 5200), 57 + 40 * onda(t, 5200), sinGPU ? nil : 45 + 30 * onda(t, 8000, 2), 33 + 3 * onda(t, 30_000)])
    }
    var h = HistorialRend(stride(from: 1435.0, to: 11, by: -1).filter { !(380..<620).contains($0) }.map { punto((t0 / 60).rounded(.down) * 60 - $0 * 60) }, ahora: t0)
    for s in stride(from: 600.0, through: 0, by: -2) where !(130..<215).contains(s) { h.meter(punto(t0 - s)) }
    var x = Muestra()
    x.fecha = ahora; x.cpu = UsoCPU(total: 47, usuario: 35, sistema: 12, nucleos: [31, 28, 22, 19, 88, 74, 66, 48]); x.clases = ClasesNucleo(rendimiento: [4, 5, 6, 7], eficiencia: [0, 1, 2, 3]); x.carga = [5.2, 4.1, 3.6]
    x.gpu = UsoGPU(uso: 38, memoriaMB: 1310); x.hayGpuPid = true
    x.ram = DatosRAM(total: 16_384, usada: 11_300, apps: 6_900, reservada: 2_300, comprimida: 2_100, cache: 3_900, swap: 900, swapTotal: 2_048, presion: 1)
    x.lee = 1.2e7; x.escribe = 3.4e6; x.baja = 2.1e6; x.sube = 3.1e5; x.bajaEsMinimo = true
    x.volumenes = [Volumen(ruta: "/", total: 494 * gb, libre: 221 * gb), Volumen(ruta: "/Volumes/Copia de ejemplo", total: 2000 * gb, libre: 140 * gb), Volumen(ruta: "/Volumes/Instalador de ejemplo", total: 0.6 * gb, libre: 0, soloLectura: true)]
    x.bateria = DatosBateria(carga: 68, enchufado: true, cargando: true, vatiosBateria: 18.4, vatiosMac: 12.6, ciclos: 120, minutos: 74); x.termico = 1; do { let u = punto(t0).v.suffix(4).map { $0 ?? 50 }; x.temp = Temperaturas(cpu: GrupoTemp([2 * u[0] - u[1], u[0], u[1]]), gpu: GrupoTemp([u[2] - 2, u[2] + 2]), bateria: GrupoTemp([u[3] - 1, u[3] + 1])) }; x.encendido = 3 * 86400 + 5 * 3600
    for (i, p) in m.estado.procesos.prefix(14).enumerated() { x.redPid[p.pid] = (baja: Double(14 - i) * 41_000, sube: Double(i % 5) * 9_000); if i % 3 == 0 { x.gpuPid[p.pid] = Double(14 - i) * 0.9 } }
    x.gpuPid[9011] = 14; x.redPid[9011] = (baja: 9e5, sube: 1.2e5)
    for i in m.estado.procesos.indices where i % 40 < 6 { m.estado.procesos[i].lee = Double(i % 7) * 340_000; m.estado.procesos[i].escribe = Double(i % 5) * 120_000 }
    m.estado.inventario.deProyecto = [9011: "Biblioteca de ejemplo", 9010: "Recetas de ejemplo", 110: "Biblioteca de ejemplo"]
    if !m.estado.procesos.contains(where: { $0.pid == Int(getpid()) }) {
        var yo = Proceso(pid: Int(getpid()), ppid: 1, usuario: "ejemplo", cpu: 0.8, mb: 118, tiempo: "1:00:00", ruta: "/Applications/Argos.app/Contents/MacOS/monitor", huella: true)
        yo.lee = 0; yo.escribe = 2_000; yo.uid = getuid(); yo.firma = Firma(tipo: .apple); m.estado.procesos.append(yo)
    }
    x.hijosCPU = 0.3
    if !m.estado.procesos.contains(where: { $0.pid == 9801 }) { m.estado.procesos += (1...6).map { Proceso(pid: 9800 + $0, ppid: 1, usuario: "ana", cpu: 92, mb: 71, tiempo: "20:00", ruta: "/Applications/cálculo de ejemplo", firma: Firma(tipo: .apple)) } }
    m.rend.foto = FotoRend(muestra: x, historial: h, avisos: [AvisoRend(fecha: ahora.addingTimeInterval(-15.4 * 3600), clave: "presion", titulo: "Presión de memoria crítica", detalle: "Al Mac le falta RAM y puede ir muy lento. Cierra algún programa que use mucha memoria.")], ajustes: AjustesRend(), smart: "Correcto")
}

/// Con «leyendo» activado no se consulta el Mac: solo se ve lo inventado.
@MainActor private func ejemploDeDefensas(_ m: Modelo) {
    let c = m.centroFw, x = m.centroXP
    c.leyendo = true; x.leyendo = true
    var f = FotoFw(activo: true, bloqueaTodo: false, sigiloso: true, firmadas: true)
    f.apps = [EntradaFw(ruta: "/Applications/Ejemplo.app", bloquea: true), EntradaFw(ruta: "/Applications/Servidor de ejemplo.app", bloquea: false), EntradaFw(ruta: "/usr/libexec/ejemplod", bloquea: false)]
    f.configuracion = "anchor \"com.apple/*\"\nload anchor \"com.apple\" from \"/etc/pf.anchors/com.apple\""; f.grupoCargado = true; f.leido = Date()
    c.foto = f; c.siguen = true
    let r = ReglaPf(direccion: "203.0.113.5", puerto: "443"); var r2 = ReglaPf(sentido: .entra, proto: .tcp, puerto: "8080"); r2.activa = false
    c.guardado = GuardadoFw(reglas: [r, r2], apps: [ReglaApp(ruta: "/Applications/Ejemplo.app", bloquear: true, antes: .nada)], mantener: false)
    c.activas = ReglasActivas(encendido: true, macOS: ["anchor \"com.apple/*\" all"], otras: [], mias: textoPf(r))
    var a = FotoXP()
    a.definiciones = VersionXP(version: "5300", fecha: Date(timeIntervalSinceNow: -4 * 86400)); a.limpiador = VersionXP(version: "170", fecha: Date(timeIntervalSinceNow: -40 * 86400))
    a.alAbrir = true; a.enSegundoPlano = true; a.ajustes = interpretarAjustes(["AutomaticDownload": 1, "CriticalUpdateInstall": 0, "ConfigDataInstall": 1]); a.ajustesLeidos = true
    a.actividad = ActividadXP(analisis: Date(timeIntervalSinceNow: -9000), terminado: Date(timeIntervalSinceNow: -8800), actualizo: nil, comportamiento: 12, menciones: 0, lineas: 20); a.leido = Date()
    x.foto = a
    let s = m.centroFirmar
    s.identidad = Identidad(huella: "0123456789ABCDEF0123456789ABCDEF01234567", caduca: Date(timeIntervalSinceNow: 7000 * 86400))
    s.ficha = FichaFirma(ruta: "/Applications/Mi grabadora.app", esApp: true, firma: Firma(tipo: .local), id: "local.ejemplo.grabadora", permisos: ["com.apple.security.device.audio-input"], huella: "", componentes: ["/Contents/Helpers/ayudante", ""], conserva: 1, avisos: [], abierto: ["Mi grabadora (PID 512)"])
    s.firmadas = [RegistroFirma(id: UUID(), ruta: "/Applications/Otra de ejemplo.app", huella: "", cert: "", identificador: "")]
    s.sellos = [Sello(ruta: "/Users/ana/proyecto/tarea.py", sha256: ""), Sello(ruta: "/Users/ana/bin/copia.sh", sha256: ""), Sello(ruta: "/Users/ana/Documents/informe.py", sha256: "")]
    s.estados = [s.sellos[0].id: .intacto, s.sellos[1].id: .cambiado]
    s.quieto = true
}

/// Protección, inventarios y conexiones con API, con datos inventados.
private func ponerEjemplosNuevos(_ e: inout Estado) {
    let ahora = Date(), hace = { (m: Double) in ahora.addingTimeInterval(-m * 60) }
    var g = FotoGuardia()
    g.listas = [.elastic: FichaLista(fecha: hace(300), entradas: 83, descartadas: 3), .spamhaus: FichaLista(fecha: hace(300), entradas: 1860), .bazaar: FichaLista(), .threatfox: FichaLista()]
    g.reglasMac = (584, 16); g.analizados = 612; g.resumen = "Proyecto: 214 archivos, sin coincidencias."
    g.coincidencias = [Coincidencia(ruta: "/Users/ana/Library/Application Support/ejemplo/ayudante", sello: "1", motivos: ["Elastic: MacOS_Trojan_Ejemplo", "MalwareBazaar: misma huella SHA-256"])]
    g.señuelos = [Señuelo(ruta: "/Users/ana/Documents/Señuelo de Argos (no tocar).docx", inodo: 1, huella: ""), Señuelo(ruta: "/Users/ana/Desktop/Señuelo de Argos (no tocar).xlsx", inodo: 2, huella: "", como: .cambiado)]
    g.incidentes = [Incidente(clave: "comportamiento|/private/tmp/compilado", programa: "compilado", ruta: "/private/tmp/compilado", nivel: .alta, señales: [Señal.descargado.rawValue, Señal.arranque.rawValue, Señal.conecta.rawValue, Señal.sinAutor.rawValue], fecha: hace(20), sucesos: [
        Suceso(fecha: hace(95), tipo: .archivo, texto: "macOS marcó compilado como descargado de internet"), Suceso(fecha: hace(60), tipo: .programa, texto: "Se abrió compilado (PID 9006). Lo abrió zsh, abierto por claude, abierto por Claude"),
        Suceso(fecha: hace(59), tipo: .archivo, texto: "Cambió /Users/ana/Library/LaunchAgents/com.example.ayuda.plist", posible: true), Suceso(fecha: hace(58), tipo: .inicio, texto: "Se creó su inicio automático: com.example.ayuda"),
        Suceso(fecha: hace(57), tipo: .programa, texto: "compilado abrió curl (PID 9007)"), Suceso(fecha: hace(56), tipo: .conexion, texto: "Primera conexión con 203.0.113.5:4444"),
        Suceso(fecha: hace(55), tipo: .lista, texto: "203.0.113.5:4444 está en ThreatFox"), Suceso(fecha: hace(10), tipo: .accion, texto: "Tú: pausar. compilado está en pausa.")], sospechosos: [9006])]
    e.guardia = g
    var i = Inventario()
    i.proyecto = "Biblioteca de ejemplo"; i.carpeta = "/Users/ana/Proyectos/biblioteca"
    let papeles = [("indice", "Indexador", "1 · Catálogo", "Ordena las fichas por autor."), ("revisor", "Revisor", "1 · Catálogo", "Busca fichas repetidas."), ("lector", "Lector", "2 · Consulta", "Responde preguntas sobre los libros.")]
    i.agentes = papeles.map { AgenteInv(id: $0.0, nombre: $0.1, equipo: $0.2, proveedor: "claude_code", modelo: "modelo-grande", esfuerzo: "high", respaldo: .init(proveedor: "x", modelo: "modelo-corto"), que_hace: $0.3) }
    i.procesos = [ProcesoInv(id: "srv", nombre: "Catálogo", coincide_comando: "s.py", puerto: 4501, siempre_activo: true), ProcesoInv(id: "copia", nombre: "Copia de seguridad", coincide_comando: "c"), ProcesoInv(id: "mcp", nombre: "Servidor MCP del catálogo", coincide_comando: "m.py")]
    i.inicios = [InicioInv(id: "com.example.1", que_hace: "Ordena las fichas cada noche")]; i.herramientas = [HerramientaInv(id: "sqlite3", uso: "Guarda las fichas")]
    i.servicios = [ServicioInv(id: "claude", host: "api.anthropic.com", uso: "Modelos", estado: "en uso"), ServicioInv(id: "huggingface", host: "huggingface.co", uso: "Modelos libres", estado: "no conectado")]
    var v = EnVivo()
    v.salud = true; v.trabajando = true; v.paso = "Lector"; v.clavePaso = "lector"; v.avance = 63; v.desde = hace(40); v.programados = 14; v.proximo = ahora.addingTimeInterval(86400)
    v.roles = Dictionary(uniqueKeysWithValues: i.agentes.map { ($0.id, RolVivo(nombre: $0.titulo, modelo: "modelo-grande", esfuerzo: "high")) }); v.usos = ["indice": UsoRol(ultima: hace(50), bien: true, hoy: 3, segundos: 40), "revisor": UsoRol(ultima: hace(45), bien: false, hoy: 1, segundos: 9)]
    var gr = GrupoInv(inv: i)
    gr.procesos = ["srv": [Visto(pid: 9011, seguro: true)], "copia": [Visto(pid: 110, seguro: false)]]; gr.vivo = v; gr.herramientas = ["sqlite3": 1]
    gr.avisos = [AvisoInv(fuente: "api", clave: "x", titulo: "Agente nuevo en Biblioteca de ejemplo: Traductor", detalle: "No está en tu inventario. Modelo: modelo-corto.")]
    var j = Inventario()
    j.proyecto = "Recetas de ejemplo"; j.carpeta = "/Users/ana/Proyectos/recetas"
    j.agentes = [AgenteInv(id: "buscador", nombre: "Buscador", que_hace: "Busca recetas de temporada.", archivo: "cocina/buscador.py"), AgenteInv(id: "menus", nombre: "Menús", que_hace: "Prepara el menú de la semana.", archivos: ["cocina/menus.py", "cocina/fotos.py"])]
    j.procesos = [ProcesoInv(id: "panel", nombre: "Panel de recetas", coincide_comando: "web.py", puerto: 4502)]
    var gj = GrupoInv(inv: j); gj.procesos = ["panel": [Visto(pid: 9010, seguro: true)]]
    e.inventario.grupos = [gj, gr]
    e.inventario.reconocidos = [9011: (i.proyecto, "Catálogo")]
    func u(_ de: String, _ p: String, _ s: String, _ c: Certeza, _ n: Int, _ b: Double, _ ab: Int) -> UsoAPI { var x = UsoAPI(de: de, programa: p, servicio: s, certeza: c, primera: hace(4000), ultima: hace(ab > 0 ? 0 : 200), dias: [claveDia(ahora): DiaUso(conexiones: n, entra: b, sale: b / 9)]); x.abiertas = ab; return x }
    e.api = FotoAPI(filas: [u("Claude Code", "claude", "Claude (Anthropic)", .probable, 14, 8_300_000, 2), u("Biblioteca de ejemplo", "node", "Google (varios servicios)", .varios, 4, 120_000, 0), u("Biblioteca de ejemplo", "python3", "Mistral", .probable, 2, 940_000, 0), u("Biblioteca de ejemplo", "curl", "Sin identificar", .sin, 9, 0, 1)],
                    identificadas: ["1": Identificado(texto: "Claude (Anthropic)", certeza: .probable), "2": Identificado(texto: "Google (varios servicios)", certeza: .varios)], dueños: ["1": "Claude Code", "2": "Biblioteca de ejemplo"], aprendiendoHasta: ahora.addingTimeInterval(2 * 86400), conBytes: true)
}

/// Foto recargada, con zonas muy claras y muy oscuras juntas: el peor caso para leer encima.
private func fotoDificil() -> CGImage? {
    let c = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    for x in 0..<32 { for y in 0..<20 {
        let n = (x * 7 + y * 13) % 5
        c?.setFillColor(n == 0 ? .white : n == 1 ? .black : CGColor(red: Double(x) / 32, green: Double(y) / 20, blue: n == 2 ? 1 : 0.2, alpha: 1))
        c?.fill(CGRect(x: x * 50, y: y * 50, width: 50, height: 50))
    } }
    return c?.makeImage()
}

private func vistas(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(vistas) }

/// Uso: monitor --refresco
@MainActor func medirRefresco(_ m: Modelo, _ liso: Apariencia) -> Bool {
    let baja = NSSize(width: 1180, height: 720)
    // Coste de un refresco con la tabla de procesos abierta: ocurre cada 5 segundos.
    m.recorrido.ir(.procesos)
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: baja), styleMask: [.titled], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: Principal().environmentObject(m).environmentObject(liso).frame(minWidth: 900, minHeight: 520))
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    let antes = clock()
    for _ in 0..<5 {
        for i in m.estado.procesos.indices { m.estado.procesos[i].mb += Double((i * 31) % 7) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }
    let coste = Double(clock() - antes) / Double(CLOCKS_PER_SEC) / 5
    print("\(coste < 0.5 ? "ok    " : "FALLO ") refresco de \(m.estado.procesos.count) procesos: \(Int(coste * 1000)) ms de CPU")
    w.contentView = nil
    w.close()
    return coste < 0.5
}
@MainActor func soloRefresco() -> Bool { NSApplication.shared.setActivationPolicy(.prohibited); return medirRefresco(ejemplo(), Apariencia(demo: true)) }

/// Dibuja las vistas con datos ficticios, sin mostrar ninguna ventana ni leer la pantalla. Uso: monitor --captura <carpeta>
@MainActor func capturar(en carpeta: URL) -> Bool {
    setbuf(stdout, nil)
    NSApplication.shared.setActivationPolicy(.prohibited)
    var bien = true
    func fallo(_ t: String) { print("FALLO  " + t); bien = false }
    func dibujar<V: View>(_ nombre: String, _ tema: Tema, _ tam: NSSize, _ v: V, alDibujar: (NSView) -> Void = { _ in }) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: tam), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = tema.aspecto
        w.contentView = NSHostingView(rootView: v)
        w.setContentSize(tam)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        guard let marco = w.contentView?.superview, let b = marco.bitmapImageRepForCachingDisplay(in: marco.bounds) else { return fallo(nombre) }
        // Comprobación del fallo que escondía «Inicio»: nada debe ser más alto que la ventana.
        if let s = vistas(marco).first(where: { $0 is NSSplitView }), s.frame.height > marco.bounds.height + 1 { fallo("\(nombre): el contenido mide \(s.frame.height) y no cabe") }
        alDibujar(marco)
        marco.cacheDisplay(in: marco.bounds, to: b)
        do {
            guard let png = b.representation(using: .png, properties: [:]) else { return fallo(nombre) }
            try png.write(to: carpeta.appendingPathComponent(nombre + ".png"))
            print("ok     " + nombre)
        } catch { fallo("\(nombre): \(error.localizedDescription)") }
        w.contentView = nil  // si no, sigue redibujándose con cada cambio y falsea los tiempos
        w.close()
    }
    do { try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true) } catch { print(error.localizedDescription); return false }
    let m = ejemplo(), liso = Apariencia(demo: true), foto = Apariencia(demo: true), ventana = NSSize(width: 1180, height: 1560), baja = NSSize(width: 1180, height: 720)
    foto.fondo = fotoDificil()
    foto.intensidad = 1
    func app(_ a: Apariencia) -> some View { Principal().environmentObject(m).environmentObject(a).frame(minWidth: 900, minHeight: 520) }
    func panel(_ a: Apariencia) -> some View { VistaPanel().environmentObject(m).environmentObject(a).background { Fondo().environmentObject(a) } }
    m.recorrido.ir(.procesos)
    if !medirRefresco(m, liso) { bien = false }  // antes que nada: las ventanas de las capturas falsean la medida
    m.recorrido = Recorrido()
    dibujar("inicio-claro", .claro, ventana, app(liso))
    dibujar("inicio-oscuro", .oscuro, ventana, app(liso))
    dibujar("inicio-fondo-claro", .claro, ventana, app(foto))
    dibujar("inicio-fondo-oscuro", .oscuro, ventana, app(foto))
    dibujar("inicio-estrecho", .claro, NSSize(width: 560, height: 2000), panel(liso))
    // Desde cada sección, «Inicio» debe verse en la barra lateral y responder al elegirlo.
    for s in Seccion.allCases where s != .resumen {
        m.recorrido.ir(s)
        dibujar("seccion-" + s.icono, .claro, baja, app(liso)) { marco in
            guard let t = barraLateral(marco) else {
                return fallo("\(s.rawValue): no está la barra lateral")
            }
            if !marco.bounds.contains(t.convert(t.rect(ofRow: 0), to: marco)) { fallo("\(s.rawValue): «Inicio» queda fuera de la ventana") }
        }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: baja), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: app(liso))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // Con el Mac cargado, la barra lateral puede tardar: se espera a que esté y a que responda.
        let limite = Date().addingTimeInterval(10)
        func barra() -> NSTableView? { barraLateral(w.contentView!) }
        while barra() == nil, Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        barra()?.selectRowIndexes([0], byExtendingSelection: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        while !m.recorrido.enInicio, Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        if m.recorrido.enInicio, m.recorrido.anteriores.last?.seccion == s { print("ok     volver a Inicio desde \(s.rawValue)") } else { fallo("volver a Inicio desde \(s.rawValue)") }
        w.contentView = nil  // si no, sigue redibujándose con cada cambio y falsea los tiempos
        w.close()
    }
    probarBarraViva(m, liso) { if $1 { print("ok     " + $0) } else { fallo($0) } }
    m.recorrido.ir(.conexiones)
    dibujar("conexiones-fondo-oscuro", .oscuro, baja, app(foto))
    dibujar("conexiones-fondo-claro", .claro, baja, app(foto))
    for (tema, n) in [(Tema.claro, "claro"), (.oscuro, "oscuro")] {
        m.recorrido.ir(.conexiones, filtro: "Local")
        dibujar("local-" + n, tema, baja, app(liso))
        for (r, alto) in [(nil, 1560), (Recurso.cpu, 1240), (.gpu, 960), (.temp, 1500), (.ram, 1400), (.disco, 1500), (.red, 1100), (.energia, 1000)] as [(Recurso?, CGFloat)] {
            m.rend.periodo = r == .cpu || r == .ram || r == .energia ? .dia : r == .disco ? .hora : .cinco
            m.recorrido.ir(.rendimiento, filtro: r?.rawValue)
            dibujar("rendimiento-\(r.map { "\($0)" } ?? "todo")-" + n, tema, NSSize(width: 1180, height: alto), app(liso))
        }
        dibujar("barra-" + n, tema, NSSize(width: 900, height: 180), LaminaBarra())
        dibujar("barra-panel-" + n, tema, NSSize(width: 370, height: 800), PanelBarra(c: m.rend, s: SegundoPlano(demo: true)) { _, _ in }.environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor)))
        if let con = m.rend.foto.muestra {  // como si los sensores no estuvieran
            m.rend.foto.muestra?.temp = Temperaturas()
            dibujar("barra-panel-sin-sensores-" + n, tema, NSSize(width: 370, height: 800), PanelBarra(c: m.rend, s: SegundoPlano(demo: true)) { _, _ in }.environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor)))
            m.recorrido.ir(.rendimiento, filtro: Recurso.temp.rawValue)
            dibujar("rendimiento-temp-sin-sensores-" + n, tema, NSSize(width: 1180, height: 1100), app(liso))
            m.rend.foto.muestra = con
        }
        dibujar("barra-panel-segundo-plano-" + n, tema, NSSize(width: 370, height: 800), PanelBarra(c: m.rend, s: SegundoPlano(demo: true), conVentana: false) { _, _ in }.environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor)))
        let corto = m.estado  // nombres largos y las cifras más anchas que pueden salir
        m.estado.procesos = m.estado.procesos.map { p in
            var y = Proceso(pid: p.pid, ppid: p.ppid, usuario: p.usuario, cpu: p.cpu * 20, mb: 12_345, tiempo: p.tiempo, ruta: p.ruta + " Ayudante de renderizado con nombre larguísimo", huella: true)
            y.uid = p.uid; y.inicio = p.inicio; y.firma = p.firma
            return y
        }
        dibujar("barra-panel-largo-" + n, tema, NSSize(width: 370, height: 800), PanelBarra(c: m.rend, s: SegundoPlano(demo: true)) { _, _ in }.environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor)))
        m.estado = corto
        dibujar("ajustes-barra-" + n, tema, NSSize(width: 560, height: 900), AjustesBarraVista(c: m.barra, conMuesca: true))
        do {  // 2.3
            let (parcial, avisan) = (m.estado.redParcial, m.notificaciones)
            m.estado.redParcial = false; m.notificaciones = true; ejemploSemana(m)
            m.recorrido.ir(.conexiones, filtro: nil); dibujar("red-completa-" + n, tema, baja, app(liso))
            m.recorrido.ir(.inicio); dibujar("inicio-automatico-" + n, tema, baja, app(liso))
            for t in TramoRed.allCases { dibujar("internet-\(t.rawValue)-" + n, tema, NSSize(width: 820, height: 640), BloqueTrafico(t: m.estado.trafico, tramo: t).padding().fixedSize(horizontal: false, vertical: true).environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor))) }
            m.recorrido.ir(.semana); dibujar("semana-" + n, tema, NSSize(width: 1180, height: 1900), app(liso))
            m.avisador.a.silencio = true
            dibujar("ajustes-avisos-" + n, tema, NSSize(width: 560, height: 700), AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).environmentObject(m).environmentObject(liso))
            m.notificaciones = false
            m.avisador.a.iphone = true; m.avisador.iphone.ejemplo(.concedido, textoDePrueba(.enviado(horaDeAlarma(Date(), margen: 2)), enviada: Date()))
            dibujar("ajustes-iphone-" + n, tema, NSSize(width: 560, height: 860), AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).environmentObject(m).environmentObject(liso))
            m.avisador.a.iphoneDetalle = true
            dibujar("ajustes-iphone-detalle-" + n, tema, NSSize(width: 560, height: 860), AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).environmentObject(m).environmentObject(liso))
            m.avisador.a.iphone = false; m.avisador.a.iphoneDetalle = false; m.avisador.iphone.ejemplo(.negado, "macOS tiene negado el permiso de Recordatorios. Actívalo en Ajustes del Sistema y vuelve a encenderlo aquí.")
            dibujar("ajustes-iphone-negado-" + n, tema, NSSize(width: 560, height: 760), AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).environmentObject(m).environmentObject(liso))
            m.avisador.iphone.ejemplo(.sinPedir, "")
            dibujar("ajustes-permisos-" + n, tema, NSSize(width: 560, height: 700), VistaPermisos(tel: m.avisador.iphone, ejemplo: HechosPermisos(notificaciones: true, recordatorios: .concedido, disco: false, arranque: true)).environmentObject(m).environmentObject(liso))
            dibujar("ajustes-avisos-sin-permiso-" + n, tema, NSSize(width: 560, height: 360), AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).environmentObject(m).environmentObject(liso))
            if n == "claro" { for (o, r) in [("", m.resumenSemanal), ("-oculto", m.resumenSemanal.oculto { ocultarDatos($0, usuario: "ana", nombre: "", equipo: "") })] { if let d = pdfDelResumen(r, oculto: !o.isEmpty) { try? d.write(to: carpeta.appendingPathComponent("semana\(o).pdf")) } else { fallo("PDF") } } }
            (m.estado.redParcial, m.notificaciones) = (parcial, avisan)
        }
        dibujar("ajustes-rendimiento-" + n, tema, NSSize(width: 560, height: 960), AjustesRendimiento(c: m.rend))
        m.recorrido.ir(.agentes)
        dibujar("agentes-" + n, tema, NSSize(width: 1180, height: 2900), app(liso))
        m.recorrido.ir(.agentes, filtro: "Conexiones con API")
        dibujar("api-" + n, tema, baja, app(liso))
        m.recorrido.ir(.conexiones, filtro: "Agentes")
        dibujar("conexiones-agentes-" + n, tema, baja, app(liso))
        m.recorrido.ir(.proteccion)
        dibujar("proteccion-" + n, tema, NSSize(width: 1180, height: 2300), app(liso))
        ejemploDeDefensas(m)
        m.recorrido.ir(.proteccion, filtro: "Cortafuegos")
        dibujar("cortafuegos-" + n, tema, NSSize(width: 1180, height: 1700), app(liso))
        m.recorrido.ir(.proteccion, filtro: "Antivirus de macOS")
        dibujar("antivirus-" + n, tema, NSSize(width: 1180, height: 1400), app(liso))
        m.recorrido.ir(.firmar)
        dibujar("firmar-" + n, tema, NSSize(width: 1180, height: 1500), app(liso))
        if let f = m.centroFirmar.ficha { dibujar("confirmar-firma-" + n, tema, NSSize(width: 520, height: 620), VistaConfirmar(p: peticionFirma(.firmar(f), hayCertificado: true)) { _ in }) }
        dibujar("confirmar-certificado-" + n, tema, NSSize(width: 520, height: 400), VistaConfirmar(p: peticionFirma(.crear(nil), hayCertificado: false)) { _ in })
        m.recorrido.ir(.proteccion)
        dibujar("regla-" + n, tema, NSSize(width: 480, height: 340), FormularioRegla(b: Borrador(regla: ReglaPf(direccion: "203.0.113.5", puerto: "443"))) { _ in })
        if case .success(let p) = peticionFw(.agregar(ReglaPf(direccion: "203.0.113.5", puerto: "443")), EntornoRed(), GuardadoFw()) { dibujar("confirmar-regla-" + n, tema, NSSize(width: 520, height: 470), VistaConfirmar(p: p) { _ in }) }
        if case .success(let p) = peticionFw(.agregar(ReglaPf(direccion: "192.168.1.1")), EntornoRed(router: ["192.168.1.1"]), GuardadoFw()) { dibujar("confirmar-peligro-" + n, tema, NSSize(width: 520, height: 340), VistaConfirmar(p: p) { _ in }) }
        dibujar("ajustes-proteccion-" + n, tema, NSSize(width: 560, height: 560), AjustesProteccion().environmentObject(m).environmentObject(liso))
        m.recorrido.ir(.historial, filtro: "Acciones")
        m.ultimo = Resultado(ok: true, texto: "Ollama está en pausa.")
        dibujar("acciones-" + n, tema, baja, app(liso))
        m.ultimo = nil
        let clase = m.estado.agentes.first { $0.producto == "Claude" }.map { entradas($0, m.estado) } ?? []
        var pedido: Peticion?
        for x in clase { if case .pedir(let q)? = x.gesto, case .cerrar? = q.orden { pedido = q } }
        if let pedido {
            var respuestas: [Bool] = []
            dibujar("confirmar-" + n, tema, NSSize(width: 520, height: 460), VistaConfirmar(p: pedido) { respuestas.append($0) }.background(Color(nsColor: .windowBackgroundColor))) { marco in
                guard let w = marco.window, let intro = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { return fallo("no se pudo probar Intro") }
                _ = w.performKeyEquivalent(with: intro)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                if respuestas == [false] { print("ok     Intro cancela") } else { fallo("Intro no cancela: \(respuestas)") }
            }
        } else { fallo("confirmar-" + n) }
    }
    m.recorrido.ir(.agentes)
    dibujar("agentes-arbol", .oscuro, NSSize(width: 900, height: 1700), VStack { ForEach(m.estado.agentes) { TarjetaAgente(a: $0, abierta: true) } }.padding()
        .environmentObject(m).environmentObject(liso).background(Color(nsColor: .windowBackgroundColor)))
    m.ultimo = Resultado(ok: true, texto: "Ollama está en pausa.")
    m.recorrido.ir(.proteccion)
    dibujar("proteccion-fondo-oscuro", .oscuro, NSSize(width: 1180, height: 2300), app(foto))
    m.recorrido.ir(.rendimiento)
    m.rend.periodo = .dia
    dibujar("rendimiento-fondo-oscuro", .oscuro, NSSize(width: 1180, height: 1560), app(foto))
    dibujar("rendimiento-fondo-claro", .claro, NSSize(width: 1180, height: 1560), app(foto))
    dibujar("rendimiento-estrecho", .claro, NSSize(width: 900, height: 1900), app(liso))
    let guardada = m.rend.foto
    m.rend.foto = { var f = FotoRend(); f.muestra = Muestra(); return f }()
    dibujar("rendimiento-sin-datos", .claro, NSSize(width: 1180, height: 1560), app(liso))
    m.rend.foto = guardada
    m.recorrido.ir(.agentes)
    dibujar("agentes-fondo-oscuro", .oscuro, NSSize(width: 1180, height: 1900), app(foto))
    m.ultimo = nil
    m.recorrido.ir(.procesos)
    dibujar("procesos-oscuro", .oscuro, baja, app(liso))
    dibujar("procesos-fondo-claro", .claro, baja, app(foto))
    for (n, a, t) in [("ajustes-claro", liso, Tema.claro), ("ajustes-fondo-oscuro", foto, .oscuro)] {
        dibujar(n, t, NSSize(width: 560, height: 700), AjustesApariencia().environmentObject(m).environmentObject(a))
    }
    for (n, t) in [("claro", Tema.claro), ("oscuro", .oscuro)] {
        dibujar("ajustes-segundo-plano-" + n, t, NSSize(width: 560, height: 420), Form { Section("General") { ConmutadorArranque() }; AjustesSegundoPlano(s: SegundoPlano(demo: true)) }.formStyle(.grouped).environmentObject(m).environmentObject(liso))
        dibujar("aviso-segundo-plano-" + n, t, NSSize(width: 300, height: 130), AvisoSegundoPlano {}.background(Color(nsColor: .windowBackgroundColor)))
    }
    dibujar("ajustes-marcas", .claro, NSSize(width: 560, height: 420), AjustesMarcas().environmentObject(m).environmentObject(liso))
    return bien
}

/// Una semana inventada para el resumen, el consumo de internet y el inicio automático.
@MainActor private func ejemploSemana(_ m: Modelo) {
    let ahora = Date()
    var t = Trafico()
    for d in (0..<24).reversed() where d % 7 != 3 {
        let x = Double(24 - d)
        t.sumar([1: Bytes(baja: 4e8 + 3e7 * x, sube: 6e7), 2: Bytes(baja: 1.2e8, sube: 3e8 / x), 3: Bytes(baja: 9e6 * x, sube: 2e6), 4: Bytes(baja: 3e6, sube: 1e6)], segundos: 32_000,
                nombres: [1: "Navegador", 2: "Copias de fotos", 3: "Correo", 4: "Relojería"], proyectos: [2: "Mi proyecto"], ahora: ahora.addingTimeInterval(Double(-d) * 86400))
    }
    m.estado.trafico = t
    if !m.estado.inicio.contains(where: \.esExtension) {
        for i in m.estado.inicio.indices { m.estado.inicio[i].desde = ahora.addingTimeInterval(Double(-i) * 9e5); m.estado.inicio[i].estado = i % 3 == 0 ? "No está activo ahora" : "Activo ahora" }
        var a = ItemInicio(archivo: "/Applications/Falsa.app/Contents/Library/LoginItems/Ayuda.app", tipo: tipoDeApp, etiqueta: "Ayuda", programa: "/x", orden: "/x", interprete: false), b = ItemInicio(archivo: archivoExtensiones, tipo: tipoExtension, etiqueta: "com.example.filtro", programa: "/x", orden: "/x", interprete: false)
        a.estado = "Falsa. Activo ahora"; b.estado = "Falsa. De red. Activa"; m.estado.inicio += [a, b]
    }
    m.eventos += [Evento(fecha: ahora.addingTimeInterval(-90_000), nivel: .alta, titulo: "Copias de fotos arranca solo y tiene una señal de alerta", detalle: "/Users/ana/Library/LaunchAgents/com.example.fotos.plist"),
                  Evento(fecha: ahora.addingTimeInterval(-200_000), nivel: .media, titulo: "Nuevo inicio automático: com.example.reloj", detalle: "/Users/ana/Library/LaunchAgents/com.example.reloj.plist")].filter { x in !m.eventos.contains { $0.titulo == x.titulo } }
}
