import AppKit
import SwiftUI
import UserNotifications

// Todas las notificaciones pasan por aquí: se agrupan, no se repiten y respetan las horas de silencio.

struct AjustesAvisos: Codable, Equatable {
    enum Desde: Int, Codable, CaseIterable, Identifiable {
        case graves, medias, todas
        var id: Int { rawValue }
        var texto: String { ["Solo graves", "Graves e importantes", "Todas"][rawValue] }
        func pasa(_ n: Nivel) -> Bool { n.rawValue <= rawValue }
    }
    var activas = true, desde = Desde.medias, rendimiento = true, resumen = true
    var silencio = false, silencioDe = 22 * 60, silencioA = 8 * 60, gravesSiempre = true  // minutos desde medianoche
    var iphone = false, iphoneDetalle = false, iphoneMargen = 2  // minutos hasta que suena
    init() {}
    init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self), b = AjustesAvisos()
        func v<T: Decodable>(_ k: CodingKeys, _ x: T) -> T { (try? c.decode(T.self, forKey: k)) ?? x }
        activas = v(.activas, b.activas); desde = v(.desde, b.desde); rendimiento = v(.rendimiento, b.rendimiento); resumen = v(.resumen, b.resumen); silencio = v(.silencio, b.silencio); gravesSiempre = v(.gravesSiempre, b.gravesSiempre)
        iphone = v(.iphone, b.iphone); iphoneDetalle = v(.iphoneDetalle, b.iphoneDetalle); iphoneMargen = min(15, max(1, v(.iphoneMargen, b.iphoneMargen)))
        silencioDe = min(1439, max(0, v(.silencioDe, b.silencioDe))); silencioA = min(1439, max(0, v(.silencioA, b.silencioA)))
    }
    /// También cuando la franja pasa por medianoche. Si empieza y acaba a la misma hora, no hay silencio.
    func enSilencio(_ d: Date) -> Bool {
        guard silencio, silencioDe != silencioA else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: d), m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return silencioDe < silencioA ? (silencioDe..<silencioA).contains(m) : m >= silencioDe || m < silencioA
    }
}

struct AvisoMac: Equatable {
    enum Tipo: String { case seguridad, rendimiento, resumen }
    var tipo: Tipo = .seguridad
    var nivel: Nivel = .media
    var titulo: String
    var detalle: String
    var ir: String = ""
    var busca: String = ""
}
struct Notificacion: Equatable {
    var id: String, titulo: String, cuerpo: String, grupo: String, ir: String, busca: String, sonido: Bool
    // Para el iPhone: cuántos junta y de qué clase, sin decir cuáles.
    var tipo = AvisoMac.Tipo.seguridad, nivel = Nivel.media, total = 1, graves = 0
}

/// Decide qué se enseña y cuándo. No habla con macOS: así se puede probar sin enviar nada.
struct ColaAvisos {
    static let repite = 86400.0, junta = 8.0
    private(set) var pendientes: [AvisoMac] = [], callados: [AvisoMac] = []
    private var enviados: [String: Double] = [:], desde: Double?, serie = 0

    mutating func meter(_ l: [AvisoMac], _ a: AjustesAvisos, ahora: Date) {
        let t = ahora.timeIntervalSince1970
        enviados = enviados.filter { t - $0.value < Self.repite && $0.value <= t }
        guard a.activas else { return }
        for x in l {
            switch x.tipo {
            case .seguridad: guard a.desde.pasa(x.nivel) else { continue }
            case .rendimiento: guard a.rendimiento else { continue }
            case .resumen: guard a.resumen else { continue }
            }
            let k = [x.tipo.rawValue, x.titulo, x.detalle].joined(separator: "|")
            guard enviados[k] == nil else { continue }
            enviados[k] = t
            if a.enSilencio(ahora), !(a.gravesSiempre && x.tipo == .seguridad && x.nivel == .alta) { callados.append(x); if callados.count > 200 { callados.removeFirst() } }
            else { pendientes.append(x); if desde == nil { desde = t } }
        }
    }
    /// Lo que toca enseñar ya. Lo que llega casi a la vez sale en una sola notificación.
    mutating func sacar(_ a: AjustesAvisos, ahora: Date) -> [Notificacion] {
        guard a.activas else { pendientes = []; callados = []; desde = nil; return [] }
        var r: [Notificacion] = []
        if !callados.isEmpty, !a.enSilencio(ahora) { r += juntar(callados, "Mientras había silencio: "); callados = [] }
        if let d = desde, ahora.timeIntervalSince1970 - d >= Self.junta || ahora.timeIntervalSince1970 < d { r += juntar(pendientes, ""); pendientes = []; desde = nil }
        return r
    }
    private mutating func juntar(_ l: [AvisoMac], _ antes: String) -> [Notificacion] {
        [AvisoMac.Tipo.seguridad, .rendimiento, .resumen].compactMap { t in
            let x = l.filter { $0.tipo == t }.sorted { $0.nivel < $1.nivel }
            guard let p = x.first else { return nil }
            serie += 1
            let que = t == .seguridad ? "novedades de seguridad" : t == .rendimiento ? "avisos de rendimiento" : "resúmenes", mismo = Set(x.map(\.ir)).count == 1
            let graves = t == .seguridad ? x.filter { $0.nivel == .alta }.count : 0
            var n = x.count == 1 ? Notificacion(id: "argos-\(t.rawValue)-\(serie)", titulo: antes + p.titulo, cuerpo: p.detalle, grupo: t.rawValue, ir: p.ir, busca: p.busca, sonido: p.nivel == .alta)
                : Notificacion(id: "argos-\(t.rawValue)-\(serie)", titulo: antes + "\(x.count) " + que, cuerpo: x.prefix(3).map(\.titulo).joined(separator: "\n") + (x.count > 3 ? "\nY \(x.count - 3) más" : ""), grupo: t.rawValue,
                               ir: mismo ? p.ir : Seccion.historial.rawValue, busca: "", sonido: p.nivel == .alta)
            n.tipo = t; n.nivel = p.nivel; n.total = x.count; n.graves = graves
            return n
        }
    }
}

@MainActor
final class Avisador: ObservableObject {
    @Published var a: AjustesAvisos { didSet { if guarda, a != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(a), forKey: "avisos") } } }
    private var cola = ColaAvisos(), reloj: Timer?
    private let guarda: Bool, entregar: (Notificacion) -> Void
    let iphone: AvisosIphone
    /// En pruebas y capturas no se guarda ni se envía nada.
    init(demo: Bool = false) {
        guarda = !demo
        iphone = AvisosIphone(demo: demo)
        a = demo ? AjustesAvisos() : UserDefaults.standard.data(forKey: "avisos").flatMap { try? JSONDecoder().decode(AjustesAvisos.self, from: $0) } ?? AjustesAvisos()
        entregar = demo ? { _ in } : { n in
            let c = UNMutableNotificationContent()
            c.title = n.titulo; c.body = n.cuerpo; c.threadIdentifier = n.grupo; c.categoryIdentifier = "argos"; c.userInfo = ["ir": n.ir, "busca": n.busca]
            if n.sonido { c.sound = .default }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: c, trigger: nil))
        }
        if !demo { UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "argos", actions: [UNNotificationAction(identifier: "ver", title: "Ver en Argos", options: [.foreground])], intentIdentifiers: [])]) }
    }
    func meter(_ l: [AvisoMac]) { cola.meter(l, a, ahora: Date()); mirar() }
    /// El reloj solo existe mientras hay algo que esperar.
    private func mirar() {
        for n in cola.sacar(a, ahora: Date()) { repartir(n) }
        reloj?.invalidate(); reloj = nil
        let espera = !cola.pendientes.isEmpty ? ColaAvisos.junta : !cola.callados.isEmpty ? 60 : 0
        if espera > 0 { let t = Timer(timeInterval: espera, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.mirar() } }; t.tolerance = espera / 4; RunLoop.main.add(t, forMode: .common); reloj = t }
    }
    /// Si también va al iPhone, Recordatorios sonará en los dos: aquí la notificación sale ya, pero callada. Si no pudo salir, suena como siempre.
    private func repartir(_ n: Notificacion) {
        guard a.iphone, iphone.permiso == .concedido else { return entregar(n) }
        var callada = n; callada.sonido = false
        entregar(callada)
        iphone.enviar(n, a) { [entregar] si in if !si, n.sonido { entregar(n) } }
    }
    /// La persona ya está mirando Argos: lo pendiente no tiene que sonar en el iPhone.
    func vistos() { if a.iphone { iphone.vistos() } }
    func activarIphone(_ si: Bool) {
        guard guarda else { return }
        if si { iphone.encender { [weak self] ok in self?.a.iphone = ok } } else { a.iphone = false; iphone.apagar() }
    }
    /// macOS solo pregunta la primera vez. Se llama únicamente cuando la persona las activa.
    func activar(_ si: Bool, _ m: Modelo) {
        a.activas = si
        guard si, guarda else { return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if s.authorizationStatus == .notDetermined { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in DispatchQueue.main.async { m.mirarNotificaciones() } } }
                else if s.authorizationStatus == .denied { m.hacer(.ajustes(PanelMac.notificaciones)) }
            } }
        }
    }
}

struct AjustesNotificaciones: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: Avisador
    @ObservedObject var tel: AvisosIphone
    private func hora(_ k: WritableKeyPath<AjustesAvisos, Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: c.a[keyPath: k] / 60, minute: c.a[keyPath: k] % 60, second: 0, of: Date()) ?? Date() },
                set: { let d = Calendar.current.dateComponents([.hour, .minute], from: $0); c.a[keyPath: k] = (d.hour ?? 0) * 60 + (d.minute ?? 0) })
    }
    var body: some View {
        let puede = m.notificaciones == true
        Form {
            Section {
                Toggle("Notificaciones del Mac", isOn: Binding(get: { c.a.activas && puede }, set: { c.activar($0, m) }))
                if c.a.activas, puede || c.a.iphone {
                    Picker("Avisar de", selection: $c.a.desde) { ForEach(AjustesAvisos.Desde.allCases) { Text($0.texto).tag($0) } }
                    Toggle("También los de rendimiento", isOn: $c.a.rendimiento)
                    Toggle("Cuando esté el resumen de la semana", isOn: $c.a.resumen)
                }
            } footer: {
                Text(puede ? "Lo que pasa casi a la vez sale en una sola notificación, y lo mismo no se repite en 24 horas. Funcionan con la ventana cerrada." : "macOS te pedirá permiso al activarlas. Si ya dijiste que no, se abrirán sus Ajustes.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("Avisar también en el iPhone", isOn: Binding(get: { c.a.iphone && tel.permiso == .concedido }, set: { c.activarIphone($0) })).disabled(!c.a.activas || tel.ocupado)
                if c.a.iphone, tel.permiso == .concedido {
                    Toggle("Incluir el detalle", isOn: $c.a.iphoneDetalle)
                    Picker("Suena a los", selection: $c.a.iphoneMargen) { ForEach([1, 2, 5, 10], id: \.self) { Text($0 == 1 ? "1 minuto" : "\($0) minutos").tag($0) } }
                    Button("Enviar prueba al iPhone") { tel.probar(c.a) }.disabled(tel.ocupado)
                }
                if !tel.estado.isEmpty { Text(tel.estado).fixedSize(horizontal: false, vertical: true) }
                if tel.permiso == .negado { Button("Abrir Ajustes de Recordatorios") { m.hacer(.ajustes(PanelMac.recordatorios)) } }
            } footer: {
                Text(c.a.iphone && tel.permiso == .concedido ? (c.a.iphoneDetalle ? "El detalle puede llevar nombres de programas, rutas y direcciones. Pasa por iCloud y puede verse con el iPhone bloqueado." : "Llega un texto general, como «Argos: 1 aviso grave», sin programas, rutas ni direcciones.") + " Suena un poco después para dar tiempo a iCloud; en este Mac, Recordatorios también suena. Como mucho \(Recordador.tope) al día. Si abres Argos antes, se quitan." : "Argos crea un recordatorio en su propia lista de Recordatorios e iCloud lo lleva al iPhone. macOS te pedirá permiso para Recordatorios al encenderlo. Usa los mismos filtros que las notificaciones.").foregroundStyle(.secondary)
            }
            if c.a.activas, puede || c.a.iphone {
                Section {
                    Toggle("Horas de silencio", isOn: $c.a.silencio)
                    if c.a.silencio {
                        DatePicker("Desde", selection: hora(\.silencioDe), displayedComponents: .hourAndMinute)
                        DatePicker("Hasta", selection: hora(\.silencioA), displayedComponents: .hourAndMinute)
                        Toggle("Las graves avisan siempre", isOn: $c.a.gravesSiempre)
                    }
                } footer: { Text("Lo que llegue en silencio se junta y sale al terminar. Mientras tanto lo ves en Argos.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Programas que consumen mucho durante mucho rato

struct VigiaProgramas {
    private var desde: [String: Double] = [:], bien: [String: Double] = [:], dentro: Set<String> = [], ultimos: [String: Double] = [:], anterior = 0.0
    /// `uso`: % del Mac entero y MB de cada programa. Solo avisa: no cierra ni pausa nada.
    mutating func ver(_ uso: [String: (cpu: Double, mb: Double)], _ a: AjustesRend, ramMac: Double, ahora: Date) -> [AvisoRend] {
        let t = ahora.timeIntervalSince1970
        // Tras dormir, o con la app parada, no se sabe qué pasó entre medias.
        if t - anterior > 60 || t < anterior { desde = [:]; bien = [:] }
        anterior = t
        guard a.programa || a.programaRAM else { desde = [:]; bien = [:]; dentro = []; return [] }
        var r: [AvisoRend] = [], altos: Set<String> = []
        func mirar(_ clave: String, _ titulo: @autoclosure () -> String, _ detalle: @autoclosure () -> String) {
            altos.insert(clave); bien[clave] = nil
            let d = desde[clave] ?? t; desde[clave] = d
            guard t - d >= Double(a.programaMin) * 60, !dentro.contains(clave), t - (ultimos[clave] ?? -.infinity) >= VigiaRend.descanso else { return }
            dentro.insert(clave); ultimos[clave] = t
            r.append(AvisoRend(fecha: ahora, clave: clave, titulo: titulo(), detalle: detalle()))
        }
        for (n, u) in uso {
            if a.programa, u.cpu >= Double(a.programaPct) { mirar("programa:" + n, "\(n) usa mucho procesador", "Lleva \(a.programaMin) min por encima del \(a.programaPct) % del Mac. Ahora usa un \(Int(u.cpu.rounded())) %.") }
            if a.programaRAM, ramMac > 0, u.mb / ramMac * 100 >= Double(a.programaRAMPct) { mirar("ram:" + n, "\(n) usa mucha memoria", "Lleva \(a.programaMin) min por encima del \(a.programaRAMPct) % de la RAM. Ahora usa \(enMB(u.mb)).") }
        }
        for k in Set(desde.keys).union(dentro) where !altos.contains(k) {
            // Un respiro corto no reinicia la cuenta: hace falta un minuto por debajo.
            let d = bien[k] ?? t; bien[k] = d
            if t - d >= 60 { desde[k] = nil }
            if t - d >= Double(a.programaMin) * 60 { dentro.remove(k); bien[k] = nil }
            else if t - d >= 60, !dentro.contains(k) { bien[k] = nil }
        }
        return r
    }
}
/// Lo que usa cada programa, sin Argos ni, salvo que se pida, lo que han lanzado los proyectos de la persona.
func usoPorPrograma(_ ps: [Proceso], deProyecto: [Int: String], incluirProyectos: Bool, propio: Int = Int(getpid())) -> [String: (cpu: Double, mb: Double)] {
    var r: [String: (cpu: Double, mb: Double)] = [:]
    for p in ps where !p.zombi && p.pid != propio && (incluirProyectos || deProyecto[p.pid] == nil) && (p.cpu > 0 || p.mb > 200) {
        let x = r[p.nombre] ?? (0, 0); r[p.nombre] = (x.cpu + p.cpu / Double(nucleosDelMac), x.mb + p.mb)
    }
    return r
}
/// «Programa, 45 % del Mac». También cuenta lo de los proyectos: aquí se pregunta qué calienta el Mac.
func elQueMasUsa(_ ps: [Proceso]) -> String? {
    usoPorPrograma(ps, deProyecto: [:], incluirProyectos: true).max { ($0.value.cpu, $1.key) < ($1.value.cpu, $0.key) }.flatMap { $0.value.cpu >= 1 ? "\($0.key), \(Int($0.value.cpu.rounded())) % del Mac" : nil }
}
