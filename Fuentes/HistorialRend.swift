import Foundation
import SwiftUI
import UserNotifications

// Historial de 24 horas, avisos y ritmo de lectura del consumo del Mac.

enum Serie: Int, CaseIterable { 
    case cpu, gpu, ram, presion, lee, escribe, baja, sube, vatios, bateria, termico, swap, tempCPU, tempMax, tempGPU, tempBateria
    /// De estas importa lo peor de cada rato, no la media.
    var peor: Bool { self == .presion || self == .termico || self == .tempMax }
}
struct PuntoRend: Codable, Equatable {
    var t: Double, v: [Double?]
    subscript(_ s: Serie) -> Double? { v.indices.contains(s.rawValue) ? v[s.rawValue] : nil }
}
extension PuntoRend {
    init(_ m: Muestra) {
        let n = m.ram?.presion.map { $0 >= 4 ? 2.0 : $0 >= 2 ? 1 : 0 }
        self.init(t: m.fecha.timeIntervalSince1970, v: [m.cpu?.total, m.gpu.uso, m.ram?.porcentaje, n, m.lee, m.escribe, m.baja, m.sube, m.bateria?.vatiosMac, m.bateria?.carga.map(Double.init), Double(m.termico), m.ram?.swap,
            m.temp.cpu?.media, m.temp.cpu?.maximo, m.temp.gpu?.media, m.temp.bateria?.media])
    }
}
enum Periodo: String, CaseIterable, Identifiable {
    case cinco = "5 minutos", hora = "1 hora", dia = "24 horas"
    var id: String { rawValue }
    var segundos: Double { self == .cinco ? 300 : self == .hora ? 3600 : 86400 }
    /// Más separación que esta entre dos puntos es un rato sin datos.
    var hueco: Double { self == .cinco ? 80 : self == .hora ? 150 : 700 }
}

/// Todo el detalle de los últimos 10 minutos y una media por minuto de las últimas 24 horas.
struct HistorialRend {
    static let tope = 1440
    private(set) var recientes: [PuntoRend] = [], minutos: [PuntoRend] = []
    private var suma: [Double] = [], cuenta: [Int] = [], minuto = -1.0

    init(_ guardados: [PuntoRend] = [], ahora: Double = Date().timeIntervalSince1970) {
        // Lo guardado por una versión con menos series vale igual: lo que no medía queda sin dato. Doce tenía la primera.
        let n = Serie.allCases.count
        minutos = Array(guardados.filter { $0.t > ahora - 86400 && $0.t <= ahora && (12...n).contains($0.v.count) }.map { PuntoRend(t: $0.t, v: $0.v + Array(repeating: nil, count: n - $0.v.count)) }.sorted { $0.t < $1.t }.suffix(Self.tope))
    }
    mutating func meter(_ p: PuntoRend) {
        // Si alguien atrasa el reloj, lo que quedaría «en el futuro» se descarta.
        if let u = recientes.last, u.t >= p.t { recientes.removeAll { $0.t >= p.t }; minutos.removeAll { $0.t >= p.t }; minuto = -1 }
        recientes.append(p)
        recientes.removeAll { $0.t < p.t - 600 }
        let m = (p.t / 60).rounded(.down)
        if m != minuto { cerrarMinuto(); minuto = m; suma = Array(repeating: 0, count: p.v.count); cuenta = Array(repeating: 0, count: p.v.count) }
        for (i, x) in p.v.enumerated() { if let x {
            if Serie(rawValue: i)?.peor == true { suma[i] = max(suma[i], x); cuenta[i] = 1 } else { suma[i] += x; cuenta[i] += 1 }
        } }
    }
    private var parcial: PuntoRend? {
        minuto < 0 || cuenta.allSatisfy { $0 == 0 } ? nil : PuntoRend(t: minuto * 60, v: zip(suma, cuenta).map { $1 == 0 ? nil : ($0 / Double($1) * 10).rounded() / 10 })
    }
    private mutating func cerrarMinuto() {
        guard let p = parcial else { return }
        minutos.removeAll { $0.t == p.t || $0.t < p.t - 86400 }
        minutos.append(p)
        if minutos.count > Self.tope { minutos.removeFirst(minutos.count - Self.tope) }
    }
    var paraGuardar: [PuntoRend] { Array((minutos.filter { $0.t != parcial?.t } + (parcial.map { [$0] } ?? [])).suffix(Self.tope)) }

    /// Tramos seguidos de una serie. Donde falta un dato, o pasó demasiado tiempo, se corta: así se ve el hueco.
    func tramos(_ s: Serie, _ p: Periodo, ahora: Double) -> [[(t: Double, v: Double)]] {
        let desde = ahora - p.segundos
        var x = (p == .cinco ? recientes : minutos.filter { $0.t != parcial?.t } + (parcial.map { [$0] } ?? [])).filter { $0.t >= desde && $0.t <= ahora }.map { ($0.t, $0[s]) }
        if p == .dia {
            x = Dictionary(grouping: x) { ($0.0 / 300).rounded(.down) }.map { k, g in
                let v = g.compactMap(\.1)
                return (max(k * 300, desde), v.isEmpty ? nil : s.peor ? v.max() : v.reduce(0, +) / Double(v.count))
            }.sorted { $0.0 < $1.0 }
        }
        var r: [[(t: Double, v: Double)]] = [], ultimo = -Double.infinity
        for (t, v) in x {
            guard let v else { ultimo = -.infinity; continue }
            if t - ultimo > p.hueco { r.append([]) }
            r[r.count - 1].append((t, v)); ultimo = t
        }
        return r
    }
}

// MARK: - Avisos

struct AjustesRend: Codable, Equatable {
    var disco = true, discoGB = 20, presion = true, termico = true, bateria = true, bateriaPct = 20
    var cpu = false, gpu = false, tope = 95, minutos = 2
    var programa = true, programaPct = 30, programaRAM = true, programaRAMPct = 35, programaMin = 15, incluirProyectos = false
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func si(_ k: CodingKeys, _ x: Bool) -> Bool { (try? c.decode(Bool.self, forKey: k)) ?? x }
        func n(_ k: CodingKeys, _ x: Int, _ r: ClosedRange<Int>) -> Int { min(r.upperBound, max(r.lowerBound, (try? c.decode(Int.self, forKey: k)) ?? x)) }
        disco = si(.disco, true); presion = si(.presion, true); termico = si(.termico, true); bateria = si(.bateria, true); cpu = si(.cpu, false); gpu = si(.gpu, false)
        discoGB = n(.discoGB, 20, 1...500); bateriaPct = n(.bateriaPct, 20, 5...50); tope = n(.tope, 95, 50...100); minutos = n(.minutos, 2, 1...30)
        programa = si(.programa, true); programaRAM = si(.programaRAM, true); incluirProyectos = si(.incluirProyectos, false)
        programaPct = n(.programaPct, 30, 5...100); programaRAMPct = n(.programaRAMPct, 35, 5...100); programaMin = n(.programaMin, 15, 1...240)
    }
}
struct AvisoRend: Codable, Equatable, Identifiable { var id: String { clave + "\(fecha.timeIntervalSince1970)" }; var fecha: Date, clave: String, titulo: String, detalle: String }

/// Avisa cuando algo dura el tiempo mínimo. No repite hasta que se arregla, y nunca antes de una hora.
struct VigiaRend: Codable {
    static let descanso = 3600.0
    /// El calor se avisa como mucho cada 3 horas, y nunca por un pico: un trabajo largo calienta el Mac y no hay nada que arreglar.
    static func descanso(_ k: String) -> Double { k == "termico" || k == "critico" ? 3 * descanso : descanso }
    static func minutos(_ k: String, _ a: AjustesRend) -> Int { k == "termico" || k == "critico" ? max(3, a.minutos) : a.minutos }
    private var desde: [String: Double] = [:], bien: [String: Double] = [:], dentro: Set<String> = [], ultimos: [String: Double] = [:]
    mutating func ver(_ m: Muestra, _ a: AjustesRend, mayor: String? = nil) -> [AvisoRend] {
        let t = m.fecha.timeIntervalSince1970, v = m.volumenes.first { $0.ruta == "/" }, b = m.bateria
        if m.corte { desde = [:]; bien = [:] }  // tras dormir se empieza a contar otra vez
        let calor = "macOS está bajando el rendimiento para enfriarlo." + (m.temp.cpu.map { " Procesador a \(enGrados($0.media))." } ?? "") + (mayor.map { " Lo que más procesador usa: \($0)." } ?? "")
        // nil: no se sabe. Ni cuenta ni da por arreglado.
        let casos: [(String, Bool, Bool?, String, String)] = [
            ("disco", a.disco, v.map { $0.libre < Double(a.discoGB) * 1e9 }, "Queda poco espacio en el disco", v.map { "Hay \(enBytes($0.libre)) libres de \(enBytes($0.total))." } ?? ""),
            ("presion", a.presion, m.ram?.presion.map { $0 >= 4 }, "Presión de memoria crítica", "Al Mac le falta RAM y puede ir muy lento. Cierra algún programa que use mucha memoria."),
            ("critico", a.termico, m.termico >= 3, "El Mac está en estado térmico crítico", calor),
            ("termico", a.termico, m.termico >= 2, "El Mac está muy caliente", calor),
            ("bateria", a.bateria, b.flatMap { b in b.carga.map { $0 <= a.bateriaPct && !b.enchufado } }, "Batería baja y sin cargador", "Queda un \(b?.carga ?? 0) %."),
            ("cpu", a.cpu, m.cpu.map { $0.total >= Double(a.tope) }, "Uso alto del procesador", "Lleva \(a.minutos) min por encima del \(a.tope) %."),
            ("gpu", a.gpu, m.gpu.uso.map { $0 >= Double(a.tope) }, "Uso alto de la tarjeta gráfica", "Lleva \(a.minutos) min por encima del \(a.tope) %.")]
        var r: [AvisoRend] = []
        for (k, activo, pasa, titulo, detalle) in casos {
            guard activo else { desde[k] = nil; bien[k] = nil; dentro.remove(k); continue }
            guard let pasa else { desde[k] = nil; bien[k] = nil; continue }
            if pasa {
                bien[k] = nil
                let d = min(desde[k] ?? t, t)
                desde[k] = d
                let ultimo = ultimos[k].flatMap { $0 <= t ? $0 : nil } ?? -.infinity  // una fecha futura es un cambio de reloj
                if t - d >= Double(Self.minutos(k, a)) * 60, !dentro.contains(k), t - ultimo >= Self.descanso(k) {
                    dentro.insert(k); ultimos[k] = t
                    r.append(AvisoRend(fecha: m.fecha, clave: k, titulo: titulo, detalle: detalle))
                }
            } else {
                desde[k] = nil
                let d = min(bien[k] ?? t, t)
                bien[k] = d
                if t - d >= Double(a.minutos) * 60 { dentro.remove(k) }
            }
        }
        // Si ya se avisa de que es crítico, sobra decir que está caliente.
        return r.contains { $0.clave == "critico" } ? r.filter { $0.clave != "termico" } : r
    }
}

// MARK: - Ritmo

enum RitmoRend: Equatable {
    case oculta, otra, inicio, seccion
    var segundos: Double { self == .seccion ? 2 : self == .inicio ? 5 : 30 }
    /// nettop gasta más que todo lo demás junto: menos veces.
    var red: Double { self == .seccion ? 6 : self == .inicio ? 15 : 60 }
}

struct FotoRend { var muestra: Muestra?, historial = HistorialRend(), avisos: [AvisoRend] = [], ajustes = AjustesRend(), smart: String? }

/// Lee en su propia cola, aparte de la vigilancia: si una espera, la otra sigue.
final class MotorRend {
    private struct Guardado: Codable { var minutos: [PuntoRend] = [], ajustes = AjustesRend(), avisos: [AvisoRend] = [], vigia = VigiaRend() }
    private let archivo: URL, lector: LectorRend, cola = DispatchQueue(label: "rendimiento", qos: .utility)
    private var foto = FotoRend(), vigia = VigiaRend(), modo = RitmoRend.oculta, reloj: DispatchSourceTimer?, ultimaGuardada = Date(), ultimoSMART = Date.distantPast
    /// Lo de la barra de menús va en la misma cola, con su propio ritmo y sus propios contadores.
    private let lectorBarra: LectorBarra
    private var relojBarra: DispatchSourceTimer?, datosBarra: Set<DatoBarra> = [], cadaBarra: Double?
    private var mayor: (t: Date, texto: String)?
    var alBarra: (ValoresBarra) -> Void = { _ in }
    var alCambiar: (FotoRend) -> Void = { _ in }, alAvisar: ([AvisoRend]) -> Void = { _ in }, alRed: ([Int: Bytes], Double) -> Void = { _, _ in }, alAjustes: (AjustesRend) -> Void = { _ in }
    init(carpeta: URL = Motor.carpeta, lector: LectorRend = LectorRend(), barra: LectorBarra = LectorBarra()) { lectorBarra = barra; archivo = carpeta.appendingPathComponent("rendimiento.json"); self.lector = lector }

    func arrancar() {
        cola.async { [self] in
            // Con el tope de 24 horas pesa unos 150 KB. Algo enorme no es nuestro.
            if let n = (try? FileManager.default.attributesOfItem(atPath: archivo.path)[.size]) as? Int, n < 3_000_000, let d = try? Data(contentsOf: archivo) {
                if let g = try? JSONDecoder().decode(Guardado.self, from: d) { foto.historial = HistorialRend(g.minutos); foto.ajustes = g.ajustes; foto.avisos = g.avisos; vigia = g.vigia }
                else { try? FileManager.default.removeItem(at: archivo.appendingPathExtension("dañado")); try? FileManager.default.moveItem(at: archivo, to: archivo.appendingPathExtension("dañado")) }
            }
            alAjustes(foto.ajustes)
            let t = DispatchSource.makeTimerSource(queue: cola)
            t.setEventHandler { [weak self] in self?.leer() }
            reloj = t
            ponerRitmo()
            t.resume()
        }
    }
    func ver(_ r: RitmoRend) { cola.async { [self] in guard r != modo else { return }; modo = r; if reloj != nil { ponerRitmo() }; if r != .oculta { alCambiar(foto) } } }
    private func ponerRitmo() { reloj?.schedule(deadline: .now(), repeating: modo.segundos, leeway: .milliseconds(modo == .seccion ? 200 : 2000)) }
    /// nil para la lectura del todo.
    func barra(_ q: Set<DatoBarra>, cada: Double?) {
        cola.async { [self] in
            guard q != datosBarra || cada != cadaBarra else { return }
            if cada == nil || cadaBarra == nil { lectorBarra.olvidar() }
            datosBarra = q; cadaBarra = cada
            guard let cada else { relojBarra?.cancel(); relojBarra = nil; return }
            if relojBarra == nil {
                let t = DispatchSource.makeTimerSource(queue: cola)
                t.setEventHandler { [weak self] in guard let self else { return }; alBarra(lectorBarra.leer(datosBarra, foto.muestra)) }
                relojBarra = t
                t.resume()
            }
            // El margen deja que macOS junte este despertar con otros.
            relojBarra?.schedule(deadline: .now(), repeating: cada, leeway: .milliseconds(Int(cada * 150)))
        }
    }
    func ajustar(_ a: AjustesRend) { cola.async { [self] in foto.ajustes = a; guardar(); alCambiar(foto); alAjustes(a) } }
    /// Los de cada programa los calcula la vigilancia, que es quien conoce los procesos.
    func anotar(_ a: [AvisoRend]) { cola.async { [self] in foto.avisos = Array((a + foto.avisos).prefix(20)); alAvisar(a); if modo != .oculta { alCambiar(foto) }; guardar() } }

    /// Qué programa usa más procesador, según la última revisión de la vigilancia. Solo sale en el aviso de calor.
    func anotarMayor(_ s: String?) { cola.async { [self] in mayor = s.map { (Date(), $0) } } }

    private func leer() {
        let m = lector.leer(porPrograma: modo == .seccion, cadaRed: datosBarra.contains(.red) && cadaBarra != nil ? min(30, modo.red) : modo.red)
        // Al volver de dormir se deja un punto vacío para que se vea el corte.
        foto.muestra = m
        if let x = m.tramoRed { alRed(x.bytes, x.segundos) }
        foto.historial.meter(m.corte ? PuntoRend(t: m.fecha.timeIntervalSince1970, v: Serie.allCases.map { _ in nil }) : PuntoRend(m))
        let a = vigia.ver(m, foto.ajustes, mayor: mayor.flatMap { Date().timeIntervalSince($0.t) < 120 ? $0.texto : nil })
        if !a.isEmpty { foto.avisos = Array((a + foto.avisos).prefix(20)); alAvisar(a) }
        if modo == .seccion, Date().timeIntervalSince(ultimoSMART) > 3600 {
            ultimoSMART = Date()
            DispatchQueue.global(qos: .utility).async { [self] in
                let s = interpretarSMART(Data(ejecutar("/usr/sbin/diskutil", ["info", "-plist", "/"], limite: 15).salida.utf8))
                cola.async { [self] in foto.smart = s; alCambiar(foto) }
            }
        }
        if modo != .oculta { alCambiar(foto) }
        if !a.isEmpty || Date().timeIntervalSince(ultimaGuardada) >= 600 { guardar() }
    }
    func guardarYa() { cola.sync { guardar() } }
    private func guardar() {
        ultimaGuardada = Date()
        guard let d = try? JSONEncoder().encode(Guardado(minutos: foto.historial.paraGuardar, ajustes: foto.ajustes, avisos: foto.avisos, vigia: vigia)) else { return }
        try? d.write(to: archivo, options: .atomic)
        chmod(archivo.path, 0o600)
    }
}

@MainActor
final class CentroRend: ObservableObject {
    @Published var foto = FotoRend()
    @Published var periodo = Periodo.cinco
    let motor = MotorRend()
    var avisar: ([AvisoMac]) -> Void = { _ in }
    func arrancar(notificar: Bool) {
        motor.alCambiar = { [weak self] f in DispatchQueue.main.async { self?.foto = f } }
        // Son avisos de rendimiento: no van a «Para revisar» ni al historial de seguridad.
        if notificar { motor.alAvisar = { [weak self] a in DispatchQueue.main.async { self?.avisar(a.map { AvisoMac(tipo: .rendimiento, titulo: $0.titulo, detalle: $0.detalle, ir: Seccion.rendimiento.rawValue) }) } } }
        motor.arrancar()
    }
    func ver(_ r: RitmoRend) { motor.ver(r) }
    var ajustes: Binding<AjustesRend> { Binding(get: { self.foto.ajustes }, set: { self.foto.ajustes = $0; self.motor.ajustar($0) }) }
}
