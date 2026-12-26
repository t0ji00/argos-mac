import EventKit
import Foundation

// Avisar también en el iPhone, con Recordatorios de Apple: Argos crea un recordatorio en su propia lista e iCloud lo lleva al teléfono.
// El permiso de macOS da acceso a todos los recordatorios, así que el límite lo pone este código: solo toca lo que creó Argos, por su identificador,
// y no tiene ninguna orden que enumere o busque en otras listas. Una prueba comprueba que el programa compilado tampoco la lleva.

enum PermisoRec: Equatable { case sinPedir, concedido, negado }

/// Todo lo que Argos puede hacer con Recordatorios. No hay nada más.
protocol AlmacenRec {
    func existe(lista: String) -> Bool
    /// Crea la lista en iCloud y devuelve su identificador.
    func crearLista(_ nombre: String) throws -> String
    func crear(lista: String, titulo: String, notas: String, alarma: Date, grave: Bool) throws -> String
    /// nil si ya no está.
    func leer(_ id: String) -> (titulo: String, hecho: Bool)?
    func borrar(_ id: String) throws
}

final class RecordatoriosMac: AlmacenRec {
    private let s = EKEventStore()
    /// Solo consulta: no pregunta nada.
    static var permiso: PermisoRec {
        let e = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14, *), e == .fullAccess { return .concedido }
        return e == .notDetermined ? .sinPedir : e == .authorized ? .concedido : .negado
    }
    /// Hace salir el aviso de macOS. Solo se llama cuando la persona enciende la opción.
    static func pedir(_ fin: @escaping (Bool) -> Void) {
        let s = EKEventStore()
        if #available(macOS 14, *) { s.requestFullAccessToReminders { si, _ in _ = s; fin(si) } } else { s.requestAccess(to: .reminder) { si, _ in _ = s; fin(si) } }
    }
    func existe(lista: String) -> Bool { s.calendar(withIdentifier: lista) != nil }
    func crearLista(_ nombre: String) throws -> String {
        // De las cuentas solo se mira el tipo y el nombre, para encontrar iCloud.
        guard let nube = s.sources.first(where: { $0.sourceType == .calDAV && $0.title.caseInsensitiveCompare("iCloud") == .orderedSame }) else { throw Fallo(sinNube) }
        let c = EKCalendar(for: .reminder, eventStore: s)
        c.title = nombre; c.source = nube
        try s.saveCalendar(c, commit: true)
        return c.calendarIdentifier
    }
    func crear(lista: String, titulo: String, notas: String, alarma: Date, grave: Bool) throws -> String {
        guard let c = s.calendar(withIdentifier: lista) else { throw Fallo("La lista «Argos» ya no está.") }
        let r = EKReminder(eventStore: s)
        r.title = titulo; r.notes = notas.isEmpty ? nil : notas; r.calendar = c; r.priority = grave ? 1 : 0
        r.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: alarma)
        r.addAlarm(EKAlarm(absoluteDate: alarma))
        try s.save(r, commit: true)
        return r.calendarItemIdentifier
    }
    func leer(_ id: String) -> (titulo: String, hecho: Bool)? { (s.calendarItem(withIdentifier: id) as? EKReminder).map { ($0.title ?? "", $0.isCompleted) } }
    func borrar(_ id: String) throws { if let r = s.calendarItem(withIdentifier: id) as? EKReminder { try s.remove(r, commit: true) } }
}
let sinNube = "Recordatorios no tiene cuenta de iCloud en este Mac, así que los avisos no llegarían al iPhone. Actívalo en Ajustes del Sistema > tu nombre > iCloud > Recordatorios, con la misma cuenta que el iPhone."

// MARK: - Qué se envía

/// Sin programas, direcciones, rutas ni proyectos: esto pasa por iCloud y sale en la pantalla bloqueada.
func tituloIphone(_ n: Notificacion) -> String {
    let uno = n.total == 1, mira = uno ? "Míralo en tu Mac" : "Míralos en tu Mac"
    switch n.tipo {
    case .resumen: return "Argos: tu resumen de la semana está listo"
    case .rendimiento: return "Argos: \(n.total) \(uno ? "aviso" : "avisos") de rendimiento. \(mira)"
    case .seguridad:
        if n.graves == n.total { return "Argos: \(n.total) \(uno ? "aviso grave" : "avisos graves"). \(mira)" }
        if n.graves > 0 { return "Argos: \(n.total) avisos, \(n.graves) \(n.graves == 1 ? "grave" : "graves"). \(mira)" }
        if n.nivel == .media { return "Argos: \(n.total) \(uno ? "aviso importante" : "avisos importantes"). \(mira)" }
        return "Argos: \(n.total) \(uno ? "novedad" : "novedades"). \(uno ? "Mírala" : "Míralas") en tu Mac"
    }
}

/// Recordatorios trabaja por minutos y iCloud tarda: una alarma que ya pasó cuando llega al iPhone puede no sonar. Se redondea hacia arriba.
func horaDeAlarma(_ ahora: Date, margen: Int) -> Date {
    Date(timeIntervalSince1970: ((ahora.timeIntervalSince1970 + Double(max(1, margen)) * 60) / 60).rounded(.up) * 60)
}

// MARK: - Los de Argos

struct ReciboRec: Codable, Equatable { var id: String, titulo: String, creado: Double, alarma: Double, prueba: Bool }
struct LibroRec: Codable, Equatable { var lista: String?, dia = "", enviados = 0, mios: [ReciboRec] = [] }

/// Crea y borra los recordatorios de Argos. Se usa siempre desde una misma cola.
final class Recordador {
    static let tope = 12, topeLeves = 8, dias = 7.0
    enum Salida: Equatable { case enviado(Date), tope, fallo(String) }
    private let almacen: AlmacenRec, archivo: URL
    private(set) var g: LibroRec
    init(_ a: AlmacenRec, carpeta: URL) {
        almacen = a; archivo = carpeta.appendingPathComponent("recordatorios.json")
        g = (try? Data(contentsOf: archivo)).flatMap { try? JSONDecoder().decode(LibroRec.self, from: $0) } ?? LibroRec()
    }
    private func guardar() -> Bool {
        do { try JSONEncoder().encode(g).write(to: archivo, options: .atomic); return chmod(archivo.path, 0o600) == 0 } catch { return false }
    }
    /// La lista propia. Si la persona la borró, se crea otra.
    func preparar() throws -> String {
        if let l = g.lista, almacen.existe(lista: l) { return l }
        let l = try almacen.crearLista("Argos")
        g.lista = l
        guard guardar() else { throw Fallo("No se pudo guardar cuál es la lista de Argos.") }
        return l
    }
    func enviar(_ titulo: String, notas: String, grave: Bool, margen: Int, prueba: Bool = false, ahora: Date = Date()) -> Salida {
        let hoy = claveDia(ahora), t = ahora.timeIntervalSince1970
        if g.dia != hoy { g.dia = hoy; g.enviados = 0 }
        // Los leves tienen un tope menor: así una avalancha de ellos no deja sin sitio a uno grave.
        guard prueba || g.enviados < (grave ? Self.tope : Self.topeLeves) else { return .tope }
        let ultimo = prueba ? "" : g.enviados + 1 == Self.tope ? "Hoy ya no se enviarán más al iPhone." : g.enviados + 1 == Self.topeLeves ? "Hoy solo llegarán ya los graves." : ""
        do {
            let l = try preparar(), alarma = horaDeAlarma(ahora, margen: margen)
            let id = try almacen.crear(lista: l, titulo: titulo, notas: [notas, ultimo].filter { !$0.isEmpty }.joined(separator: "\n\n"), alarma: alarma, grave: grave)
            g.mios.append(ReciboRec(id: id, titulo: titulo, creado: t, alarma: alarma.timeIntervalSince1970, prueba: prueba))
            if !prueba { g.enviados += 1 }
            // Sin apuntarlo no se podría borrar después: mejor no dejarlo.
            guard guardar() else { g.mios.removeLast(); try? almacen.borrar(id); return .fallo("No se pudo apuntar el recordatorio, así que se ha quitado.") }
            limpiar(ahora: ahora)
            return .enviado(alarma)
        } catch { return .fallo((error as? Fallo)?.mensaje ?? "Recordatorios no lo aceptó: \(error.localizedDescription)") }
    }
    /// Quita los propios ya hechos o viejos. `vistos`: también los demás, porque la persona ya está mirando Argos.
    func limpiar(vistos: Bool = false, todos: Bool = false, ahora: Date = Date()) {
        let t = ahora.timeIntervalSince1970, antes = g.mios
        g.mios = g.mios.filter { x in
            guard let r = almacen.leer(x.id) else { return false }
            guard r.titulo == x.titulo else { return false }  // la persona lo cambió: ya es suyo
            // Una prueba se queda hasta que suene: se envía con Argos delante.
            let visto = vistos && (!x.prueba || t > x.alarma + 60)
            guard todos || visto || r.hecho || t - x.creado > Self.dias * 86400 else { return true }
            return (try? almacen.borrar(x.id)) == nil
        }
        if g.mios != antes { _ = guardar() }
    }
}

// MARK: - En la app

@MainActor
final class AvisosIphone: ObservableObject {
    @Published private(set) var permiso = PermisoRec.sinPedir
    @Published var estado = ""
    @Published private(set) var ocupado = false
    private let cola = DispatchQueue(label: "recordatorios", qos: .utility), demo: Bool
    /// Solo se crea con la opción encendida y el permiso concedido. Se usa siempre en `cola`.
    private final class Caja: @unchecked Sendable { var r: Recordador? }
    private let caja = Caja()
    init(demo: Bool) { self.demo = demo; if !demo { mirar() } }
    func mirar() { if !demo { let p = RecordatoriosMac.permiso; if p != permiso { permiso = p } } }
    func ejemplo(_ p: PermisoRec, _ t: String) { if demo { permiso = p; estado = t } }

    private func con(_ f: @escaping @Sendable (Recordador) -> Void) {
        guard !demo else { return }
        let carpeta = Motor.carpeta
        cola.async { [caja] in
            let r = caja.r ?? Recordador(RecordatoriosMac(), carpeta: carpeta)
            caja.r = r; f(r)
        }
    }
    /// Lo llama la persona al encender la opción. `fin` dice si queda encendida.
    func encender(_ fin: @escaping @MainActor (Bool) -> Void) {
        guard !demo else { return }
        mirar(); estado = ""
        switch permiso {
        case .negado: estado = "macOS tiene negado el permiso de Recordatorios. Actívalo en Ajustes del Sistema y vuelve a encenderlo aquí."; fin(false)
        case .concedido: comprobar(fin)
        case .sinPedir:
            ocupado = true
            RecordatoriosMac.pedir { si in DispatchQueue.main.async { MainActor.assumeIsolated {
                self.ocupado = false; self.mirar()
                if si { self.comprobar(fin) } else { self.estado = "Sin el permiso de Recordatorios no se puede avisar en el iPhone. Puedes darlo en Ajustes del Sistema."; fin(false) }
            } } }
        }
    }
    private func comprobar(_ fin: @escaping @MainActor (Bool) -> Void) {
        ocupado = true
        con { r in
            var mal: String?
            do { _ = try r.preparar() } catch { mal = (error as? Fallo)?.mensaje ?? error.localizedDescription }
            DispatchQueue.main.async { [mal] in MainActor.assumeIsolated { self.ocupado = false; self.estado = mal ?? "Listo. Envía una prueba para ver cuánto tarda."; fin(mal == nil) } }
        }
    }
    /// Quita los recordatorios de Argos. La lista se queda: la persona puede haber puesto algo suyo en ella.
    func apagar() { estado = ""; if permiso == .concedido { con { $0.limpiar(todos: true) } } }
    func vistos() { if permiso == .concedido { con { $0.limpiar(vistos: true) } } }

    /// `fin` recibe false si no salió hacia el iPhone.
    func enviar(_ n: Notificacion, _ a: AjustesAvisos, _ fin: @escaping @MainActor (Bool) -> Void) {
        let t = tituloIphone(n), notas = a.iphoneDetalle ? String((n.titulo + "\n" + n.cuerpo).prefix(600)) : "", grave = n.graves > 0, margen = a.iphoneMargen
        con { r in
            let s = r.enviar(t, notas: notas, grave: grave, margen: margen)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if case .fallo(let m) = s { self.estado = m }
                if case .enviado = s { fin(true) } else { fin(false) }
            } }
        }
    }
    func probar(_ a: AjustesAvisos) {
        ocupado = true; let margen = a.iphoneMargen
        con { r in
            let ahora = Date(), s = r.enviar("Argos: prueba. Si lees esto en el iPhone, funciona", notas: "Enviada a las \(horaConSegundos(ahora))", grave: false, margen: margen, prueba: true, ahora: ahora)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.ocupado = false; self.estado = textoDePrueba(s, enviada: ahora) } }
        }
    }
}
func horaConSegundos(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: enEspanol)) }
func textoDePrueba(_ s: Recordador.Salida, enviada: Date) -> String {
    switch s {
    case .enviado(let d): return "Enviada a las \(horaConSegundos(enviada)), para sonar a las \(horaConSegundos(d)) en el iPhone. Si llega más tarde, elige más minutos."
    case .tope: return "Hoy ya se ha llegado al tope."
    case .fallo(let m): return m
    }
}
