import Foundation
import ServiceManagement
import SwiftUI
import UserNotifications

/// Guarda resultados lentos (firmas y nombres de red) y los calcula en segundo plano.
final class Cache<V> {
    private var datos: [String: V] = [:]
    private let candado = NSLock(), cola = OperationQueue(), provisional: V, calcular: (String) -> V

    init(hilos: Int, provisional: V, calcular: @escaping (String) -> V) {
        self.provisional = provisional
        self.calcular = calcular
        cola.maxConcurrentOperationCount = hilos
        cola.qualityOfService = .utility
    }

    /// Lo que se guardó en otra sesión, con la fecha en que se comprobó.
    private var guardados: [String: V] = [:]
    func precargar(_ d: [String: V]) { candado.lock(); guardados = d; candado.unlock() }
    var copia: [String: V] { candado.lock(); defer { candado.unlock() }; return datos }
    func valor(_ clave: String, sobre dato: String) -> V {
        candado.lock()
        defer { candado.unlock() }
        if let v = datos[clave] { return v }
        if let v = guardados.removeValue(forKey: clave) { datos[clave] = v; return v }
        if datos.count > 5000 { datos.removeAll() }
        datos[clave] = provisional
        cola.addOperation { [self] in
            let v = calcular(dato)
            candado.lock()
            datos[clave] = v
            candado.unlock()
        }
        return provisional
    }
}

/// Lee el sistema en una cola propia. No toca la interfaz.
final class Motor {
    static var carpeta = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/MonitorSeguridad")
    private let carpeta: URL, archivo: URL
    let guardia: Guardia, inventarios: Inventarios, cortafuegos: Cortafuegos, firmador: Firmador
    private var vigiaProgramas = VigiaProgramas(), ajustesRend = AjustesRend()
    var alRendimiento: ([AvisoRend]) -> Void = { _ in }, alMayor: (String?) -> Void = { _ in }, alMinuto: () -> Void = {}
    func ajustar(_ a: AjustesRend) { cola.async { [self] in ajustesRend = a } }
    private let contador: Contador, libro: LibroTrafico
    private var viendoAgentes = false, avisosAPI: [AvisoInv] = []
    /// La interfaz dice si se está viendo Agentes: solo entonces se pregunta a menudo por su estado.
    func ver(agentes: Bool) { cola.async { [self] in if agentes != viendoAgentes { viendoAgentes = agentes; if agentes { inventarios.refrescar(estado.inventario, estado, visible: true, ahora: Date()) } } } }
    init(carpeta: URL = Motor.carpeta, conRed: Bool = true) { self.carpeta = carpeta; cortafuegos = Cortafuegos(carpeta: carpeta); firmador = Firmador(carpeta: carpeta); guardia = Guardia(carpeta: carpeta, conRed: conRed); inventarios = Inventarios(carpeta: carpeta); contador = Contador(carpeta: carpeta); libro = LibroTrafico(carpeta: carpeta); firmasGuardadas = FirmasGuardadas(carpeta); archivo = carpeta.appendingPathComponent("historial.json") }
    private let cola = DispatchQueue(label: "monitor", qos: .utility)
    private let firmas = Cache(hilos: 2, provisional: Firma(tipo: .pendiente), calcular: leerFirma)
    private let nombres = Cache(hilos: 4, provisional: "", calcular: resolverNombre)
    private let lector = LectorIA(), procesos = LectorProcesos(), firmasGuardadas: FirmasGuardadas
    private var ultimaGuardada = Date.distantPast, ultimasProtecciones = Date.distantPast, sellos: [String: String] = [:], viendoProcesos = false, viendoRed = false, ultimaRedSistema = Date.distantPast, redSistema: [Socket]?, visible = false, cada = 0.0
    /// La ventana a la vista: cada 5 segundos. Cerrada, minimizada, tapada o en bajo consumo: cada 9, y nunca más de 10.
    func ver(ventana: Bool, procesos: Bool, red: Bool) { cola.async { [self] in viendoProcesos = procesos; if red, !viendoRed { ultimaRedSistema = .distantPast }; viendoRed = red; if ventana != visible { visible = ventana; ponerRitmo(ya: ventana) } } }
    private func ponerRitmo(ya: Bool = false) {
        let s: Double = visible && !ProcessInfo.processInfo.isLowPowerModeEnabled ? 5 : 9
        guard s != cada || ya else { return }
        cada = s
        reloj?.schedule(deadline: .now() + (ya ? 0 : s), repeating: s, leeway: .milliseconds(900))
    }
    /// Verdadero si cambió alguno de estos archivos o carpetas, o si hace una hora que no se leen.
    private func cambio(_ k: String, _ s: String) -> Bool { let t = s + "|\(Int(Date().timeIntervalSince1970 / 3600))"; defer { sellos[k] = t }; return sellos[k] != t }
    private var estado = Estado(), memoria = Memoria(), reloj: DispatchSourceTimer?, ultimaLenta = Date.distantPast, rotas: [MarcaRota] = []
    var alActualizar: (Estado, Memoria) -> Void = { _, _ in }
    var alAvisar: ([Evento]) -> Void = { _ in }

    func arrancar() {
        cola.async { [self] in
            try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let d = try? Data(contentsOf: archivo) {
                if let m = try? JSONDecoder().decode(Memoria.self, from: d) {
                    memoria = m
                } else {
                    try? FileManager.default.moveItem(at: archivo, to: archivo.appendingPathExtension("dañado"))
                }
            }
            guardia.alCambiar = { [weak self] in self?.refrescar() }
            inventarios.alCambiar = { [weak self] in self?.refrescar() }
            inventarios.cargar()
            contador.cargar()
            libro.cargar()
            estado.trafico = libro.t
            guardia.arrancar()
            firmas.precargar(firmasGuardadas.leer())
            let t = DispatchSource.makeTimerSource(queue: cola)
            cada = 9
            t.schedule(deadline: .now(), repeating: cada, leeway: .milliseconds(900))
            t.setEventHandler { [weak self] in self?.revisar() }
            t.resume()
            reloj = t
        }
    }

    /// Lo que ha gastado cada proceso en internet desde la última lectura.
    func sumarRed(_ d: [Int: Bytes], _ segundos: Double) { cola.async { [self] in guard !estado.procesos.isEmpty else { return }; libro.sumar(d, segundos: segundos, estado); estado.trafico = libro.t } }
    func revisarAhora() { cola.async { [self] in ultimaLenta = .distantPast; ultimasProtecciones = .distantPast; sellos = [:]; revisar() } }

    func ignorar(_ id: String, _ si: Bool) {
        cola.async { [self] in
            if si { memoria.ignorados.insert(id) } else { memoria.ignorados.remove(id) }
            guardar()
            alActualizar(estado, memoria)
        }
    }

    /// nil quita la marca y vuelve el color automático.
    func marcar(_ nuevas: [String: Marca?]) {
        cola.async { [self] in
            memoria.marcar(nuevas)
            rotas = recalcular(&estado, memoria.marcas)
            guardar()
            alActualizar(estado, memoria)
        }
    }

    func registrar(_ r: RegistroAccion) {
        cola.async { [self] in
            memoria.acciones.append(r)
            ultimaLenta = .distantPast
            revisar()  // guarda y enseña ya cómo quedó
        }
    }

    func ajustarAgentes(_ a: AjustesIA) {
        cola.async { [self] in
            memoria.agentes = a
            guardar()
            revisar()
        }
    }

    /// La protección o un inventario terminó algo: se enseña sin esperar a la próxima revisión.
    private var refrescoPedido = false, huellaGuardada = 0
    private func refrescar() {
        cola.async { [self] in
            guard estado.actualizado != nil, !refrescoPedido else { return }
            refrescoPedido = true
            cola.asyncAfter(deadline: .now() + 0.4) { [self] in
                refrescoPedido = false
                let malas = estado.guardia.malas
                estado.guardia = guardia.foto()
                estado.guardia.malas = malas
                estado.inventario = inventarios.foto(estado, ahora: Date())
                rotas = recalcular(&estado, memoria.marcas)
                alActualizar(estado, memoria)
            }
        }
    }

    func guardarYa() { cola.sync { guardar(); contador.guardar(); libro.guardar(); firmasGuardadas.guardar(firmas.copia) } }

    private func guardar() {
        ultimaGuardada = Date()
        do {
            try JSONEncoder().encode(memoria).write(to: archivo, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archivo.path)
            estado.errores["historial"] = nil
        } catch { estado.errores["historial"] = error.localizedDescription }
    }

    /// Una consulta por programa y revisión, aunque tenga muchos procesos y conexiones.
    private var firmasDeEstaVez: [String: Firma] = [:]
    private func firma(_ ruta: String) -> Firma {
        if let f = firmasDeEstaVez[ruta] { return f }
        let f = consultarFirma(ruta)
        firmasDeEstaVez[ruta] = f
        return f
    }
    private func consultarFirma(_ ruta: String) -> Firma {
        guard ruta.hasPrefix("/") else { return Firma(tipo: .desconocida) }
        if enCarpetaProtegida(ruta) { return firmaProtegida }  // ni siquiera se mira la fecha
        // La fecha y el inodo entran en la clave para volver a comprobar el programa si cambia.
        var s = stat()
        let hay = stat(ruta, &s) == 0
        return firmas.valor(hay ? "\(ruta)|\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)|\(s.st_ino)|\(s.st_size)" : ruta + "|0", sobre: ruta)
    }

    private func intentar<T>(_ nombre: String, _ fn: () throws -> T) -> T? {
        do {
            let r = try fn()
            estado.errores[nombre] = nil
            return r
        } catch {
            estado.errores[nombre] = error.localizedDescription
            return nil
        }
    }

    private var tareas: [ItemInicio] = []
    /// Aparte: macOS puede dejar esta lectura esperando a que alguien responda un permiso, y la vigilancia no debe pararse con ella.
    private let colaNavegadores = DispatchQueue(label: "navegadores", qos: .utility)
    private var leyendo: Date?, selloNavegadores = ("", ""), navegadoresLeidos = false
    private func pedirNavegadores(_ ahora: Date) {
        if let l = leyendo { if ahora.timeIntervalSince(l) > 45 { estado.navegadoresSinLeer = [esperandoPermiso] }; return }
        leyendo = ahora
        let antes = sellos["navegadores"] == nil ? ("", "") : selloNavegadores, safari = UserDefaults.standard.bool(forKey: "safari"), repetir = !estado.avisosCookies.isEmpty
        sellos["navegadores"] = "1"
        colaNavegadores.async { [self] in
            let r = leerNavegadores(safari: safari, antes: antes, repetir: repetir)
            cola.async { [self] in
                leyendo = nil; selloNavegadores = (r.selloCookies, r.selloExtensiones); estado.navegadoresSinLeer = r.sinLeer
                if let c = r.cookies { estado.cookies = c; estado.avisosCookies = r.avisos }
                if let x = r.extensiones { estado.extensiones = x }
                if !navegadoresLeidos { navegadoresLeidos = true; revisar() }
            }
        }
    }
    private(set) var vecesRevisado = 0  // para las pruebas
    private func revisar() {
        vecesRevisado += 1
        let ahora = Date(), lenta = ahora.timeIntervalSince(ultimaLenta) >= 60
        firmasDeEstaVez.removeAll(keepingCapacity: true)
        if let p = intentar("procesos", { try procesos.leer(conPs: viendoProcesos, conMemoria: visible) }) { estado.procesos = p }
        // Lo del sistema, cada minuto; cada 5 segundos si se está viendo la red.
        if lenta || viendoRed || (visible && ahora.timeIntervalSince(ultimaRedSistema) >= 30) { ultimaRedSistema = ahora; redSistema = leerRedSistema(estado.procesos) }
        let red = intentar("conexiones") { try leerRed(estado.procesos, conNetstat: lenta && redSistema == nil, sistema: redSistema) }
        if let red { (estado.conexiones, estado.puertos, estado.redParcial) = red }
        if lenta {
            ultimaLenta = ahora
            // Las que necesitan lanzar herramientas, cada 5 minutos. El resto se mira cada minuto y se relee solo si cambió.
            let protecciones = ahora.timeIntervalSince(ultimasProtecciones) >= 295
            if protecciones { firmador.vigilar(); ultimasProtecciones = ahora; estado.protecciones = leerProtecciones(); tareas = leerCrontab() }
            if cambio("inicio", selloDeInicio()) || protecciones { estado.inicio = leerInicio(tareas: tareas, activos: interpretarLaunchctl(ejecutar("/bin/launchctl", ["list"], limite: 5).salida)) }
            if cambio("mcp", selloDeMCP()) { estado.mcp = leerMCP() }
            pedirNavegadores(ahora)
            ponerRitmo()
        }
        estado.memoria = leerMemoriaMac()
        for i in estado.procesos.indices where estado.procesos[i].firma.tipo != .noExiste && !estado.procesos[i].zombi { estado.procesos[i].firma = firma(estado.procesos[i].ruta) }
        for i in estado.puertos.indices { estado.puertos[i].firma = firma(estado.puertos[i].ruta) }
        for i in estado.inicio.indices { estado.inicio[i].firma = firma(estado.inicio[i].programa) }
        for i in estado.conexiones.indices {
            let c = estado.conexiones[i]
            estado.conexiones[i].firma = firma(c.ruta)
            if c.alcance != .local { estado.conexiones[i].host = nombres.valor(c.ip, sobre: c.ip) }
        }
        estado.fichas = lector.fichas(estado.procesos, inventarios.nombres(memoria.agentes))
        estado.inventario = inventarios.foto(estado, ahora: ahora)
        let malas = guardia.malas(estado.conexiones)
        estado.guardia = guardia.foto()
        estado.guardia.malas = malas
        rotas = recalcular(&estado, memoria.marcas)
        (estado.api, avisosAPI) = contador.ver(estado, inventarios.lista, ahora: ahora)
        guardia.ver(estado, memoria)
        inventarios.refrescar(estado.inventario, estado, visible: viendoAgentes, ahora: ahora)
        let avisos = buscarNovedades(red: red != nil, lenta: lenta, ahora: ahora)
        let altos = vigiaProgramas.ver(usoPorPrograma(estado.procesos, deProyecto: estado.inventario.deProyecto, incluirProyectos: ajustesRend.incluirProyectos), ajustesRend, ramMac: (estado.memoria?.total ?? 0), ahora: ahora)
        if !altos.isEmpty { alRendimiento(altos) }
        alMayor(elQueMasUsa(estado.procesos))
        estado.actualizado = ahora
        if lenta || !avisos.isEmpty {
            memoria.limpiar(antesDe: ahora.addingTimeInterval(-30 * 86400))
            // Lo nuevo se guarda enseguida. Si solo cambió la hora en que se vio algo por última vez, cada 5 minutos.
            let huella = memoria.huella
            if huella != huellaGuardada || !avisos.isEmpty || ahora.timeIntervalSince(ultimaGuardada) >= 300 { huellaGuardada = huella; guardar(); contador.guardar(); libro.guardar(); firmasGuardadas.guardar(firmas.copia) }
        }
        alActualizar(estado, memoria)
        if !avisos.isEmpty { alAvisar(avisos) }
        if lenta { alMinuto() }
    }

    private func buscarNovedades(red: Bool, lenta: Bool, ahora: Date) -> [Evento] {
        var avisos: [Evento] = []
        func anotar(_ nivel: Nivel, _ titulo: String, _ detalle: String, avisar: Bool = true, ir: Seccion = .historial, busca: String = "") {
            let e = Evento(fecha: ahora, nivel: nivel, titulo: titulo, detalle: detalle, ir: ir.rawValue, busca: busca)
            memoria.eventos.append(e)
            if avisar { avisos.append(e) }
        }
        if red {
            for c in estado.conexiones {
                var d = Destino(programa: c.programa, ip: c.ip, puerto: c.puerto, entrante: c.entrante, host: c.host, primera: ahora, ultima: ahora)
                if var previo = memoria.destinos[d.id] {
                    previo.ultima = ahora
                    if !c.host.isEmpty { previo.host = c.host }
                    d = previo
                }
                memoria.destinos[d.id] = d
            }
            let puertos = estado.puertos.filter { $0.expuesto && $0.proto == "TCP" }
                .map { (identidad($0.ruta, $0.programa) + "|" + ($0.puerto < 49152 ? String($0.puerto) : "variable"), $0) }
            // El de un agente ya sale con su propio aviso.
            let deAgentes = Set(estado.agentes.flatMap(\.expuestos).map(\.id))
            // La primera vez que se ven los procesos del sistema se aprende lo que ya había: no es nuevo, es que antes no se veía.
            let ajenos = Set(estado.procesos.lazy.filter { $0.uid != getuid() }.map(\.pid))
            let aprendiendoSistema = redSistema != nil && memoria.vistos["red-sistema"] == nil
            if aprendiendoSistema {
                memoria.vistos["red-sistema"] = ["sí"]
                if memoria.vistos["puerto"] != nil { _ = memoria.novedades("puerto", puertos.filter { ajenos.contains($0.1.pid) }) }
                if memoria.vistos["programa"] != nil { _ = memoria.novedades("programa", estado.conexiones.filter { $0.alcance == .internet && ajenos.contains($0.pid) }.map { (identidad($0.ruta, $0.programa), $0) }) }
                if memoria.vistos["hallazgo"] != nil { _ = memoria.novedades("hallazgo", estado.hallazgos.filter { $0.id.hasPrefix("puerto:") || $0.id.hasPrefix("destino:") }.map { ($0.id, $0) }) }
            }
            for p in memoria.novedades("puerto", puertos) where !deAgentes.contains(p.id) { anotar(.media, "\(p.programa) abrió el puerto \(p.puerto) a la red", p.ruta, ir: .puertos, busca: p.programa) }
            let programas = estado.conexiones.filter { $0.alcance == .internet }.map { (identidad($0.ruta, $0.programa), $0) }
            for c in memoria.novedades("programa", programas) {
                anotar(.baja, "\(c.programa) se conectó a internet por primera vez", "\(c.ip):\(c.puerto)\n\(c.ruta)", avisar: false)
            }
        }
        if lenta {
            // Los que antes no se miraban van aparte: la primera vez se aprenden sin avisar.
            for (tipo, l) in [("inicio", estado.inicio.filter { !$0.deApp && !$0.esExtension }), ("inicio-app", estado.inicio.filter(\.deApp)), ("extension-sistema", estado.inicio.filter(\.esExtension))] {
                for i in memoria.novedades(tipo, l.map { ($0.id, $0) }) { anotar(.media, i.esExtension ? "Nueva extensión del sistema: \(i.etiqueta)" : "Nuevo inicio automático: \(i.etiqueta)", i.archivo, ir: .inicio, busca: i.etiqueta) }
            }
        }
        // La primera vez se aprende, así que hay que esperar a haberlas podido leer todas.
        if navegadoresLeidos, estado.navegadoresSinLeer.isEmpty || memoria.vistos["extension"] != nil {
            for x in memoria.novedades("extension", estado.extensiones.map { ($0.id, $0) }) {
                anotar(.media, "Nueva extensión en \(x.navegador): \(x.nombre)", x.clave, ir: .extensiones, busca: x.nombre)
            }
        }
        // Se espera a tener las firmas: sin ellas un agente puede no reconocerse, y la primera vez se aprendería a medias.
        if !estado.procesos.contains(where: { $0.firma.tipo == .pendiente && !$0.zombi && !enCarpetaProtegida($0.ruta) }) {
            for a in memoria.novedades("agente", estado.agentes.map { ($0.clave, $0) }) {
                anotar(.media, (a.tipo == .agente ? "Agente nuevo en marcha: " : a.tipo.rawValue + " nuevo en marcha: ") + a.producto, a.raiz.ruta, ir: .agentes)
            }
        }
        for g in estado.inventario.grupos {
            var evaluadas: Set<String> = ["parado"]
            if red { evaluadas.insert("puertos") }
            if lenta { evaluadas.insert("inicio") }
            if g.vivo?.roles.isEmpty == false { evaluadas.insert("api") }
            for a in memoria.avisosNuevos(g.inv.proyecto, g.avisos, evaluadas: evaluadas) { anotar(a.nivel, a.titulo, a.detalle, ir: .agentes) }
        }
        for a in firmador.tomarAvisos() { anotar(a.nivel, a.titulo, a.detalle, ir: .firmar) }
        for a in avisosAPI { anotar(a.nivel, a.titulo, a.detalle, ir: .agentes) }
        for r in memoria.marcasRotas(rotas) {
            anotar(r.firma.sinIdentidad ? .alta : .media, "Cambió la firma de \(r.nombre)", "Tu marca ya no se aplica y vuelve el color automático. Firma actual: \(r.firma.tipo.rawValue).")
        }
        // Se espera a que terminen las firmas para que la primera revisión aprenda también esos hallazgos.
        if memoria.vistos["hallazgo"] != nil || !estado.procesos.contains(where: { $0.firma.tipo == .pendiente && !$0.zombi && !enCarpetaProtegida($0.ruta) }) {
            for h in memoria.novedades("hallazgo", estado.hallazgos.map { ($0.id, $0) }) where !memoria.ignorados.contains(h.id) {
                anotar(h.nivel, h.titulo, h.detalle, avisar: true, ir: .resumen)
            }
        }
        return avisos
    }
}

@MainActor
final class Modelo: ObservableObject {
    @Published var estado = Estado()
    @Published var eventos: [Evento] = []
    @Published var destinos: [Destino] = []
    @Published var ignorados: Set<String> = []
    @Published var arranque = SMAppService.mainApp.status == .enabled
    @Published var mensaje = ""
    @Published var safari = UserDefaults.standard.bool(forKey: "safari") {
        didSet { UserDefaults.standard.set(safari, forKey: "safari"); motor.revisarAhora() }
    }
    @Published var marcas: [String: Marca] = [:]
    @Published var recorrido = Recorrido() { didSet { if recorrido.actual.seccion != oldValue.actual.seccion { decirQueSeVe() } } }
    @Published var avisoInventario = ""
    private func decirQueSeVe() {
        motor.ver(agentes: visible && recorrido.actual.seccion == .agentes)
        motor.ver(ventana: visible || panelAbierto, procesos: visible && recorrido.actual.seccion == .procesos, red: visible && [.conexiones, .puertos].contains(recorrido.actual.seccion))
        rend.ver(panelAbierto ? .seccion : !visible ? .oculta : recorrido.actual.seccion == .rendimiento ? .seccion : recorrido.actual.seccion == .resumen ? .inicio : .otra)
        if visible || panelAbierto, let g = guardado { pintarEstado(g.0, g.1, g.2) }
    }
    @Published var notificaciones: Bool?
    @Published var acciones: [RegistroAccion] = []
    @Published var retirados: [Retirado] = []
    @Published var peticion: Peticion?
    @Published var agentesManuales = AjustesIA()
    @Published var lineaPedida: String?
    @Published var irAPid: Int?  // fila que hay que buscar en Procesos
    @Published var enCurso: String?
    @Published var ultimo: Resultado?
    /// Con la ventana cerrada solo se refresca si cambia algo que se ve en la barra de menús.
    private var guardado: (Estado, Memoria, [Retirado])?, huellaPintada = 0
    var visible = false { didSet { if visible != oldValue { decirQueSeVe() } } }
    /// El panel de la barra de menús necesita los procesos al día aunque la ventana esté cerrada.
    var panelAbierto = false { didSet { if panelAbierto != oldValue { decirQueSeVe() } } }
    let motor = Motor(), barra: CentroBarra
    lazy var centroFw = CentroFw(motor.cortafuegos)
    let centroXP = CentroXP(), rend = CentroRend()
    lazy var centroFirmar = CentroFirmar(motor.firmador)
    var pendientes: [Hallazgo] { estado.hallazgos.filter { !ignorados.contains($0.id) } }
    private var todas: [Recomendacion] { estado.actualizado == nil ? [] : recomendar(estado, arranque: arranque, notificaciones: notificaciones) }
    var recomendaciones: [Recomendacion] { todas.filter { !ignorados.contains($0.id) } }
    var reconocidas: [Recomendacion] { todas.filter { ignorados.contains($0.id) } }

    /// El filtro de la sección actual vive en el recorrido, para que las tarjetas lo elijan y Atrás lo recupere.
    func filtro(_ inicial: String) -> Binding<String> {
        Binding(get: { self.recorrido.actual.filtro ?? inicial }, set: { self.recorrido.filtrar($0) })
    }

    func pasaColor<T: Clasificable>(_ x: T) -> Bool { recorrido.actual.color.map { $0 == x.v.clase && (x as? Proceso)?.zombi != true } ?? true }

    func marcar<T: Clasificable>(_ items: [T], _ clase: Clase?) { aplicar(crearMarcas(items, clase, estado)) }
    func quitarMarca(_ clave: String) { aplicar([clave: nil as Marca?]) }
    private func aplicar(_ nuevas: [String: Marca?]) {
        // Se pinta ya, sin esperar a que termine la revisión en curso.
        for (k, v) in nuevas { marcas[k] = v }
        _ = recalcular(&estado, marcas)
        motor.marcar(nuevas)
    }

    func mirarNotificaciones() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let si = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            DispatchQueue.main.async { if self.notificaciones != si { self.notificaciones = si } }
        }
    }

    /// `demo` no lee el Mac ni pide permisos: se usa para las capturas.
    init(demo: Bool = false) {
        barra = CentroBarra(demo: demo || Self.sinNotificaciones); avisador = Avisador(demo: demo || Self.sinNotificaciones)
        if demo { return }
        DispatchQueue.global(qos: .utility).async { [c = Motor.carpeta] in apretarPermisos(c) }
        rend.motor.alRed = { [motor] d, s in motor.sumarRed(d, s) }
        rend.motor.alAjustes = { [motor] a in motor.ajustar(a) }
        rend.avisar = { [avisador] l in avisador.meter(l) }
        motor.alRendimiento = { [rend] a in rend.motor.anotar(a) }
        motor.alMayor = { [rend] s in rend.motor.anotarMayor(s) }
        defer { motor.arrancar(); rend.arrancar(notificar: !Self.sinNotificaciones) }
        if Self.sinNotificaciones { conectar(); return }
        conectar()
        reapuntarArranque()
        motor.alAvisar = { [weak self] avisos in
            DispatchQueue.main.async { self?.avisador.meter(avisos.map { AvisoMac(nivel: $0.nivel, titulo: $0.titulo, detalle: $0.detalle, ir: $0.ir ?? "", busca: $0.busca ?? "") }) }
        }
        motor.alMinuto = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                let x = tocaResumen(Date(), ultimo: UserDefaults.standard.string(forKey: "semanaAvisada"))
                if x.avisar { self.avisador.meter([AvisoMac(tipo: .resumen, titulo: "Tu resumen de la semana está listo", detalle: "Lo que cambió en tu Mac en los últimos 7 días.", ir: Seccion.semana.rawValue)]) }
                if x.clave != UserDefaults.standard.string(forKey: "semanaAvisada") { UserDefaults.standard.set(x.clave, forKey: "semanaAvisada") }
            }
        }
        // El permiso no se pide aquí: solo cuando la persona las activa en Ajustes.
        mirarNotificaciones()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.mirarNotificaciones()
                self?.avisador.iphone.mirar()
                self?.avisador.vistos()
                self?.arranque = SMAppService.mainApp.status == .enabled
                UserDefaults.standard.set(self?.arranque ?? false, forKey: "inicioElegido")
            }
        }
    }
    let avisador: Avisador
    @Published var busquedaPedida: String?
    /// Lo que abre el botón de una notificación.
    func abrirAviso(_ ir: String, _ busca: String) {
        recorrido.ir(Seccion(rawValue: ir) ?? .historial)
        if !busca.isEmpty { busquedaPedida = busca }
    }
    static var sinNotificaciones = false  // solo en --recorrido
    private func conectar() {
        motor.alActualizar = { [weak self] e, m in
            let retirados = Almacen.real.lista()
            DispatchQueue.main.async {
                guard let self else { return }
                let h = self.panelAbierto ? e.actualizado.hashValue : huellaVisible(self.visible ? self.recorrido.actual.seccion : nil, e, m, retirados)
                if h != self.huellaPintada { self.huellaPintada = h; self.pintarEstado(e, m, retirados) } else { self.guardado = (e, m, retirados) }
            }
        }
    }

    private func pintarEstado(_ e: Estado, _ m: Memoria, _ r: [Retirado]) {
        guardado = nil
        estado = e
        eventos = m.eventos.reversed()
        destinos = Array(m.destinos.values)
        ignorados = m.ignorados
        marcas = m.marcas
        acciones = m.acciones.reversed()
        agentesManuales = m.agentes
        retirados = r
    }

    /// macOS apunta el arranque a una ruta. Si la app cambió de nombre o de sitio, lo que la persona había elegido se vuelve a apuntar aquí.
    /// Solo entonces: si lo apagó en Ajustes del Sistema, se queda apagado.
    static func hayQueReapuntar(elegido: Bool, rutaDeAntes: String?, ruta: String) -> Bool { elegido && rutaDeAntes != ruta }
    private func reapuntarArranque() {
        let u = UserDefaults.standard, ruta = Bundle.main.bundlePath
        if Self.hayQueReapuntar(elegido: u.object(forKey: "inicioElegido") as? Bool ?? (SMAppService.mainApp.status == .enabled), rutaDeAntes: u.string(forKey: "rutaPropia"), ruta: ruta) { ponerArranque(true) }
        u.set(ruta, forKey: "rutaPropia")
        arranque = SMAppService.mainApp.status == .enabled
        u.set(arranque, forKey: "inicioElegido")
    }
    func ponerArranque(_ si: Bool) {
        do {
            if si { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            mensaje = SMAppService.mainApp.status == .requiresApproval ? "Falta permitirlo en Ajustes del Sistema > General > Ítems de inicio." : ""
        } catch { mensaje = "No se pudo cambiar: \(error.localizedDescription)" }
        arranque = SMAppService.mainApp.status == .enabled
        UserDefaults.standard.set(arranque, forKey: "inicioElegido")
    }
}

/// Resume lo que enseña la sección a la vista. Si no cambia, la pantalla no se rehace. Sin sección, solo cuenta la barra de menús.
func huellaVisible(_ s: Seccion?, _ e: Estado, _ m: Memoria, _ r: [Retirado]) -> Int {
    var h = Hasher()
    for x in e.hallazgos { h.combine(x.id) }
    h.combine(m.ignorados); h.combine(e.errores); h.combine(e.navegadoresSinLeer)
    guard let s else { h.combine(e.actualizado == nil); return h.finalize() }
    h.combine(s)
    h.combine(e.actualizado.map { Int($0.timeIntervalSince1970 / 60) })
    func color(_ v: Veredicto) { h.combine(v.clase); h.combine(v.motivo) }
    func ps(_ x: [Proceso], todo: Bool) { for p in x { h.combine(p.pid); h.combine(p.ruta); color(p.v); h.combine(p.parado); if todo { h.combine(p.cpu); h.combine(Int(p.mb)) } } }
    h.combine(e.agentes.count); h.combine(m.marcas.count); h.combine(m.acciones.count); h.combine(m.eventos.count); h.combine(r.count)
    switch s {
    case .resumen:
        for n in [e.conexiones.count, e.puertos.count, e.procesos.count, e.inicio.count, e.cookies.count, e.extensiones.count, e.guardia.malas.count] { h.combine(n) }
        h.combine(contar(e.procesos)); h.combine(contar(e.conexiones)); h.combine(contar(e.puertos))
        for p in e.procesos.sorted(by: { $0.mb > $1.mb }).prefix(8) { h.combine(p.pid); h.combine(Int(p.mb / 10)) }
        h.combine(e.memoria.map { Int($0.usada / 100) }); h.combine(e.memoria?.presion)
        for p in e.protecciones { h.combine(p.activo) }
    case .conexiones: for c in e.conexiones { h.combine(c.id); h.combine(c.estado); h.combine(c.host); h.combine(c.firma.tipo); color(c.v); h.combine(e.api.identificadas[c.id]?.texto) }
    case .puertos: for p in e.puertos { h.combine(p.id); h.combine(p.firma.tipo); color(p.v) }
    case .procesos: ps(e.procesos, todo: true)
    case .inicio: for i in e.inicio { h.combine(i.id); h.combine(i.firma.tipo); color(i.v) }
    case .cookies: h.combine(e.cookies.count); h.combine(e.avisosCookies); for c in e.cookies { h.combine(c.id); h.combine(c.v.clase) }
    case .extensiones: for x in e.extensiones { h.combine(x.id); h.combine(x.version); color(x.v) }
    case .agentes:
        for a in e.agentes { ps(a.procesos, todo: true); h.combine(a.conexiones.count); h.combine(a.puertos.count) }
        for g in e.inventario.grupos { h.combine(g.avisos.count); h.combine(g.vivo?.acceso); h.combine(g.vivo?.paso); h.combine(g.vivo?.avance); h.combine(g.vivo?.usos.values.map(\.ultima).max()); for (k, v) in g.procesos { h.combine(k); h.combine(v.count) } }
        for u in e.api.filas { h.combine(u.abiertas); h.combine(u.nConexiones); h.combine(u.bytes) }
        h.combine(e.mcp.count); h.combine(e.inventario.grupos.count); h.combine(m.agentes.nombres); h.combine(m.agentes.quitados)
    case .proteccion:
        let f = e.guardia
        h.combine(f.tarea); h.combine(f.resumen); h.combine(f.pausa); h.combine(f.avisoDescargas); h.combine(f.analizados); h.combine(f.hayClave); h.combine(f.malas); h.combine(f.actualizando.count); h.combine(f.reglasMac.cargadas)
        for c in f.coincidencias { h.combine(c.ruta); h.combine(c.motivos) }
        for i in f.incidentes { h.combine(i.clave); h.combine(i.sucesos.count) }
        for x in f.señuelos { h.combine(x.ruta); h.combine(x.como) }
        for l in Lista.allCases { h.combine(f.listas[l]?.fecha); h.combine(f.listas[l]?.error); h.combine(f.ajustes.activa(l)) }
        h.combine(f.ajustes.descargas); h.combine(f.ajustes.analisis); h.combine(f.ajustes.comportamiento)
    case .firmar: break
    case .rendimiento: for p in e.procesos { h.combine(p.pid); h.combine(p.cpu); h.combine(Int(p.mb)); h.combine(p.lee.map { Int($0 / 1000) }); h.combine(p.escribe.map { Int($0 / 1000) }) }; h.combine(e.inventario.deProyecto.count)
    case .historial, .semana: h.combine(m.eventos.last?.id); h.combine(m.acciones.last?.id)
    }
    return h.finalize()
}

/// Firmas ya comprobadas, para no repetirlas al abrir la app. Valen para el mismo archivo (ruta, fecha, inodo y tamaño) y caducan en 7 días.
final class FirmasGuardadas {
    private struct Una: Codable { let tipo: String, autor: String, fecha: Date }
    private let archivo: URL
    private var datos: [String: Una] = [:]
    init(_ carpeta: URL) { archivo = carpeta.appendingPathComponent("firmas.json") }
    func leer(ahora: Date = Date()) -> [String: Firma] {
        guard let d = try? Data(contentsOf: archivo), let x = try? JSONDecoder().decode([String: Una].self, from: d) else { return [:] }
        datos = x.filter { ahora.timeIntervalSince($0.value.fecha) < 7 * 86400 && $0.value.fecha <= ahora }
        return datos.compactMapValues { u in TipoFirma(rawValue: u.tipo).map { Firma(tipo: $0, autor: u.autor) } }
    }
    func guardar(_ f: [String: Firma], ahora: Date = Date()) {
        // Solo resultados firmes y buenos: lo dudoso o malo se vuelve a comprobar siempre.
        let nuevas = f.filter { datos[$0.key] == nil && [.apple, .desarrollador, .local].contains($0.value.tipo) }
        guard !nuevas.isEmpty else { return }
        for (k, v) in nuevas { datos[k] = Una(tipo: v.tipo.rawValue, autor: v.autor, fecha: ahora) }
        if datos.count > 4000 { datos = datos.filter { f[$0.key] != nil } }
        guard let d = try? JSONEncoder().encode(datos) else { return }
        try? d.write(to: archivo, options: .atomic)
        chmod(archivo.path, 0o600)
    }
}

/// Añade un script a Agentes con la app cerrada, sin tocar nada más del historial. Uso: monitor --seguir <ruta del script> <nombre>
func seguirDesdeOrden(_ ruta: String, _ nombre: String, archivo: URL = Motor.carpeta.appendingPathComponent("historial.json")) -> Bool {
    guard ruta.hasPrefix("/"), let d = try? Data(contentsOf: archivo), var m = try? JSONDecoder().decode(Memoria.self, from: d) else { print("No se pudo leer el historial."); return false }
    m.agentes.nombres["script|" + rutaLimpia(ruta)] = nombre
    m.agentes.quitados["script|" + rutaLimpia(ruta)] = nil
    do {
        try JSONEncoder().encode(m).write(to: archivo, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archivo.path)
    } catch { print(error.localizedDescription); return false }
    return true
}
