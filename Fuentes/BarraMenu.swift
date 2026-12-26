import AppKit
import Combine
import SwiftUI

// Un solo elemento en la barra de menús: el escudo y, a su derecha, las cifras. Si el conjunto no cabe junto a la muesca, se quitan cifras hasta que quepa.

// MARK: - Ajustes

enum DatoBarra: String, Codable, CaseIterable, Identifiable {
    case cpu, temp, gpu, ram, disco, libre, red, bateria, termico
    var id: String { rawValue }
    var nombre: String { ["Procesador", "Temperatura del procesador", "Tarjeta gráfica", "RAM", "Disco: lee y escribe", "Espacio libre", "Red: baja y sube", "Batería", "Estado térmico"][Self.allCases.firstIndex(of: self)!] }
    var etiqueta: String { ["CPU", "TEMP", "GPU", "RAM", "", "LIBRE", "", "BAT", "CALOR"][Self.allCases.firstIndex(of: self)!] }
    /// El texto más ancho que puede salir: fija el ancho para que la barra no baile.
    var plantilla: [String] {
        switch self {
        case .cpu, .gpu, .ram, .bateria: return ["100%"]
        case .temp: return ["100°"]
        case .disco: return ["L 888M", "E 888M"]
        case .red: return ["↓ 888M", "↑ 888M"]
        case .libre: return ["8.8T", "888G"]
        case .termico: return nombresTermicos
        }
    }
    var conGrafica: Bool { [.cpu, .temp, .gpu, .ram, .disco, .red].contains(self) }
}

struct AjustesBarra: Codable, Equatable {
    var soloEscudo = false, orden = DatoBarra.allCases, activos: Set<DatoBarra> = [.cpu, .temp, .gpu, .ram], grafica = false, dosLineas = true, segundos = 5
    static let frecuencias = [2, 5, 10]
    var datos: [DatoBarra] { soloEscudo ? [] : orden.filter(activos.contains) }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func si(_ k: CodingKeys, _ x: Bool) -> Bool { (try? c.decode(Bool.self, forKey: k)) ?? x }
        soloEscudo = si(.soloEscudo, false); grafica = si(.grafica, false); dosLineas = si(.dosLineas, true)
        if let s = try? c.decode(Int.self, forKey: .segundos), Self.frecuencias.contains(s) { segundos = s }
        if let a = try? c.decode([String].self, forKey: .activos) { activos = Set(a.compactMap(DatoBarra.init)) }
        // Lo que falte se añade al final; lo repetido o desconocido se descarta.
        if let o = try? c.decode([String].self, forKey: .orden) {
            var visto = Set<DatoBarra>()
            orden = (o.compactMap(DatoBarra.init) + DatoBarra.allCases).filter { visto.insert($0).inserted }
            // Guardado antes de que hubiera temperatura: se pone junto al procesador y encendida. Lo demás queda como estaba.
            if !o.contains(DatoBarra.temp.rawValue) {
                orden.removeAll { $0 == .temp }; orden.insert(.temp, at: orden.firstIndex(of: .cpu)! + 1)
                if c.contains(.activos) { activos.insert(.temp) }
            }
        }
    }
    mutating func mover(_ d: DatoBarra, _ pasos: Int) {
        guard let i = orden.firstIndex(of: d), orden.indices.contains(i + pasos) else { return }
        orden.swapAt(i, i + pasos)
    }
    /// Con poca batería o en modo de bajo consumo, nunca más a menudo que cada 10 segundos.
    func cada(bajoConsumo: Bool) -> Double { Double(bajoConsumo ? max(10, segundos) : segundos) }
}

// MARK: - Valores

struct ValoresBarra: Equatable {
    var cpu: Double?, temp: Double?, gpu: Double?, ram: Double?, presion = 0, lee: Double?, escribe: Double?, libre: Double?, baja: Double?, sube: Double?, bateria: Int?, termico: Int?
    /// Lo que dibuja la minigráfica de cada dato.
    func grafica(_ d: DatoBarra) -> Double? {
        switch d {
        case .cpu: return cpu
        case .temp: return temp
        case .gpu: return gpu
        case .ram: return ram
        case .disco: return lee == nil && escribe == nil ? nil : (lee ?? 0) + (escribe ?? 0)
        case .red: return baja == nil && sube == nil ? nil : (baja ?? 0) + (sube ?? 0)
        default: return nil
        }
    }
}
/// Como mucho cuatro cifras y letra: 0K, 850K, 1.2M, 34M, 1.1G.
func enCorto(_ x: Double?, desdeKB: Bool = true) -> String {
    guard let x, x.isFinite else { return "–" }
    var v = max(0, x) / (desdeKB ? 1000 : 1e9), i = desdeKB ? 0 : 2
    let u = ["K", "M", "G", "T"]
    while v >= 999.5, i < u.count - 1 { v /= 1000; i += 1 }
    return v.formatted(.number.precision(.fractionLength(i > 0 && v < 9.95 && (desdeKB || i > 2) ? 1 : 0)).grouping(.never).locale(enEspanol)) + u[i]
}
func textosDeBarra(_ d: DatoBarra, _ v: ValoresBarra) -> [String] {
    func p(_ x: Double?) -> String { x.map { $0.isFinite ? "\(Int(min(100, max(0, $0)).rounded()))%" : "–" } ?? "–" }
    switch d {
    case .cpu: return [p(v.cpu)]
    case .temp: return [v.temp.map { $0.isFinite ? "\(Int(min(199, max(0, $0)).rounded()))°" : "–" } ?? "–"]
    case .gpu: return [p(v.gpu)]
    case .ram: return [p(v.ram)]
    case .bateria: return [p(v.bateria.map(Double.init))]
    case .disco: return ["L " + enCorto(v.lee), "E " + enCorto(v.escribe)]
    case .red: return ["↓ " + enCorto(v.baja), "↑ " + enCorto(v.sube)]
    case .libre: return [enCorto(v.libre, desdeKB: false)]
    case .termico: return [v.termico.flatMap { nombresTermicos.indices.contains($0) ? nombresTermicos[$0] : nil } ?? "–"]
    }
}
/// Para VoiceOver, con palabras enteras.
func lecturaDeBarra(_ datos: [DatoBarra], _ v: ValoresBarra) -> String {
    func n(_ x: String) -> String { x == noDisponible ? "no disponible" : x }
    return datos.map { d in
        switch d {
        case .cpu: return "Procesador " + n(enPorcentaje(v.cpu))
        case .temp: return "Temperatura del procesador " + (v.temp.map { "\(Int($0.rounded())) grados" } ?? "no disponible")
        case .gpu: return "Tarjeta gráfica " + n(enPorcentaje(v.gpu))
        case .ram: return "RAM " + n(enPorcentaje(v.ram)) + (v.presion == 2 ? ", presión crítica" : v.presion == 1 ? ", presión alta" : "")
        case .disco: return "Disco, lee " + n(enVelocidad(v.lee)) + ", escribe " + n(enVelocidad(v.escribe))
        case .libre: return "Espacio libre " + (v.libre.map(enBytes) ?? "no disponible")
        case .red: return "Red, baja " + n(enVelocidad(v.baja)) + ", sube " + n(enVelocidad(v.sube))
        case .bateria: return "Batería " + n(enPorcentaje(v.bateria.map(Double.init)))
        case .termico: return "Estado térmico " + (v.termico.map(nombreTermico) ?? "no disponible").lowercased()
        }
    }.joined(separator: ". ")
}

/// Lee solo lo que se va a enseñar, con los contadores que casi no cuestan. Red, espacio y batería salen de la última lectura de Rendimiento.
final class LectorBarra {
    private let f: Fuentes
    private var reloj: (Double, Double)?, tics: [Tics] = [], clientes: [UInt64: ClienteGPU] = [:], discos: [String: Par] = [:]
    init(_ f: Fuentes = Fuentes()) { self.f = f }
    /// Tras una pausa, lo anterior ya no sirve para comparar.
    func olvidar() { reloj = nil; tics = []; clientes = [:]; discos = [:] }
    func leer(_ q: Set<DatoBarra>, _ ultima: Muestra?) -> ValoresBarra {
        var v = ValoresBarra()
        let r = f.relojes(), antes = reloj, s = antes.map { r.1 - $0.1 } ?? 0
        if let a = antes, s <= 0 || s - (r.0 - a.0) > 1 { olvidar() }  // el Mac durmió
        reloj = r
        if q.contains(.cpu) { let t = f.tics(); v.cpu = usoCPU(tics, t)?.total; tics = t } else { tics = [] }
        // Los grados cambian despacio: como mucho cada 5 segundos.
        if q.contains(.temp) { v.temp = f.temp([.cpu], 4.5).cpu?.media }
        if q.contains(.gpu) {
            let k = f.clientes()
            if k.isEmpty { v.gpu = f.gpu().uso } else if !clientes.isEmpty { v.gpu = usoMedioGPU(gpuPorPid(clientes, k, segundos: s)) }
            clientes = k
        } else { clientes = [:] }
        if q.contains(.ram), let m = f.ram() { v.ram = m.porcentaje; v.presion = m.presion.map { $0 >= 4 ? 2 : $0 >= 2 ? 1 : 0 } ?? 0 }
        if q.contains(.disco) { let d = f.discos(); if let x = ritmo(discos, d, segundos: s) { v.lee = x.a; v.escribe = x.b }; discos = d } else { discos = [:] }
        if q.contains(.termico) { v.termico = f.termico() }
        if let u = ultima, abs(u.fecha.timeIntervalSinceNow) < 120 {
            v.baja = u.baja; v.sube = u.sube; v.bateria = u.bateria?.carga; v.libre = u.volumenes.first { $0.ruta == "/" }?.libre
        }
        return v
    }
}

// MARK: - Dibujo

/// Imagen de una sola tinta: macOS la pone clara u oscura según la barra. El ancho depende solo de los ajustes, nunca de los valores.
struct DibujoBarra {
    static let alto: CGFloat = 22, puntos = 20
    let a: AjustesBarra
    private static func fuente(_ t: CGFloat, _ w: NSFont.Weight) -> NSFont { .monospacedDigitSystemFont(ofSize: t, weight: w) }
    private static func mide(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) }
    private var fEtiqueta: NSFont { Self.fuente(a.dosLineas ? 7.5 : 9, .semibold) }
    private func fValor(_ d: DatoBarra) -> NSFont { Self.fuente(a.dosLineas ? (d.plantillaDoble ? 9 : 11) : 12, .medium) }
    private let hueco: CGFloat = 9, anchoGrafica: CGFloat = 24, marca: CGFloat = 8

    private func medidas(_ d: DatoBarra) -> (etiqueta: CGFloat, valor: CGFloat, total: CGFloat) {
        let e = d.etiqueta.isEmpty ? 0 : Self.mide(d.etiqueta, fEtiqueta) + (d == .ram ? marca : 0), f = fValor(d)
        let uno = d.plantilla.map { Self.mide($0, f) }.max() ?? 0
        let v = d.plantillaDoble && !a.dosLineas ? uno * 2 + 5 : uno
        let texto = a.dosLineas ? max(e, v) : e + (e > 0 ? 3 : 0) + v
        return (e, v, texto + (a.grafica && d.conGrafica ? anchoGrafica + 4 : 0))
    }
    var ancho: CGFloat { let x = a.datos.map { medidas($0).total }; return x.isEmpty ? 0 : ceil(x.reduce(0, +) + hueco * CGFloat(x.count - 1)) }

    /// Alturas de la minigráfica en medios puntos. Entran en la comparación que decide si hay que redibujar.
    func alturas(_ d: DatoBarra, _ h: [Double?]) -> [Int?] {
        guard a.grafica, d.conGrafica else { return [] }
        let techo = d == .disco || d == .red ? topeRedondo(h.compactMap { $0 }.max() ?? 0, minimo: d == .disco ? 1e6 : 1e5) : 100
        return h.suffix(Self.puntos).map { $0.map { Int((min(1, max(0, $0 / techo)) * 28).rounded()) } }
    }
    struct Contenido: Equatable { var textos: [[String]] = [], presion = 0, alturas: [[Int?]] = [] }
    func contenido(_ v: ValoresBarra, _ h: [DatoBarra: [Double?]]) -> Contenido {
        Contenido(textos: a.datos.map { textosDeBarra($0, v) }, presion: a.datos.contains(.ram) ? v.presion : 0, alturas: a.datos.map { alturas($0, h[$0] ?? []) })
    }
    func imagen(_ c: Contenido) -> NSImage {
        let i = NSImage(size: NSSize(width: max(1, ancho), height: Self.alto), flipped: false) { _ in dibujar(c); return true }
        i.isTemplate = true
        return i
    }
    /// El escudo es lo que identifica el botón, así que va primero, como el icono de cualquier otra app.
    static let huecoEscudo: CGFloat = 6
    var anchoConEscudo: CGFloat { ceil(Logo.deBarra.size.width) + (a.datos.isEmpty ? 0 : Self.huecoEscudo + ancho) }
    func conEscudo(_ c: Contenido, aviso: Bool) -> NSImage {
        let e = aviso ? Logo.deBarraConAviso : Logo.deBarra
        let i = NSImage(size: NSSize(width: anchoConEscudo, height: Self.alto), flipped: false) { _ in
            e.draw(in: NSRect(x: 0, y: (Self.alto - e.size.height) / 2, width: e.size.width, height: e.size.height))
            dibujar(c, desde: ceil(e.size.width) + Self.huecoEscudo)
            return true
        }
        i.isTemplate = true
        return i
    }
    private func dibujar(_ c: Contenido, desde: CGFloat = 0) {
        var x = desde
        for (n, d) in a.datos.enumerated() {
            let m = medidas(d), f = fValor(d), at: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.black]
            let anchoTexto = m.total - (a.grafica && d.conGrafica ? anchoGrafica + 4 : 0)
            func pon(_ s: String, derecha: CGFloat, y: CGFloat) { (s as NSString).draw(at: NSPoint(x: derecha - Self.mide(s, f), y: y), withAttributes: at) }
            func rotulo(_ y: CGFloat) {
                (d.etiqueta as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: fEtiqueta, .foregroundColor: NSColor.black.withAlphaComponent(0.8)])
                if d == .ram, c.presion > 0 { marcaPresion(x: x + m.etiqueta - marca + 1, y: y + (a.dosLineas ? 1.5 : 2.5), critica: c.presion == 2) }
            }
            let t = c.textos[n]
            if a.dosLineas {
                if t.count == 2 { pon(t[0], derecha: x + anchoTexto, y: 10.5); pon(t[1], derecha: x + anchoTexto, y: 0) }
                else { rotulo(12.5); pon(t[0], derecha: x + anchoTexto, y: -0.5) }
            } else {
                if !d.etiqueta.isEmpty { rotulo(5) }
                if t.count == 2 { pon(t[0], derecha: x + (anchoTexto - 5) / 2, y: 3.5); pon(t[1], derecha: x + anchoTexto, y: 3.5) } else { pon(t[0], derecha: x + anchoTexto, y: 3.5) }
            }
            if a.grafica, d.conGrafica { minigrafica(c.alturas[n], NSRect(x: x + anchoTexto + 4, y: 3, width: anchoGrafica, height: 16)) }
            x += m.total + hueco
        }
    }
    /// Triángulo si la presión es alta; triángulo relleno con exclamación, más grande, si es crítica. Se distingue por la forma.
    private func marcaPresion(x: CGFloat, y: CGFloat, critica: Bool) {
        let p = NSBezierPath(), l: CGFloat = 6.5
        p.move(to: NSPoint(x: x, y: y)); p.line(to: NSPoint(x: x + l, y: y)); p.line(to: NSPoint(x: x + l / 2, y: y + 6)); p.close()
        NSColor.black.set()
        if critica { p.fill() } else { p.lineWidth = 1; p.stroke() }
    }
    private func minigrafica(_ h: [Int?], _ r: NSRect) {
        let marco = NSBezierPath(roundedRect: r.insetBy(dx: 0.25, dy: 0.25), xRadius: 2, yRadius: 2)
        NSColor.black.withAlphaComponent(0.4).set(); marco.lineWidth = 0.5; marco.stroke()
        let w = (r.width - 2) / CGFloat(Self.puntos)
        NSColor.black.withAlphaComponent(0.85).set()
        for (i, y) in h.enumerated() { if let y { NSRect(x: r.maxX - 1 - CGFloat(h.count - i) * w, y: r.minY + 1, width: w, height: max(0.5, CGFloat(y) / 2)).fill() } }
    }
}
private extension DatoBarra { var plantillaDoble: Bool { self == .disco || self == .red } }

/// Con muesca queda menos sitio, y macOS esconde sin avisar lo que no cabe.
func esAnchaParaLaBarra(_ ancho: CGFloat, conMuesca: Bool) -> Bool { ancho > (conMuesca ? 170 : 340) }

/// Lo que ocupa macOS alrededor de la imagen: 8 puntos nuestros y 16 suyos.
let margenDeBarra: CGFloat = 24
/// Cuántos datos caben, quitando desde el último. Para volver a poner uno pide algo de holgura: así no va y viene cuando cambia el reloj de la barra.
func datosQueCaben(_ a: AjustesBarra, disponible: CGFloat, ahora: Int) -> Int {
    var b = a
    for n in stride(from: a.datos.count, to: 0, by: -1) {
        b.activos = Set(a.datos.prefix(n))
        if DibujoBarra(a: b).anchoConEscudo + margenDeBarra + (n > ahora ? 12 : 0) <= disponible { return n }
    }
    return 0
}

// MARK: - Centro

@MainActor
final class CentroBarra: ObservableObject {
    /// Los elegidos que ahora no caben.
    @Published var ocultos: [DatoBarra] = []
    @Published var ajustes: AjustesBarra { didSet { guard ajustes != oldValue else { return }; if guarda, let d = try? JSONEncoder().encode(ajustes) { UserDefaults.standard.set(d, forKey: "barra") }; alCambiar() } }
    let guarda: Bool
    var alCambiar: () -> Void = {}
    /// `demo` no lee ni escribe preferencias.
    init(demo: Bool = false) {
        guarda = !demo
        ajustes = demo ? AjustesBarra() : UserDefaults.standard.data(forKey: "barra").flatMap { try? JSONDecoder().decode(AjustesBarra.self, from: $0) } ?? AjustesBarra()
    }
}

/// Cuándo se lee: nada con la pantalla apagada, el Mac en reposo u otra persona usando el Mac.
struct PausaBarra {
    var pantallaApagada = false, dormido = false, otraSesion = false
    var parada: Bool { pantallaApagada || dormido || otraSesion }
}

@MainActor
final class BarraMenus: NSObject, NSPopoverDelegate {
    private let m: Modelo, ap: Apariencia
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var globo: NSPopover?, conAviso = false, caben = Int.max, reloj: Timer?, pintado: (DibujoBarra.Contenido, Bool)?, historial: [DatoBarra: [Double?]] = [:], oyentes: Set<AnyCancellable> = [], pausa = PausaBarra()
    private(set) var vecesPintada = 0, llegadas = 0
    /// Los elegidos, menos los que no caben.
    private var ajustes: AjustesBarra { var a = m.barra.ajustes; a.activos = Set(a.datos.prefix(caben)); return a }
    var hayCifras: Bool { !ajustes.datos.isEmpty }
    static var abrirVentana: (() -> Void)?

    init(_ m: Modelo, _ ap: Apariencia) {
        self.m = m; self.ap = ap
        super.init()
        if m.barra.guarda { Self.olvidarViejos(); item.autosaveName = "argos" }
        item.button?.target = self; item.button?.action = #selector(pulsar(_:)); item.button?.setButtonType(.momentaryChange)
        item.button?.imagePosition = .imageOnly
        conAviso = !m.pendientes.isEmpty
        m.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.ponerEscudo() }.store(in: &oyentes)
        m.barra.alCambiar = { [weak self] in self?.aplicar() }
        m.rend.motor.alBarra = { [weak self] v in DispatchQueue.main.async { MainActor.assumeIsolated { self?.llegan(v) } } }
        let w = NSWorkspace.shared.notificationCenter
        func oir(_ n: Notification.Name, _ f: @escaping (inout PausaBarra) -> Void) {
            w.publisher(for: n).receive(on: DispatchQueue.main).sink { [weak self] _ in guard let self else { return }; f(&self.pausa); self.ponerRitmo() }.store(in: &oyentes)
        }
        oir(NSWorkspace.screensDidSleepNotification) { $0.pantallaApagada = true }
        oir(NSWorkspace.screensDidWakeNotification) { $0.pantallaApagada = false }
        oir(NSWorkspace.willSleepNotification) { $0.dormido = true }
        oir(NSWorkspace.didWakeNotification) { $0.dormido = false }
        oir(NSWorkspace.sessionDidResignActiveNotification) { $0.otraSesion = true }
        oir(NSWorkspace.sessionDidBecomeActiveNotification) { $0.otraSesion = false }
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.ponerRitmo() }.store(in: &oyentes)
        aplicar()
    }
    /// Hasta la 2.2 el escudo y las cifras iban por separado. El nuevo se queda donde estuviera el escudo.
    static func olvidarViejos(_ d: UserDefaults = .standard) {
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("NSStatusItem ") {
            if k.hasSuffix(" escudo") {
                let n = k.dropLast(6) + "argos"
                if k.contains("Position"), d.object(forKey: String(n)) == nil { d.set(d.object(forKey: k), forKey: String(n)) }
                d.removeObject(forKey: k)
            } else if k.hasSuffix(" cifras") { d.removeObject(forKey: k) }
        }
    }
    private func ponerEscudo() {
        let x = !m.pendientes.isEmpty
        guard x != conAviso else { return }
        conAviso = x
        pintar(ultimos)
    }
    /// La persona cambió los ajustes: se prueba otra vez con todo.
    private func aplicar() { caben = .max; poner() }
    private func poner() {
        let a = ajustes
        historial = historial.filter { a.datos.contains($0.key) }
        item.length = DibujoBarra(a: a).anchoConEscudo + 8
        let o = Array(m.barra.ajustes.datos.dropFirst(caben))
        if m.barra.ocultos != o { m.barra.ocultos = o }
        pintado = nil
        ponerRitmo()
        pintar(ultimos)
        // macOS tarda un momento en colocarlo. Si falta algo, se vuelve a mirar cada medio minuto por si ya hay sitio.
        reloj?.invalidate()
        let t = Timer(timeInterval: o.isEmpty ? 1.5 : 30, repeats: !o.isEmpty) { [weak self] _ in MainActor.assumeIsolated { self?.ajustarAlSitio() } }
        t.tolerance = o.isEmpty ? 0.3 : 10
        RunLoop.main.add(t, forMode: .common); reloj = t
    }
    /// macOS esconde sin avisar lo que no cabe, pero dice dónde lo coloca. Sin muesca no se sabe dónde acaban los menús de cada app: no se toca nada.
    private func ajustarAlSitio() {
        let quiere = m.barra.ajustes.datos.count, tengo = min(caben, quiere)
        guard quiere > 0, globo == nil else { return }
        if let x = sitioDePrueba { let n = datosQueCaben(m.barra.ajustes, disponible: x, ahora: tengo); if n != tengo { caben = n; poner() }; return }
        guard let w = item.button?.window, let p = w.screen, let sitio = p.auxiliaryTopRightArea else { return }
        var n = datosQueCaben(m.barra.ajustes, disponible: min(w.frame.maxX, p.frame.maxX) - sitio.minX, ahora: tengo)
        // No cabe y macOS lo ha colocado donde no toca: solo el escudo, y desde ahí se vuelve a medir.
        if n >= tengo, tengo > 0, w.frame.minX < sitio.minX { n = 0 }
        if n != tengo { caben = n; poner() }
    }
    private func ponerRitmo() {
        let a = ajustes
        m.rend.motor.barra(Set(a.datos), cada: pausa.parada || a.datos.isEmpty ? nil : a.cada(bajoConsumo: ProcessInfo.processInfo.isLowPowerModeEnabled))
    }
    private var ultimos = ValoresBarra()
    private func llegan(_ v: ValoresBarra) {
        guard !pausa.parada, hayCifras else { return }
        ultimos = v; llegadas += 1
        for d in ajustes.datos where d.conGrafica { historial[d] = ((historial[d] ?? []) + [v.grafica(d)]).suffix(DibujoBarra.puntos) }
        pintar(v)
        ajustarAlSitio()
    }
    /// Si se vería igual, no se toca.
    private func pintar(_ v: ValoresBarra) {
        guard let b = item.button else { return }
        let d = DibujoBarra(a: ajustes), c = d.contenido(v, historial)
        if let p = pintado, p == (c, conAviso) { return }
        pintado = (c, conAviso); vecesPintada += 1
        b.image = d.conEscudo(c, aviso: conAviso)
        b.setAccessibilityLabel(conAviso ? "Argos, hay algo por revisar" : "Argos")
        // Solo cambia el valor que se lee al pasar por aquí: no se manda ningún anuncio.
        b.setAccessibilityValue(lecturaDeBarra(d.a.datos, v))
    }

    /// Solo para las pruebas. El sitio libre de verdad depende de qué haya en la barra en ese momento.
    var sitioDePrueba: CGFloat? { didSet { ajustarAlSitio() } }
    var panelALaVista: Bool { globo?.isShown ?? false }
    func pulsar() { if let b = item.button { pulsar(b) } }
    var medida: (largo: CGFloat, imagen: CGFloat) { (item.length, item.button?.image?.size.width ?? 0) }
    func quitar() {
        m.rend.motor.barra([], cada: nil); m.barra.alCambiar = {}; oyentes = []
        reloj?.invalidate()
        NSStatusBar.system.removeStatusItem(item)
    }

    // MARK: Panel

    @objc private func pulsar(_ b: NSStatusBarButton) {
        if let g = globo { g.performClose(nil); return }
        let g = NSPopover()
        g.behavior = .transient; g.animates = false; g.delegate = self
        let h = NSHostingController(rootView: PanelBarra(c: m.rend, s: .real, conVentana: !SegundoPlano.real.abiertas.isEmpty, alPasar: { [weak self] in self?.globo?.performClose(nil); SegundoPlano.real.pasar() }, alIr: { [weak self] s, f in self?.ir(s, f) }).environmentObject(m).environmentObject(ap))
        h.sizingOptions = .preferredContentSize
        g.contentViewController = h
        globo = g
        m.panelAbierto = true
        g.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        h.view.window?.makeKey()
    }
    /// Se suelta entero al cerrarlo: con el panel cerrado no se calcula nada de lo que enseña.
    func popoverDidClose(_ n: Notification) { globo?.contentViewController = nil; globo = nil; m.panelAbierto = false }

    /// Una sola vez, al pasar por primera vez a segundo plano: dice dónde ha quedado.
    func avisarSegundoPlano() {
        guard globo == nil, let b = item.button else { return }
        let g = NSPopover()
        g.behavior = .transient; g.delegate = self
        let h = NSHostingController(rootView: AvisoSegundoPlano { [weak g] in g?.performClose(nil) })
        h.sizingOptions = .preferredContentSize
        g.contentViewController = h
        globo = g
        g.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak g] in g?.performClose(nil) }
    }
    private func ir(_ s: Seccion?, _ filtro: String?) {
        globo?.performClose(nil)
        if let s { m.recorrido.ir(s, filtro: filtro) }
        SegundoPlano.real.abrir()
    }
}
