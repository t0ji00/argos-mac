import CoreGraphics
import Foundation

/// Comprueba la lectura de datos con salidas de ejemplo de macOS. Uso: monitor --autoprueba
func autoprueba() -> Bool {
    var fallos = 0
    func ver(_ nombre: String, _ ok: Bool) {
        print((ok ? "ok     " : "FALLO  ") + nombre)
        if !ok { fallos += 1 }
    }
    let deTop = interpretarTop("Processes: 746 total\n\nPID    MEM  \n605    1022M \n99140  2496K+\n7      3G-\n8 raro\n")
    ver("memoria del sistema: lee lo que dice top", deTop == [605: 1022, 99140: 2.4375, 7: 3072])
    let procs = interpretarPs("""
          1     0 root               0.0  12000 03-01:02:03 Ss /sbin/launchd
        501     1 ana               12,5 204800       10:00 S+ /Applications/Mi App.app/Contents/MacOS/Mi App
        """, ruta: { _ in nil })
    ver("ps: filas, espacios y coma decimal", procs.count == 2 && procs[1].nombre == "Mi App" && procs[1].cpu == 12.5 && procs[1].mb == 200)

    // Procesos terminados: lo dice el estado Z, no el nombre.
    var term = interpretarPs("""
         50     1 ana                1,0 2048       10:00 S    /x/Editor
         51    50 ana                0,0    0       10:00 Z    <defunct>
         52   999 ana                0,0    0       10:00 Z+   (nada)
         53     1 ana                0,0  100       10:00 S    <defunct>
         54    50 ana                0,0    0       10:00 Z
        """, ruta: { $0 == 53 ? "/tmp/<defunct>" : nil })
    ponerPadres(&term)
    var et = Estado(); et.procesos = term
    et.procesos[3].firma = Firma(tipo: .sinFirma)
    _ = recalcular(&et, [:])
    let z = et.procesos
    ver("terminados: se reconocen por su estado", z.map(\.zombi) == [false, true, true, false, true] && z[1].nombre == "Proceso terminado" && z[1].padre == "Editor" && z[1].v.clase == .gris && z[1].v.motivo.contains("Lo abrió Editor"))
    ver("terminados: padre desconocido", z[2].padre.isEmpty && z[2].v.motivo.contains("un programa que no se ve"))
    ver("terminados: un programa llamado <defunct> es normal", z[3].nombre == "<defunct>" && z[3].v.clase == .sospechoso && et.hallazgos.contains { $0.id.hasPrefix("raro:") })
    func gestos(_ p: Proceso) -> [String] { p.acciones(et).map(\.titulo) }
    ver("terminados: sin acciones, solo ir a quien lo abrió", gestos(z[1]) == ["Ir al programa que lo abrió", "Copiar detalles"] && gestos(z[2]) == ["Copiar detalles"])
    ver("terminados: ni cuentan como sin clasificar ni van a Para revisar", contar(z)[.gris] == 1 && et.hallazgos.count == 1 && crearMarcas([z[1]], .legitimo, et).isEmpty)
    et.procesos += (0..<20).map { Proceso(pid: 200 + $0, ppid: 50, usuario: "ana", cpu: 0, mb: 0, tiempo: "1", ruta: "", zombi: true, padre: "Editor") }
    ver("terminados: muchos del mismo programa, posible fallo suyo", analizar(et).filter { $0.id == "terminados:Editor" }.map(\.nivel) == [.baja])

    let lsof = interpretarLsof("""
        p501
        cMi\\x20App
        Lana
        f10
        tIPv4
        PTCP
        n192.168.1.5:50000->1.1.1.1:443
        TST=ESTABLISHED
        TQR=0
        f11
        tIPv6
        PTCP
        n*:8080
        TST=LISTEN
        f12
        tIPv4
        PTCP
        n192.168.1.5:8080->192.168.1.9:51000
        TST=ESTABLISHED
        f13
        tIPv4
        PUDP
        n*:*
        """)
    ver("lsof: sockets", lsof.count == 4 && lsof[0].nombre == "Mi App" && lsof[0].puertoRemoto == "443" && lsof[1].estado == "LISTEN")

    let nuevo = interpretarNetstat("""
        Active Internet connections (including servers)
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)      rxbytes      txbytes  rhiwat  shiwat    process:pid    state  options
        tcp4       0      0  *.22                   *.*                    LISTEN            0            0  131072  131072        launchd:1      00100 00000006
        tcp4       0      0  192.168.1.5.50000      1.1.1.1.443            ESTABLISHED       9            9  131072  131072         Mi App:501    00102 00000000
        """)
    ver("netstat: formato nuevo", nuevo.count == 2 && nuevo[0].pid == 1 && nuevo[0].puertoLocal == "22" && nuevo[1].nombre == "Mi App")
    let viejo = interpretarNetstat("""
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)     rhiwat shiwat    pid   epid  state    options
        tcp6       0      0  ::1.631                *.*                    LISTEN      131072 131072    77      0 0x0100 0x00000106
        """)
    ver("netstat: formato antiguo", viejo.count == 1 && viejo[0].pid == 77 && viejo[0].ipLocal == "::1")

    ver("red: lectura parcial", esRedParcial(lsof: lsof, netstat: []) && !esRedParcial(lsof: lsof, netstat: nuevo) && !esRedParcial(lsof: [], netstat: []))
    let (con, pue) = clasificarRed(lsof: lsof, netstat: nuevo, procesos: procs)
    ver("red: entrantes y salientes", con.count == 2 && con.first { $0.puerto == 443 }?.entrante == false && con.first { $0.puerto == 8080 }?.entrante == true)
    ver("red: puertos sin duplicados", Set(pue.map(\.puerto)) == [22, 8080] && pue.allSatisfy(\.expuesto))
    ver("red: alcance", alcanceDe("127.0.0.1") == .local && alcanceDe("::1") == .local && alcanceDe("172.20.0.1") == .red
        && alcanceDe("172.40.0.1") == .internet && alcanceDe("fe80::1%en0") == .red && alcanceDe("::ffff:10.0.0.1") == .red
        && alcanceDe("2606:4700::1111") == .internet && alcanceDe("*") == .todas)

    func le(_ n: Int) -> [UInt8] { (0..<4).map { UInt8((n >> (8 * $0)) & 255) } }
    let textos = Array(".ejemplo.com\0sesion\0/\0SECRETO\0".utf8)
    var c = le(56 + textos.count) + le(0) + le(5) + le(0) + le(56) + le(69) + le(76) + le(78) + [UInt8](repeating: 0, count: 8)
    c += withUnsafeBytes(of: Double(800_000_000).bitPattern.littleEndian) { Array($0) } + [UInt8](repeating: 0, count: 8) + textos
    let pagina: [UInt8] = [0, 0, 1, 0] + le(1) + le(16) + le(0) + c
    let archivo = Array("cook".utf8) + [0, 0, 0, 1] + le(pagina.count).reversed() + pagina
    let saf = (try? interpretarSafari(archivo)) ?? []
    ver("Safari: cookie sin valor", saf.count == 1 && saf[0].sitio == ".ejemplo.com" && saf[0].nombre == "sesion" && saf[0].https && saf[0].oculta
        && saf[0].caduca == Date(timeIntervalSinceReferenceDate: 800_000_000))
    ver("Safari: archivo dañado no rompe", (try? interpretarSafari(Array(archivo.prefix(60)))) == nil)
    ver("rastreadores", esRastreador("x.doubleclick.net") && !esRastreador("nodoubleclick.net"))

    var e = Estado()
    e.puertos = pue
    e.procesos = [Proceso(pid: 9, ppid: 1, usuario: "ana", cpu: 0, mb: 1, tiempo: "1", ruta: "/private/tmp/x", firma: Firma(tipo: .sinFirma)),
                  Proceso(pid: 10, ppid: 1, usuario: "ana", cpu: 0, mb: 1, tiempo: "1", ruta: "/Applications/AnyDesk.app/Contents/MacOS/AnyDesk", firma: Firma(tipo: .desarrollador))]
    ver("análisis", analizar(e).map(\.id) == ["raro:/private/tmp/x", "remoto:anydesk", "puerto:22"])
    ver("identidad sin versión", identidad("/opt/homebrew/Cellar/node/22.1.0/bin/node", "node") == "/opt/homebrew/Cellar/node/*/bin/node")
    var m = Memoria()
    ver("novedades", m.novedades("t", [("a", 1)]).isEmpty && m.novedades("t", [("a", 1), ("b", 2)]) == [2] && m.novedades("t", [("b", 2)]).isEmpty)
    ver("carpetas protegidas", enCarpetaProtegida("/Users/ana/Documents/x/y", casa: "/Users/ana") && enCarpetaProtegida("/Volumes/USB/x", casa: "/Users/ana")
        && !enCarpetaProtegida("/Users/ana/Library/x", casa: "/Users/ana") && !enCarpetaProtegida("/Applications/Documents/x", casa: "/Users/ana"))
    let puerta = DispatchSemaphore(value: 0), lenta = Cache(hilos: 1, provisional: 0) { _ in puerta.wait(); return 1 }
    let inicio = Date()
    ver("una comprobación atascada no bloquea", lenta.valor("a", sobre: "a") == 0 && lenta.valor("a", sobre: "a") == 0 && Date().timeIntervalSince(inicio) < 1)
    puerta.signal()
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let grande = CGContext(data: nil, width: 4000, height: 3000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    let guardada = grande.map { (try? guardarImagen($0, en: tmp)) != nil } ?? false, chica = leerImagen(tmp, lado: Apariencia.ladoMaximo)
    ver("fondo: se guarda y se reduce a 2560", guardada && chica?.width == 2560 && chica?.height == 1920)
    try? Data("esto no es una imagen".utf8).write(to: tmp)
    ver("fondo: un archivo dañado no se acepta", leerImagen(tmp, lado: 2560) == nil)
    var rec = Recorrido()
    ver("atrás: al empezar no hay adónde volver", !rec.puedeVolver && rec.enInicio)
    rec.ir(.conexiones, filtro: "Entrantes"); rec.filtrar("Internet"); rec.ir(.procesos); rec.ir(.procesos)
    ver("atrás: repetir sección no cuenta", rec.anteriores.count == 2)
    rec.volver()
    ver("atrás: vuelve con su filtro", rec.actual == Lugar(seccion: .conexiones, filtro: "Internet"))
    rec.volver(); rec.volver()
    ver("atrás: termina en Inicio", rec.enInicio && !rec.puedeVolver)

    var limpio = Estado()
    limpio.extensiones = [Extension_(navegador: "N", perfil: "P", clave: "a", nombre: "A", version: "1", todosLosSitios: false, permisos: "")]
    ver("recomendaciones: ninguna si no hay motivo", recomendar(limpio, arranque: true, notificaciones: true).isEmpty
        && recomendar(limpio, arranque: true, notificaciones: nil).isEmpty)
    var con2 = e
    con2.redParcial = true
    con2.protecciones = [Proteccion(id: "firewall", nombre: "Cortafuegos", nivel: .media, activo: false, consejo: "")]
    con2.extensiones = limpio.extensiones + [Extension_(navegador: "N", perfil: "P", clave: "b", nombre: "B", version: "1", todosLosSitios: true, permisos: "")]
    con2.cookies = [Cookie(id: "1", navegador: "N", perfil: "P", sitio: "x", nombre: "c", caduca: nil, soloHTTPS: true, ocultaAScripts: true, rastreo: true)]
    con2.inicio = [ItemInicio(archivo: "/L/x.plist", tipo: "", etiqueta: "x", programa: "/no", orden: "/no", interprete: false, firma: Firma(tipo: .noExiste))]
    con2.hallazgos = analizar(con2)
    let rs = recomendar(con2, arranque: false, notificaciones: false), ids = rs.map(\.id)
    ver("recomendaciones: una por hallazgo, sin repetir", Set(ids).count == ids.count && con2.hallazgos.allSatisfy { ids.contains($0.id) })
    ver("recomendaciones: reglas propias", ["rec:compartir", "rec:notificaciones", "rec:extensiones", "rec:cookies", "rec:arranque"].allSatisfy(ids.contains)
        && rs.first { $0.id == "rec:extensiones" }?.porque.hasPrefix("1 de 2 ") == true)
    ver("recomendaciones: por importancia", rs.map(\.nivel) == rs.map(\.nivel).sorted() && rs.first?.nivel == .alta)
    ver("recomendaciones: todas llevan a algún sitio", rs.allSatisfy { $0.accion != nil })
    ver("frase de estado", fraseEstado([], revisado: true).contains("ha podido revisar") && fraseEstado(con2.hallazgos, revisado: true).contains("1 de nivel alto"))
    let dev = Firma(tipo: .desarrollador, autor: "Uno"), otro = Firma(tipo: .desarrollador, autor: "Dos"), nada = Firma(tipo: .sinFirma), app = "/Applications/A.app/Contents/MacOS/A"
    func clase(_ r: String, _ f: TipoFirma) -> Clase { clasificarPrograma(r, Firma(tipo: f)).clase }
    ver("color: programas", clase(app, .apple) == .legitimo && clase(app, .desarrollador) == .legitimo && clase(app, .local) == .conocido && clase(app, .sinFirma) == .conocido
        && clase(app, .invalida) == .sospechoso && clase("/private/tmp/x", .local) == .sospechoso && clase("/private/tmp/x", .desarrollador) == .legitimo
        && clase("/Applications/AnyDesk.app/x", .desarrollador) == .conocido && clase("/Applications/AnyDesk.app/x", .invalida) == .sospechoso)
    ver("color: lo que no se sabe va en gris", clase(app, .pendiente) == .gris && clase(app, .desconocida) == .gris && clase("", .desconocida) == .gris)
    ver("color: sin archivo en disco", clase(app, .noExiste) == .conocido && clase("/private/tmp/x", .noExiste) == .sospechoso)

    func proceso(_ f: Firma, _ ruta: String = app) -> Proceso { Proceso(pid: 1, ppid: 1, usuario: "", cpu: 0, mb: 1, tiempo: "", ruta: ruta, firma: f) }
    func puerto(_ n: Int, _ f: Firma) -> Puerto { Puerto(id: "\(n)", puerto: n, servicio: "", programa: "A", ruta: app, usuario: "", proto: "TCP", alcance: .todas, firma: f) }
    func conexion(_ entra: Bool, _ n: Int, _ f: Firma) -> Conexion {
        Conexion(id: "\(entra)\(n)", programa: "A", ruta: app, entrante: entra, ip: "192.0.2.1", puerto: n, servicio: "", alcance: .internet, proto: "TCP", estado: "", firma: f)
    }
    var k = Estado()
    k.procesos = [proceso(dev)]
    k.puertos = [puerto(8080, dev), puerto(22, dev)]
    k.conexiones = [conexion(false, 443, dev), conexion(true, 9000, dev), conexion(false, 23, dev)]
    k.extensiones = con2.extensiones
    k.cookies = con2.cookies
    _ = recalcular(&k, [:])
    ver("color: gana lo más grave", k.puertos.map(\.v.clase) == [.legitimo, .conocido] && k.conexiones.map(\.v.clase) == [.legitimo, .sospechoso, .conocido])
    ver("color: extensiones y cookies", k.extensiones.map(\.v.clase) == [.gris, .conocido] && k.cookies[0].v.clase == .conocido)
    ver("color: todos con motivo", (k.procesos.map(\.v) + k.puertos.map(\.v) + k.conexiones.map(\.v) + k.extensiones.map(\.v) + k.cookies.map(\.v)).allSatisfy { !$0.motivo.isEmpty })

    var mm = Memoria(), sinF = Estado()
    sinF.procesos = [proceso(nada)]
    sinF.puertos = [puerto(8080, nada), puerto(9090, nada)]
    _ = recalcular(&sinF, [:])
    ver("marcas: antes hay un asunto", sinF.hallazgos.map(\.id) == ["firma:/Applications/A.app"])
    mm.marcar(crearMarcas(sinF.procesos, .legitimo, sinF))
    _ = recalcular(&sinF, mm.marcas)
    ver("marcas: el programa pasa su color a sus puertos", sinF.procesos[0].v.marcado && sinF.puertos.allSatisfy { $0.v.clase == .legitimo && !$0.v.marcado })
    ver("marcas: legítimo quita el asunto", sinF.hallazgos.isEmpty)
    mm.marcar(crearMarcas([sinF.puertos[0]], .sospechoso, sinF))
    _ = recalcular(&sinF, mm.marcas)
    ver("marcas: la propia manda sobre la heredada", sinF.puertos.map(\.v.clase) == [.sospechoso, .legitimo] && sinF.puertos[0].v.marcado)
    ver("marcas: sospechoso añade un asunto que lleva a su sección", sinF.hallazgos.count == 1 && sinF.hallazgos[0].nivel == .alta
        && recomendar(sinF, arranque: true, notificaciones: true)[0].accion == .seccion(.puertos, nil))
    mm.marcar(crearMarcas(sinF.procesos, nil, sinF)); mm.marcar(crearMarcas(sinF.puertos, nil, sinF))
    _ = recalcular(&sinF, mm.marcas)
    ver("marcas: automático lo devuelve todo", mm.marcas.isEmpty && sinF.hallazgos.map(\.id) == ["firma:/Applications/A.app"] && sinF.puertos[0].v.clase == .conocido)

    mm.marcar(crearMarcas(k.procesos, .conocido, k))
    func tras(_ f: Firma) -> (Veredicto, [MarcaRota]) { var x = Estado(); x.procesos = [proceso(f)]; let r = recalcular(&x, mm.marcas); return (x.procesos[0].v, r) }
    ver("marcas: valen con la misma firma", tras(dev).0.marcado && tras(dev).1.isEmpty)
    ver("marcas: caen si cambia el autor o empeora la firma", !tras(otro).0.marcado && tras(otro).1.count == 1 && tras(nada).0.clase == .conocido && tras(nada).1.count == 1)
    ver("marcas: una firma sin leer no avisa", !tras(Firma(tipo: .pendiente)).0.marcado && tras(Firma(tipo: .pendiente)).1.isEmpty && tras(Firma(tipo: .noExiste)).1.isEmpty)
    let r1 = mm.marcasRotas(tras(nada).1).count, r2 = mm.marcasRotas(tras(nada).1).count
    ver("marcas: el cambio se avisa una vez", r1 == 1 && r2 == 0)
    mm.marcar(crearMarcas(k.procesos, .sospechoso, k))
    ver("marcas: sospechoso no caduca", tras(otro).0.clase == .sospechoso && tras(otro).1.isEmpty)
    ver("marcas: no se marca sin firma comprobada", crearMarcas([proceso(Firma(tipo: .pendiente))], .legitimo, Estado()).isEmpty)

    let viejo2 = """
        {"eventos":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","fecha":700000000,"nivel":1,"titulo":"t","detalle":"d"}],"vistos":{"hallazgo":["a","b"]},
         "ignorados":["puerto:22"],"destinos":{"A|1.1.1.1|443|false":{"programa":"A","ip":"1.1.1.1","puerto":443,"entrante":false,"host":"h","primera":1,"ultima":2}}}
        """
    let leida = try? JSONDecoder().decode(Memoria.self, from: Data(viejo2.utf8))
    ver("historial anterior: se lee entero", leida?.eventos.count == 1 && leida?.vistos["hallazgo"]?.count == 2 && leida?.ignorados == ["puerto:22"]
        && leida?.destinos["A|1.1.1.1|443|false"]?.host == "h" && leida?.marcas.isEmpty == true)
    let vuelta = (try? JSONEncoder().encode(mm)).flatMap { try? JSONDecoder().decode(Memoria.self, from: $0) }
    ver("historial nuevo: guarda las marcas", vuelta?.marcas.count == 1 && vuelta?.marcas.values.first?.clase == .sospechoso)
    ver("memoria: huella propia y total del Mac", (huellaDePid(Int(getpid())) ?? 0) > 1 && leerMemoriaMac().map { $0.usada > 100 && $0.usada < $0.total * 1.5 } == true)
    ver("memoria: archivo que falta frente a permiso", faltaArchivo("/no/existe") && !faltaArchivo("/usr/bin/true") && !ejecutableBorrado(Int(getpid()), CommandLine.arguments[0]) && !ejecutableBorrado(1, "/sbin/launchd"))
    ver("firma de Apple", leerFirma("/usr/bin/true").tipo == .apple)
    probarAgentes(ver)
    probarAcciones(ver)
    probarProteccion(ver)
    probarInventario(ver)
    probarRendimiento(ver)
    probarBarra(ver)
    MainActor.assumeIsolated { probarSegundoPlano(ver) }
    probarMejoras(ver)
    probarTemperatura(ver)
    probarIphone(ver)
    let deFw = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-fw-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: deFw, withIntermediateDirectories: true)
    probarCortafuegos(ver, deFw)
    probarFirmar(ver, deFw.appendingPathComponent("firmar"))
    try? FileManager.default.removeItem(at: deFw)
    print(fallos == 0 ? "Todo correcto" : "\(fallos) fallos")
    return fallos == 0
}

/// Lee este Mac de verdad y muestra solo cantidades, sin nombres ni direcciones. Uso: monitor --informe
func informe() {
    do {
        let p = try leerProcesos()
        print("procesos: \(p.count), con ruta completa: \(p.filter { $0.ruta.hasPrefix("/") }.count)")
        let (c, q, parcial) = try leerRed(p)
        print("conexiones: \(c.count), entrantes: \(c.filter(\.entrante).count), con programa: \(c.filter { !$0.ruta.isEmpty }.count)")
        print("puertos: \(q.count), abiertos a la red: \(q.filter(\.expuesto).count), con programa: \(q.filter { !$0.ruta.isEmpty }.count)")
        var e = Estado()
        e.procesos = p; e.conexiones = c; e.puertos = q
        e.inicio = leerInicio(); e.extensiones = leerExtensiones(); e.cookies = leerCookies(conSafari: false).0
        var firmasDe: [String: Firma] = [:]
        func f(_ r: String) -> Firma { if enCarpetaProtegida(r) { return Firma(tipo: .pendiente) }; let x = firmasDe[r] ?? leerFirma(r); firmasDe[r] = x; return x }
        for i in e.procesos.indices where e.procesos[i].firma.tipo != .noExiste && !e.procesos[i].zombi { e.procesos[i].firma = f(e.procesos[i].ruta) }
        for i in e.conexiones.indices { e.conexiones[i].firma = f(e.conexiones[i].ruta) }
        for i in e.puertos.indices { e.puertos[i].firma = f(e.puertos[i].ruta) }
        for i in e.inicio.indices { e.inicio[i].firma = f(e.inicio[i].programa) }
        e.fichas = LectorIA().fichas(e.procesos)
        _ = recalcular(&e, [:])
        print("agentes: \(e.agentes.count), por producto: \(Dictionary(grouping: e.agentes, by: \.producto).mapValues(\.count)), con puerto a la red: \(e.agentes.filter { !$0.expuestos.isEmpty }.count), procesos: \(e.agentes.map(\.procesos.count)), color: \(e.agentes.map(\.v.clase.texto))")
        print("  en Agentes, por tipo: \(Dictionary(grouping: e.agentes, by: \.tipo.rawValue).mapValues(\.count))")
        print("servidores MCP: \(Dictionary(grouping: leerMCP(), by: \.agente).mapValues(\.count))")
        let dentro = c.filter { $0.alcance == .local }
        print("conexiones locales: \(dentro.count) dentro del Mac (\(dentro.filter { !$0.pareja.isEmpty }.count) con los dos programas), \(c.filter { $0.alcance == .red }.count) con la red")
        print("procesos sobre los que no se puede actuar: \(p.filter { motivoBloqueo(pid: $0.pid, ruta: $0.ruta, uid: $0.uid) != nil }.count) de \(p.count)")
        func color<T: Clasificable>(_ n: String, _ x: [T]) {
            let k = contar(x)
            print("color, \(n): " + Clase.enOrden.map { "\($0.texto) \(k[$0] ?? 0)" }.joined(separator: ", "))
            for (motivo, y) in Dictionary(grouping: x.filter { $0.v.clase == .sospechoso }, by: \.v.motivo) { print("  rojo (\(y.count)): \(motivo)") }
        }
        color("procesos", e.procesos); color("puertos", e.puertos); color("conexiones", e.conexiones)
        color("inicio", e.inicio); color("extensiones", e.extensiones); color("cookies", e.cookies)
        if let mac = leerMemoriaMac() { print("memoria: " + mac.frase) }
        print("procesos con huella: \(p.filter(\.huella).count), con RSS: \(p.filter { !$0.huella }.count), sin archivo en disco: \(p.filter { $0.firma.tipo == .noExiste }.count)")
        print("red: \(parcial ? "parcial (sin procesos del sistema)" : "completa")")
        let firmas = Dictionary(grouping: Set(p.map(\.ruta)).map { f($0).tipo.rawValue }, by: { $0 }).mapValues(\.count)
        print("firmas: \(firmas)")
    } catch { print("ERROR: \(error.localizedDescription)") }
    print("inicio automático: \(leerInicio().count)")
    for x in leerProtecciones() { print("\(x.id): \(x.activo.map { $0 ? "activado" : "desactivado" } ?? "sin respuesta")") }
    let (k, avisos) = leerCookies(conSafari: false)
    print("cookies por navegador: \(Dictionary(grouping: k, by: \.navegador).mapValues(\.count)), avisos: \(avisos.count)")
    print("extensiones: \(leerExtensiones().count)")
}

/// Mide el gasto de la vigilancia, incluidas las herramientas que lanza, sin tocar el historial. Uso: monitor --consumo [segundos]
func consumo(_ segundos: Double, _ rend: RitmoRend?) {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-consumo-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    func usado() -> (Double, Double) {
        func s(_ q: Int32) -> Double { var r = rusage(); getrusage(q, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        return (s(RUSAGE_SELF), s(RUSAGE_CHILDREN))
    }
    let motor = Motor(carpeta: tmp, conRed: false)
    let r = MotorRend(carpeta: tmp), cerrojo = NSLock()
    // Lo que dirían las listas, con el ritmo normal, para compararlo con el sistema. No se dan nombres.
    var muestra: Muestra?, propios: [Consumo] = [], primeros: [(Double, Int)] = [], contar = false
    r.alCambiar = { f in cerrojo.lock(); muestra = f.muestra; cerrojo.unlock() }
    motor.alActualizar = { e, _ in
        cerrojo.lock(); defer { cerrojo.unlock() }
        guard contar, let m = muestra else { return }
        propios.append(propio(e, m))
        if let p = porPrograma(e.procesos, m).max(by: { $0.cpu < $1.cpu }) { primeros.append((p.cpu, p.procesos)) }
    }
    motor.arrancar()
    if let rend { r.arrancar(); r.ver(rend == .oculta ? .otra : rend) }  // mismo ritmo, pero entrega lo leído
    sleep(210)  // el primer análisis tras arrancar dura unos 3 minutos, y las primeras firmas se comprueban una sola vez y no cuentan
    cerrojo.lock(); contar = true; cerrojo.unlock()
    let a = usado(), t = Date()
    usleep(UInt32(segundos * 1_000_000))
    let b = usado(), d = Date().timeIntervalSince(t)
    print(String(format: "app %.2f %%, herramientas de macOS %.2f %% de un núcleo", (b.0 - a.0) / d * 100, (b.1 - a.1) / d * 100))
    cerrojo.lock(); defer { cerrojo.unlock() }
    let buenos = propios.filter { !$0.sinCPU }, media = buenos.map(\.cpu).reduce(0, +) / Double(max(1, buenos.count))
    print(String(format: "Línea de Argos: media %.2f %% de un núcleo, sale como ", media) + enDelMac(media) + " del Mac (\(buenos.count) muestras)")
    if !primeros.isEmpty { let x = primeros.map(\.0).reduce(0, +) / Double(primeros.count); print("El que más consume: \(primeros.last!.1) procesos, " + enDelMac(x) + String(format: " del Mac (%.0f %% de un núcleo)", x)) }
}
