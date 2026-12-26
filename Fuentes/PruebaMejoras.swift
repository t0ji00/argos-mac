import AppKit
import PDFKit

/// Lo nuevo de la 2.3: red del sistema, internet por día, inicio, alertas por programa, notificaciones y resumen. Todo con datos inventados.
func probarMejoras(_ ver: (String, Bool) -> Void) {
    let ahora = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 18, hour: 12))!  // miércoles
    func en(_ s: Double) -> Date { ahora.addingTimeInterval(s) }

    func pro(_ pid: Int, _ n: String, _ cpu: Double = 0) -> Proceso { Proceso(pid: pid, ppid: 1, usuario: "u", cpu: cpu, mb: 0, tiempo: "", ruta: "/x/" + n) }

    // Red del sistema
    let nt = """
    ,state,
    servicio.uno.88,,
    tcp4 *:445<->*:*,Listen,
    tcp6 fe80::1%en0.50001<->2001:db8::9.443,Established,
    udp4 *:5353<->*:*,,
    udp4 *:*<->*:*,,
    mio.99,,
    tcp4 127.0.0.1:80<->127.0.0.1:81,SynSent,
    """
    let ss = interpretarSocketsNettop(nt)
    ver("red del sistema: nettop se entiende", ss.count == 4 && ss[0].nombre == "servicio.uno" && ss[0].pid == 88 && ss[0].puertoLocal == "445" && ss[0].estado == "LISTEN" && ss[1].ipRemota == "2001:db8::9"
        && ss[1].puertoRemoto == "443" && ss[1].estado == "ESTABLISHED" && ss[2].proto == "UDP" && ss[2].puertoLocal == "5353" && ss[3].estado == "SYN_SENT")
    var mio = pro(99, "mio"); mio.uid = getuid()
    ver("red del sistema: lo tuyo no se repite", leerRedSistema([mio], nettop: { (0, nt) })?.map(\.pid) == [88, 88, 88])
    ver("red del sistema: si nettop falla se dice, no se da por vacía", leerRedSistema([], nettop: { (1, nt) }) == nil && leerRedSistema([], nettop: { (0, ",state,\n") }) == nil && leerRedSistema([], nettop: { (0, "") }) == nil)

    // Internet por día
    var t = Trafico()
    t.sumar([1: Bytes(baja: 100, sube: 10), 2: Bytes(baja: 5, sube: 5), 3: Bytes(baja: 1, sube: 0), 4: Bytes(baja: -5, sube: 1)], segundos: 60, nombres: [1: "A", 2: "A", 4: "B"], proyectos: [1: "P"], ahora: ahora)
    let pr = t.programas(.hoy, ahora)
    ver("internet: suma por programa y por proyecto", pr.map(\.nombre) == ["A", Trafico.sinNombre] && pr[0].b == Bytes(baja: 105, sube: 15) && t.proyectos(.hoy, ahora).first?.b == Bytes(baja: 100, sube: 10) && t.medido(.hoy, ahora) == 60)
    t.sumar([1: Bytes(baja: 7, sube: 0)], segundos: 30, nombres: [1: "A"], proyectos: [:], ahora: en(-6 * 86400))
    t.sumar([1: Bytes(baja: 9, sube: 0)], segundos: 30, nombres: [1: "A"], proyectos: [:], ahora: en(-7 * 86400))
    ver("internet: hoy, 7 y 30 días", t.programas(.hoy, ahora)[0].b.baja == 105 && t.programas(.semana, ahora)[0].b.baja == 112 && t.programas(.mes, ahora)[0].b.baja == 121)
    ver("internet: sin tiempo medido no se apunta", { var x = Trafico(); x.sumar([1: Bytes(baja: 1, sube: 1)], segundos: 0, nombres: [:], proyectos: [:], ahora: ahora); return x == Trafico() }())
    var g = Trafico()
    for d in 0..<60 { g.sumar([1: Bytes(baja: 1, sube: 1)], segundos: 1, nombres: [1: "A"], proyectos: [:], ahora: en(Double(d) * 86400)) }
    ver("internet: se borra lo de hace más de \(Trafico.topeDias) días", g.dias.count == Trafico.topeDias && g.dias[claveDia(en(59 * 86400))] != nil && g.dias[claveDia(ahora)] == nil)
    var m = Trafico()
    for i in 0..<400 { m.sumar([i: Bytes(baja: Double(i + 1), sube: 0)], segundos: 1, nombres: [i: "p\(i)"], proyectos: [:], ahora: ahora) }
    ver("internet: tope de programas sin perder bytes", (m.dias.values.first?.programas.count ?? 999) <= Trafico.topeProgramas && m.total(claveDia(ahora)).baja == 80200)
    let c = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: c) }
    let l = LibroTrafico(carpeta: c); l.cargar(); var e = Estado(); e.procesos = [pro(1, "A")]
    l.sumar([1: Bytes(baja: 3, sube: 4)], segundos: 5, e, ahora: ahora); l.guardar()
    let l2 = LibroTrafico(carpeta: c); l2.cargar()
    let f = c.appendingPathComponent("red-por-dia.json")
    ver("internet: se guarda y se lee, solo para tu usuario", l2.t == l.t && l2.t.total(claveDia(ahora)).total == 7 && ((try? FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions]) as? Int) == 0o600)
    try? Data("{roto".utf8).write(to: f); let l3 = LibroTrafico(carpeta: c); l3.cargar()
    ver("internet: un archivo dañado se aparta y se empieza de nuevo", l3.t == Trafico() && FileManager.default.fileExists(atPath: f.path + ".dañado"))

    // Inicio: una app inventada con ayudantes dentro
    let app = c.appendingPathComponent("apps/Falsa.app").path, lib = app + "/Contents/Library/"
    func plist(_ d: [String: Any], _ r: String) { try? FileManager.default.createDirectory(atPath: (r as NSString).deletingLastPathComponent, withIntermediateDirectories: true); (d as NSDictionary).write(toFile: r, atomically: true) }
    plist(["Label": "x.agente", "BundleProgram": "Contents/MacOS/ayuda"], lib + "LaunchAgents/x.plist"); plist(["Label": "x.demonio", "Program": "/no/existe"], lib + "LaunchDaemons/y.plist")
    plist(["CFBundleIdentifier": "x.inicio", "CFBundleExecutable": "Ini"], lib + "LoginItems/Ini.app/Contents/Info.plist")
    let il = leerInicioDeApps([c.appendingPathComponent("apps").path], activos: ["x.agente"])
    ver("inicio: ayudantes que llevan dentro las apps", il.map(\.etiqueta) == ["x.agente", "x.demonio", "Ini"] && il[0].programa == app + "/Contents/MacOS/ayuda" && il[0].estado == "Falsa. Activo ahora" && il[1].estado.contains("no se sabe") && il[2].programa.hasSuffix("MacOS/Ini"))
    ver("inicio: lo de una app no se mueve ni se desactiva desde aquí", il.allSatisfy { !$0.esMio && $0.deApp } && il.allSatisfy { i in !i.acciones(Estado()).contains { $0.titulo.hasPrefix("Desactivar…") || $0.titulo.contains("cuarentena") || $0.titulo.hasPrefix("Firmar") } })
    ver("inicio: launchctl", interpretarLaunchctl("PID\tStatus\tLabel\n-\t0\ta.b\n55\t0\tc d\n") == ["a.b", "c d"])
    let bd: [String: Any] = ["extensions": [["identifier": "x.red", "state": "activated_enabled", "categories": ["com.apple.system_extension.network_extension"], "container": ["bundlePath": "/Applications/Falsa.app"], "stagedBundleURL": ["relative": "file:///Library/SystemExtensions/U/x.red.systemextension/"]],
                                            ["identifier": "x.vieja", "state": "terminated_waiting_to_uninstall_on_reboot"], ["identifier": "x.espera", "state": "activated_waiting_for_user"]]]
    let xe = interpretarExtensiones((try? PropertyListSerialization.data(fromPropertyList: bd, format: .xml, options: 0)) ?? Data(), archivo: "/x")
    ver("inicio: extensiones del sistema", xe.map(\.etiqueta) == ["x.red", "x.espera"] && xe[0].estado == "Falsa. De red. Activa" && xe[0].programa == "/Library/SystemExtensions/U/x.red.systemextension" && xe[1].estado.contains("Espera tu permiso") && interpretarExtensiones(Data(), archivo: "").isEmpty)

    // Programas que consumen mucho
    var a = AjustesRend(); a.programaMin = 15
    func pasos(_ v: inout VigiaProgramas, _ u: (cpu: Double, mb: Double), _ de: Double, _ hasta: Double, _ a: AjustesRend) -> [AvisoRend] { stride(from: de, to: hasta, by: 10).flatMap { v.ver(["X": u], a, ramMac: 16384, ahora: en($0)) } }
    var v1 = VigiaProgramas(); let antes = pasos(&v1, (40, 100), 0, 890, a), justo = pasos(&v1, (40, 100), 890, 5000, a)
    ver("alerta por programa: solo si dura, y una vez", antes.isEmpty && justo.map(\.clave) == ["programa:X"] && justo[0].detalle.contains("40 %"))
    var v2 = VigiaProgramas(); _ = pasos(&v2, (40, 0), 0, 600, a); _ = pasos(&v2, (1, 0), 600, 630, a)
    ver("alerta por programa: un respiro de segundos no reinicia la cuenta", pasos(&v2, (40, 0), 630, 950, a).count == 1)
    var v3 = VigiaProgramas(); _ = pasos(&v3, (40, 0), 0, 600, a); _ = pasos(&v3, (1, 0), 600, 700, a)
    ver("alerta por programa: más de un minuto por debajo sí", pasos(&v3, (40, 0), 700, 1500, a).isEmpty)
    var v4 = VigiaProgramas(); _ = pasos(&v4, (40, 0), 0, 800, a)
    ver("alerta por programa: tras dormir se empieza de nuevo", pasos(&v4, (40, 0), 9000, 9800, a).isEmpty)
    var v5 = VigiaProgramas()
    ver("alerta por programa: memoria", pasos(&v5, (0, 8000), 0, 1000, a).map(\.clave) == ["ram:X"])
    a.programa = false; a.programaRAM = false; var v6 = VigiaProgramas()
    ver("alerta por programa: apagada no avisa", pasos(&v6, (90, 9000), 0, 5000, a).isEmpty)
    let p1 = pro(10, "calculo", 500), p2 = pro(11, "otro", 80), p3 = pro(12, "otro", 80)
    let uso = usoPorPrograma([p1, p2, p3], deProyecto: [10: "P"], incluirProyectos: false, propio: 0)
    ver("alerta por programa: los proyectos quedan fuera de inicio y el uso es del Mac entero", !AjustesRend().incluirProyectos && uso.keys.sorted() == ["otro"] && abs(uso["otro"]!.cpu - 160 / Double(nucleosDelMac)) < 0.01 && usoPorPrograma([p1], deProyecto: [10: "P"], incluirProyectos: true, propio: 0)["calculo"] != nil
        && usoPorPrograma([p2], deProyecto: [:], incluirProyectos: true, propio: 11).isEmpty)
    ver("alerta por programa: los ajustes de la 2.2 se conservan", { let x = try? JSONDecoder().decode(AjustesRend.self, from: Data(#"{"discoGB":25,"cpu":true}"#.utf8)); return x?.discoGB == 25 && x?.cpu == true && x?.programa == true && x?.programaPct == 30 && x?.incluirProyectos == false }())

    // Notificaciones
    func av(_ t: String, _ n: Nivel = .media, _ ir: String = "") -> AvisoMac { AvisoMac(nivel: n, titulo: t, detalle: "d", ir: ir) }
    let aj = AjustesAvisos()
    var q = ColaAvisos(); q.meter([av("uno", .media, "Puertos"), av("dos", .alta, "Puertos"), av("leve", .baja)], aj, ahora: ahora)
    let nada = q.sacar(aj, ahora: en(3)), una = q.sacar(aj, ahora: en(9))
    ver("notificaciones: lo que llega junto sale en una, con lo grave primero", nada.isEmpty && una.count == 1 && una[0].titulo == "2 novedades de seguridad" && una[0].cuerpo == "dos\nuno" && una[0].ir == "Puertos" && una[0].sonido && q.sacar(aj, ahora: en(99)).isEmpty)
    q.meter([av("uno", .media, "Puertos")], aj, ahora: en(3600)); let rep = q.sacar(aj, ahora: en(3700)); q.meter([av("uno", .media, "Puertos")], aj, ahora: en(90000))
    ver("notificaciones: lo mismo no se repite en 24 horas", rep.isEmpty && q.sacar(aj, ahora: en(90010)).map(\.titulo) == ["uno"])
    var ag = aj; ag.desde = .graves; ag.rendimiento = false; var q2 = ColaAvisos()
    q2.meter([av("m"), av("g", .alta), AvisoMac(tipo: .rendimiento, titulo: "r", detalle: "")], ag, ahora: ahora)
    ver("notificaciones: por gravedad y por tipo", q2.sacar(ag, ahora: en(9)).map(\.titulo) == ["g"])
    var ap = aj; ap.activas = false; var q3 = ColaAvisos(); q3.meter([av("g", .alta)], ap, ahora: ahora)
    ver("notificaciones: apagadas no guardan nada", q3.sacar(ap, ahora: en(9)).isEmpty && q3.pendientes.isEmpty)
    func hora(_ h: Int, _ mi: Int = 0) -> Date { Calendar.current.date(bySettingHour: h, minute: mi, second: 0, of: ahora)! }
    var si = aj; si.silencio = true
    var dia = si; dia.silencioDe = 540; dia.silencioA = 600; var igual = si; igual.silencioA = igual.silencioDe
    ver("silencio: también cuando pasa por medianoche", si.enSilencio(hora(23)) && si.enSilencio(hora(7, 59)) && !si.enSilencio(hora(8)) && !si.enSilencio(hora(21, 59)) && dia.enSilencio(hora(9)) && !dia.enSilencio(hora(10)) && !igual.enSilencio(hora(23)) && !aj.enSilencio(hora(23)))
    var q4 = ColaAvisos(); q4.meter([av("m"), av("g", .alta)], si, ahora: hora(6))
    let noche = q4.sacar(si, ahora: hora(6, 1)), manana = q4.sacar(si, ahora: hora(8))
    ver("silencio: lo grave pasa y el resto sale al terminar", noche.map(\.titulo) == ["g"] && manana.map(\.titulo) == ["Mientras había silencio: m"])
    var mudo = si; mudo.gravesSiempre = false; var q5 = ColaAvisos(); q5.meter([av("g", .alta)], mudo, ahora: hora(6))
    ver("silencio: total si se pide", q5.sacar(mudo, ahora: hora(6, 5)).isEmpty && q5.callados.count == 1)
    ver("notificaciones: unos ajustes incompletos o absurdos no rompen nada", { let x = try? JSONDecoder().decode(AjustesAvisos.self, from: Data(#"{"silencioDe":99999,"desde":"?"}"#.utf8)); return x?.silencioDe == 1439 && x?.desde == .medias && x?.activas == true }())

    // Resumen
    let sucio = "Abre /Users/ana/Mis cosas/plan secreto.txt desde 192.168.1.20:443, [2001:db8::9]:80 o https://ejemplo.com/a?k=1 y ~/x/y.sh con ana@ejemplo.com en Mac de Ana, api.ejemplo.com, /Users/ana/Cosas Varias"
    let limpio = ocultarDatos(sucio, usuario: "ana", nombre: "Ana Ruiz", equipo: "Mac de Ana")
    ver("resumen: oculta usuario, rutas y direcciones", !["ana", "secreto", "192", "2001", "db8", "ejemplo", "y.sh", "Mis cosas", "Varias"].contains { limpio.localizedCaseInsensitiveContains($0) })
    ver("resumen: lo normal no se toca", ocultarDatos("Nuevo puerto 8080 de la semana a las 12:30:15 y 1/2 del 50 % de com.empresa.app", usuario: "ana", nombre: "", equipo: "") == "Nuevo puerto 8080 de la semana a las 12:30:15 y 1/2 del 50 % de com.empresa.app")
    let evs = [Evento(fecha: en(-3600), nivel: .alta, titulo: "Grave en /Users/ana/x/y", detalle: "/Users/ana/z/w"), Evento(fecha: en(-7200), nivel: .media, titulo: "Medio", detalle: "x"), Evento(fecha: en(-9000), nivel: .media, titulo: "Medio", detalle: "y"), Evento(fecha: en(-8 * 86400), nivel: .alta, titulo: "Viejo", detalle: "")]
    var est = Estado(); est.trafico = t
    let r = resumirSemana(est, eventos: evs, acciones: [], rendimiento: [], pendientes: [], ahora: ahora)
    ver("resumen: solo 7 días y sin repetir", r.partes[0].lineas.map(\.valor) == ["1", "2", "0"] && r.partes[1].lineas.map(\.texto) == ["Grave en /Users/ana/x/y", "Medio (2 veces)"] && r.frase == "1 cambio grave y 2 importantes.")
    let oc = r.oculto { ocultarDatos($0, usuario: "ana", nombre: "", equipo: "") }
    let pdf = pdfDelResumen(oc, oculto: true).flatMap(PDFDocument.init(data:)), claro = pdfDelResumen(r, oculto: false).flatMap(PDFDocument.init(data:))
    ver("resumen: el PDF tiene texto y, oculto, no lleva datos", pdf?.string?.contains("Medio (2 veces)") == true && pdf?.string?.contains("/Users") == false && pdf?.string?.contains("semana") == true && pdf?.string?.contains("[ruta]") == true && claro?.string?.contains("/Users/ana/z/w") == true)
    var largo = r; largo.partes = [.init(titulo: "Muchas", lineas: (1...200).map { .init(texto: "Línea \($0)", valor: "v\($0)", detalle: String(repeating: "texto ", count: 30)) })]
    let pl = pdfDelResumen(largo, oculto: false).flatMap(PDFDocument.init(data:))
    ver("resumen: un PDF largo reparte todo en páginas", (pl?.pageCount ?? 0) > 3 && pl?.string?.contains("Línea 1\t") != nil && pl?.string?.contains("Línea 200") == true)
    var corte = r, solos = 0  // el título cae en cada sitio posible de la página
    for n in 20..<60 {
        corte.partes = [.init(titulo: "Uno", lineas: (1...n).map { .init(texto: "Línea \($0)") }), .init(titulo: "Protecciones", lineas: [.init(texto: "Final")])]
        let d = pdfDelResumen(corte, oculto: false).flatMap(PDFDocument.init(data:))
        for k in 0..<(d?.pageCount ?? 0) { let s = d?.page(at: k)?.string ?? ""; if s.contains("Protecciones") != s.contains("Final") { solos += 1 } }
    }
    ver("resumen: ningún título queda solo al final de una página", solos == 0)
    let s1 = tocaResumen(hora(12), ultimo: nil), lunes = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 23, hour: 8))!
    ver("resumen: avisa una vez por semana, el lunes desde las 9", !s1.avisar && !tocaResumen(en(86400), ultimo: s1.clave).avisar && !tocaResumen(lunes, ultimo: s1.clave).avisar && tocaResumen(lunes.addingTimeInterval(3700), ultimo: s1.clave).avisar)
}
