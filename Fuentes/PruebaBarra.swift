import AppKit
import SwiftUI

func probarBarra(_ ver: (String, Bool) -> Void) {
    // Formato y dato ausente
    ver("barra: porcentajes del Mac entero, de 0 a 100", textosDeBarra(.cpu, ValoresBarra(cpu: 47.4)) == ["47%"] && textosDeBarra(.gpu, ValoresBarra(gpu: 180)) == ["100%"] && textosDeBarra(.ram, ValoresBarra(ram: 0)) == ["0%"])
    ver("barra: sin dato sale «–», nunca 0", DatoBarra.allCases.allSatisfy { textosDeBarra($0, ValoresBarra()).allSatisfy { $0.hasSuffix("–") && !$0.contains("0") } })
    ver("barra: un número imposible tampoco es 0", textosDeBarra(.cpu, ValoresBarra(cpu: .nan)) == ["–"] && enCorto(.infinity) == "–")
    ver("barra: cantidades cortas", [0, 850_000, 1_240_000, 34_000_000, 999_600, 1.1e9].map { enCorto($0) } == ["0K", "850K", "1.2M", "34M", "1.0M", "1.1G"].map { $0.replacingOccurrences(of: ".", with: Locale(identifier: enEspanol.identifier).decimalSeparator ?? ",") })
    ver("barra: espacio libre", enCorto(221e9, desdeKB: false) == "221G" && enCorto(9.4e9, desdeKB: false) == "9G" && enCorto(1.8e12, desdeKB: false).hasSuffix("8T"))
    ver("barra: estado térmico", (0...3).map { textosDeBarra(.termico, ValoresBarra(termico: $0))[0] } == ["Normal", "Tibio", "Caliente", "Crítico"] && textosDeBarra(.termico, ValoresBarra(termico: 9)) == ["–"])
    ver("barra: VoiceOver lee palabras y la presión", { let x = lecturaDeBarra([.cpu, .ram, .bateria], ValoresBarra(cpu: 47, ram: 91, presion: 2)); return x.contains("Procesador 47") && x.contains("presión crítica") && x.contains("Batería no disponible") }())
    // Ancho estable
    var estable = true, cabe = true
    let muestras = [ValoresBarra(), ValoresBarra(cpu: 0, temp: 5, gpu: 1, ram: 8, lee: 0, escribe: 9e5, libre: 9e9, baja: 0, sube: 3, bateria: 5, termico: 0),
                    ValoresBarra(cpu: 100, temp: 125, gpu: 100, ram: 100, presion: 2, lee: 8.88e8, escribe: 1.2e9, libre: 8.8e12, baja: 8.88e8, sube: 8.88e5, bateria: 100, termico: 3)]
    for dos in [true, false] { for g in [true, false] {
        var a = AjustesBarra(); a.activos = Set(DatoBarra.allCases); a.dosLineas = dos; a.grafica = g
        let d = DibujoBarra(a: a)
        estable = estable && Set(muestras.map { d.imagen(d.contenido($0, [:])).size.width }).count == 1
        for t in DatoBarra.allCases { for v in muestras {
            let f = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
            for s in textosDeBarra(t, v) where w(s) > (t.plantilla.map(w).max() ?? 0) + 0.5 { cabe = false; print("       no cabe: \(s)") }
        } }
    } }
    ver("barra: el ancho no cambia con los valores", estable)
    ver("barra: ningún valor se sale de su hueco", cabe)
    let base = DibujoBarra(a: AjustesBarra())
    ver("barra: imagen plantilla, y por defecto corta", base.imagen(base.contenido(ValoresBarra(), [:])).isTemplate && !esAnchaParaLaBarra(base.ancho, conMuesca: true))
    ver("barra: avisa si se eligen muchos", { var a = AjustesBarra(); a.activos = Set(DatoBarra.allCases); a.grafica = true; return esAnchaParaLaBarra(DibujoBarra(a: a).ancho, conMuesca: true) }())
    ver("barra: dos líneas ocupa menos", { var a = AjustesBarra(); a.dosLineas = false; return base.ancho < DibujoBarra(a: a).ancho }())
    ver("barra: si el texto es igual, no se redibuja", base.contenido(ValoresBarra(cpu: 47.1, gpu: 3, ram: 60), [:]) == base.contenido(ValoresBarra(cpu: 47.4, gpu: 3.2, ram: 60.3), [:])
        && base.contenido(ValoresBarra(ram: 60), [:]) != base.contenido(ValoresBarra(ram: 60, presion: 1), [:]))
    // Ajustes
    func leer(_ s: String) -> AjustesBarra? { try? JSONDecoder().decode(AjustesBarra.self, from: Data(s.utf8)) }
    ver("barra: por defecto, procesador, temperatura, gráfica y RAM cada 5 segundos", AjustesBarra().datos == [.cpu, .temp, .gpu, .ram] && AjustesBarra().segundos == 5 && leer("{}") == AjustesBarra())
    ver("barra: ajustes dañados o de otra versión", { let a = leer(#"{"segundos":1,"orden":["ram","ram","nuevo","cpu"],"activos":["cpu","ram","nuevo"],"grafica":"x"}"#); return a?.segundos == 5 && a?.datos == [.ram, .cpu, .temp] && a?.orden.count == DatoBarra.allCases.count }())
    ver("barra: se guardan y se recuperan", { var a = AjustesBarra(); a.mover(.ram, -1); a.segundos = 2; a.activos.insert(.red); a.soloEscudo = true; return (try? JSONEncoder().encode(a)).flatMap { try? JSONDecoder().decode(AjustesBarra.self, from: $0) } == a }())
    ver("barra: ordenar no se sale por los extremos", { var a = AjustesBarra(); a.mover(.cpu, -1); a.mover(.termico, 1); let igual = a == AjustesBarra(); a.mover(.gpu, -1); return igual && a.datos == [.cpu, .gpu, .temp, .ram] }())
    ver("barra: solo el escudo no pide ningún dato", { var a = AjustesBarra(); a.soloEscudo = true; return a.datos.isEmpty }())
    let todo = DibujoBarra(a: AjustesBarra()).anchoConEscudo + margenDeBarra
    ver("barra: si no cabe se quitan datos desde el último, y queda el escudo", datosQueCaben(AjustesBarra(), disponible: todo, ahora: 4) == 4 && datosQueCaben(AjustesBarra(), disponible: todo - 1, ahora: 4) == 3 && datosQueCaben(AjustesBarra(), disponible: 30, ahora: 4) == 0)
    ver("barra: para volver a poner un dato hace falta holgura", datosQueCaben(AjustesBarra(), disponible: todo + 5, ahora: 3) == 3 && datosQueCaben(AjustesBarra(), disponible: todo + 12, ahora: 3) == 4)
    ver("barra: con solo el escudo, ocupa solo el escudo", { var a = AjustesBarra(); a.soloEscudo = true; return DibujoBarra(a: a).anchoConEscudo == ceil(Logo.deBarra.size.width) && datosQueCaben(a, disponible: 500, ahora: 0) == 0 }())
    let dn = "local.pruebadeclaude-monitor-barra"
    if let d = UserDefaults(suiteName: dn) {
        d.set(300, forKey: "NSStatusItem Preferred Position escudo"); d.set(250, forKey: "NSStatusItem Preferred Position cifras"); d.set(true, forKey: "NSStatusItem Visible cifras"); d.set(1, forKey: "barra")
        MainActor.assumeIsolated { BarraMenus.olvidarViejos(d) }
        let k = d.persistentDomain(forName: dn) ?? [:]
        ver("barra: el botón nuevo hereda el sitio y no queda nada de los dos viejos", k.count == 2 && k["NSStatusItem Preferred Position argos"] as? Int == 300 && k["barra"] != nil)
        d.removePersistentDomain(forName: dn)
    }
    ver("barra: en modo de bajo consumo, cada 10 segundos", AjustesBarra().cada(bajoConsumo: true) == 10 && AjustesBarra().cada(bajoConsumo: false) == 5)
    ver("barra: se para con la pantalla apagada, en reposo o con otra sesión", !PausaBarra().parada && PausaBarra(pantallaApagada: true).parada && PausaBarra(dormido: true).parada && PausaBarra(otraSesion: true).parada)
    // Lectura: solo lo elegido, y nada tras un reposo
    final class Cuenta { var tics = 0, gpu = 0, ram = 0, disco = 0, caras = 0, reloj = (0.0, 0.0) }
    let c = Cuenta()
    var f = Fuentes()
    f.tics = { c.tics += 1; let n = UInt32(c.tics); return [Tics(usuario: n * 25, sistema: 0, libre: n * 75)] }
    f.clientes = { c.gpu += 1; return [1: ClienteGPU(pid: 7, ns: UInt64(c.gpu) * 1_000_000_000)] }
    f.ram = { c.ram += 1; return DatosRAM(total: 100, usada: 60, apps: 0, reservada: 0, comprimida: 0, cache: 0, swap: 0, swapTotal: 0, presion: 2) }
    f.discos = { c.disco += 1; return ["a": Par(a: UInt64(c.disco) * 1000, b: 0)] }
    f.gpu = { c.caras += 1; return UsoGPU() }; f.interfaces = { c.caras += 1; return [:] }; f.volumenes = { c.caras += 1; return [] }; f.bateria = { c.caras += 1; return nil }; f.nettop = { c.caras += 1; return [:] }
    f.relojes = { c.reloj }
    let l = LectorBarra(f)
    let uno = l.leer([.cpu, .gpu, .ram], nil); c.reloj = (5, 5)
    let dos = l.leer([.cpu, .gpu, .ram], nil)
    ver("barra: la primera lectura no inventa", uno.cpu == nil && uno.gpu == nil && uno.ram == 60)
    ver("barra: valores entre dos lecturas", dos.cpu == 25 && dos.gpu.map { abs($0 - 20) < 0.01 } == true && dos.presion == 1)
    ver("barra: solo lee lo elegido, sin nettop ni discos", c.disco == 0 && c.caras == 0)
    c.reloj = (10, 4000)
    let tras = l.leer([.cpu, .gpu, .ram, .disco], nil)
    ver("barra: tras el reposo, ese tramo queda sin dato", tras.cpu == nil && tras.gpu == nil && tras.lee == nil)
    // El reloj de verdad: cambio en caliente y parada
    let q = DispatchQueue(label: "prueba"), dir = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-barra-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    var llegadas = 0
    let motor = MotorRend(carpeta: dir, barra: LectorBarra(f))
    motor.alBarra = { _ in q.sync { llegadas += 1 } }
    func n() -> Int { q.sync { llegadas } }
    func hasta(_ x: Int) -> Bool { let fin = Date().addingTimeInterval(10); while n() < x, Date() < fin { usleep(20_000) }; return n() >= x }
    motor.barra([.cpu], cada: 0.1)
    let anda = hasta(3)
    let antesDisco = c.disco
    motor.barra([.disco], cada: 0.1)
    let cambia = hasta(n() + 3) && c.disco > antesDisco
    motor.barra([.disco], cada: nil); usleep(400_000)
    let parado = n(); usleep(700_000)
    let quieto = n() == parado
    motor.barra([.disco], cada: 0.1)
    ver("barra: cambia de datos en caliente", anda && cambia)
    ver("barra: parada no lee nada, y vuelve sola", quieto && hasta(parado + 2))
    motor.barra([], cada: nil)
    // Lo que se aceleró debe dar lo mismo que antes
    let rutas = ["/usr/bin/a", "/a b/ñ.app", "/", "", "a", "/a/", "/a//b", "/a/./b", "/a/../b", "/a/..b", "/a/.b", "/a/b/.", "/a/b/..", "//a", "/a/b.c", "/.", "/..", "/a/...", "a/b"]
    ver("ahorro: el nombre del programa sale igual", rutas.allSatisfy { ultimoTramo($0) == ($0 as NSString).lastPathComponent })
    ver("ahorro: las rutas limpias salen igual", rutas.filter { $0.hasPrefix("/") }.allSatisfy { r in
        var p: [Substring] = []
        for x in r.split(separator: "/") { if x == "." { continue }; if x == ".." { _ = p.popLast(); continue }; p.append(x) }
        return rutaLimpia(r) == "/" + p.joined(separator: "/")
    })
    func pr(_ firma: Firma) -> Proceso { var p = Proceso(pid: 999_991, ppid: 1, usuario: "yo", cpu: 0, mb: 1, tiempo: "", ruta: "/Applications/Ollama.app/Contents/Resources/ollama"); p.uid = getuid(); p.inicio = 5; p.firma = firma; return p }
    let lector = LectorIA(), ps = [pr(Firma(tipo: .pendiente))], otras = [pr(Firma(tipo: .sinFirma))]
    let a1 = lector.fichas(ps), a2 = lector.fichas(ps), a3 = lector.fichas(otras), limpio = LectorIA().fichas(otras)
    ver("ahorro: el agente recordado da lo mismo, y se vuelve a mirar si cambia la firma", a1[999_991]?.producto == a2[999_991]?.producto && a3[999_991]?.producto == limpio[999_991]?.producto && a3[999_991]?.firmado == limpio[999_991]?.firmado)
    var aj = AjustesIA(); if let k = a1[999_991]?.clave { aj.quitados[k] = "x" }
    ver("ahorro: quitar un agente hace efecto enseguida", a1[999_991]?.producto != nil && lector.fichas(otras, aj)[999_991]?.producto == nil && lector.fichas(otras)[999_991]?.producto != nil)
}

/// La barra de verdad, con datos inventados: ajustes en caliente, pantalla apagada y panel.
@MainActor func probarBarraViva(_ m: Modelo, _ ap: Apariencia, _ ver: (String, Bool) -> Void) {
    func espera(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func hasta(_ f: () -> Bool) -> Bool { let fin = Date().addingTimeInterval(12); while !f(), Date() < fin { espera(0.1) }; return f() }
    m.barra.ajustes.segundos = 2; m.barra.ajustes.grafica = true
    let b = BarraMenus(m, ap); b.sitioDePrueba = 2000
    let w = NSWorkspace.shared.notificationCenter
    ver("barra viva: escudo y cifras en un solo botón", hasta { b.vecesPintada >= 3 } && b.medida.largo == b.medida.imagen + 8)
    w.post(name: NSWorkspace.screensDidSleepNotification, object: nil); espera(1)
    let n = b.llegadas; espera(5)
    ver("barra viva: con la pantalla apagada no lee", b.llegadas == n)
    w.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    ver("barra viva: al encenderla, sigue", hasta { b.llegadas > n })
    m.barra.ajustes.soloEscudo = true; espera(1)
    let k = b.llegadas; espera(3)
    ver("barra viva: solo el escudo no lee nada", !b.hayCifras && b.llegadas == k && b.medida.imagen == ceil(Logo.deBarra.size.width))
    m.barra.ajustes.soloEscudo = false
    ver("barra viva: vuelven las cifras", hasta { b.llegadas > k || !m.barra.ocultos.isEmpty })
    let entero = b.medida.imagen
    b.sitioDePrueba = 90
    let corto = b.medida.imagen, faltan = m.barra.ocultos
    b.sitioDePrueba = 40
    let minimo = b.medida.imagen, todos = m.barra.ocultos.count
    b.sitioDePrueba = 2000
    ver("barra viva: si no cabe se reduce, hasta el escudo, y vuelve", corto < entero && corto + margenDeBarra <= 90 && !faltan.isEmpty && minimo == ceil(Logo.deBarra.size.width) && todos == 4 && b.medida.imagen == entero && m.barra.ocultos.isEmpty)
    // El panel se abre y se cierra de verdad, y solo mientras está abierto se piden los datos detallados.
    let antes = m.panelAbierto
    b.pulsar(); espera(1)
    let abierto = m.panelAbierto && b.panelALaVista
    b.pulsar()
    ver("barra viva: el panel se abre y se cierra, y al cerrarlo deja de pedir datos", !antes && abierto && hasta { !m.panelAbierto && !b.panelALaVista })
    m.barra.ajustes = AjustesBarra()
    b.quitar()
}

/// Lo que gasta la barra. Uso: monitor --barra cpu,gpu,ram <segundos> <2|5|10> [--grafica] [--a-la-vista]
/// Sin «--a-la-vista» dibuja las cifras aparte, sin poner nada en la barra de menús.
@MainActor func consumoConBarra(datos: String, segundos: Double, cada: Int, args: [String]) {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-consumo-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    func usado() -> (Double, Double) {
        func s(_ q: Int32) -> Double { var r = rusage(); getrusage(q, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        return (s(RUSAGE_SELF), s(RUSAGE_CHILDREN))
    }
    NSApplication.shared.setActivationPolicy(.accessory)
    var a = AjustesBarra()
    a.activos = Set(datos.split(separator: ",").compactMap { DatoBarra(rawValue: String($0)) }); a.segundos = cada; a.grafica = args.contains("--grafica")
    let motor = Motor(carpeta: tmp, conRed: false), r = MotorRend(carpeta: tmp), d = DibujoBarra(a: a)
    let item = args.contains("--a-la-vista") && !a.datos.isEmpty ? NSStatusBar.system.statusItem(withLength: d.ancho + 8) : nil
    var pintado: DibujoBarra.Contenido?, veces = 0, lecturas = 0, h: [DatoBarra: [Double?]] = [:]
    motor.arrancar(); r.arrancar(); r.ver(.oculta)
    r.alBarra = { v in DispatchQueue.main.async {
        lecturas += 1
        for x in a.datos where x.conGrafica { h[x] = ((h[x] ?? []) + [v.grafica(x)]).suffix(DibujoBarra.puntos) }
        let c = d.contenido(v, h)
        guard c != pintado else { return }
        pintado = c; veces += 1
        let i = d.imagen(c)
        if let item { item.button?.image = i } else { _ = i.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    } }
    if !a.datos.isEmpty { r.barra(Set(a.datos), cada: Double(cada)) }
    RunLoop.main.run(until: Date().addingTimeInterval(25))
    let x = usado(), t = Date(); veces = 0; lecturas = 0
    RunLoop.main.run(until: Date().addingTimeInterval(segundos))
    let y = usado(), s = Date().timeIntervalSince(t)
    print(String(format: "\(datos) cada \(cada) s: app %.2f %%, herramientas %.2f %% de un núcleo; %d lecturas, %d dibujos", (y.0 - x.0) / s * 100, (y.1 - x.1) / s * 100, lecturas, veces))
}

/// Lámina con la barra ampliada sobre los fondos más difíciles, tal como la tiñe macOS.
struct LaminaBarra: View {
    var body: some View {
        let v = ValoresBarra(cpu: 47, temp: 71, gpu: 8, ram: 91, presion: 1, lee: 12e6, escribe: 3.4e6, libre: 221e9, baja: 2.1e6, sube: 310e3, bateria: 68, termico: 0)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<4, id: \.self) { n in
                HStack(spacing: 14) {
                    ForEach([0, 1], id: \.self) { g in
                        let a: AjustesBarra = { var a = AjustesBarra(); a.dosLineas = n < 2; a.grafica = g == 1; if n % 2 == 1 { a.activos = Set(DatoBarra.allCases) }; return a }()
                        let d = DibujoBarra(a: a), h = Dictionary(uniqueKeysWithValues: DatoBarra.allCases.map { x in (x, (0..<20).map { i -> Double? in i < 3 ? nil : (v.grafica(x) ?? 0) * (0.6 + 0.4 * sin(Double(i) / 2)) }) })
                        let falta = n == 0 && g == 1 ? ValoresBarra(cpu: 100, ram: 97, presion: 2) : v
                        Image(nsImage: d.conEscudo(d.contenido(falta, h), aviso: g == 0)).renderingMode(.template)
                    }
                }.frame(height: 33)
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.primary)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
