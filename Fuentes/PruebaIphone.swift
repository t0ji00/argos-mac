import Foundation

/// Un Recordatorios inventado, con listas ajenas dentro, que apunta todo lo que se le pide.
private final class RecFalso: AlmacenRec {
    var listas = ["ajena": "Compra"], cosas: [String: (lista: String, titulo: String, notas: String, hecho: Bool, alarma: Date)] = ["de-otro": ("ajena", "Pan", "", false, Date())]
    var tocados: Set<String> = [], serie = 0, nube = true, falla = false
    func existe(lista: String) -> Bool { tocados.insert(lista); return listas[lista] != nil }
    func crearLista(_ nombre: String) throws -> String { guard nube else { throw Fallo(sinNube) }; serie += 1; listas["l\(serie)"] = nombre; return "l\(serie)" }
    func crear(lista: String, titulo: String, notas: String, alarma: Date, grave: Bool) throws -> String {
        if falla { throw Fallo("no") }
        serie += 1; cosas["r\(serie)"] = (lista, titulo, notas, false, alarma); return "r\(serie)"
    }
    func leer(_ id: String) -> (titulo: String, hecho: Bool)? { tocados.insert(id); return cosas[id].map { ($0.titulo, $0.hecho) } }
    func borrar(_ id: String) throws { tocados.insert(id); cosas[id] = nil }
    var mios: [String] { cosas.filter { $0.value.lista != "ajena" }.map(\.value.titulo) }
}

/// Avisos en el iPhone y permisos (2.4). No toca Recordatorios de verdad ni pide nada.
func probarIphone(_ ver: (String, Bool) -> Void) {
    let ahora = Date(timeIntervalSince1970: 1_798_000_010), tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-iphone-" + UUID().uuidString)
    func en(_ s: Double) -> Date { ahora.addingTimeInterval(s) }
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: tmp) }

    // Textos
    func av(_ n: Nivel, _ t: AvisoMac.Tipo = .seguridad, _ i: Int = 0) -> AvisoMac { AvisoMac(tipo: t, nivel: n, titulo: "Programa secreto \(i)", detalle: "/Users/ana/x 203.0.113.5") }
    func titulos(_ l: [AvisoMac]) -> [String] { var q = ColaAvisos(), a = AjustesAvisos(); a.desde = .todas; q.meter(l, a, ahora: ahora); return q.sacar(a, ahora: en(9)).map(tituloIphone) }
    let t = [titulos([av(.alta)]), titulos([av(.alta), av(.alta, .seguridad, 1)]), titulos([av(.alta), av(.media, .seguridad, 1)]), titulos([av(.media)]), titulos([av(.baja)]), titulos([av(.media, .rendimiento)]), titulos([av(.media, .resumen)])].flatMap { $0 }
    ver("iphone: el texto general dice cuántos y de qué clase", t == ["Argos: 1 aviso grave. Míralo en tu Mac", "Argos: 2 avisos graves. Míralos en tu Mac", "Argos: 2 avisos, 1 grave. Míralos en tu Mac", "Argos: 1 aviso importante. Míralo en tu Mac",
                                                                      "Argos: 1 novedad. Mírala en tu Mac", "Argos: 1 aviso de rendimiento. Míralo en tu Mac", "Argos: tu resumen de la semana está listo"])
    ver("iphone: sin programas, rutas ni direcciones", !t.contains { $0.contains("secreto") || $0.contains("/") || $0.contains("203") })
    ver("iphone: apagado de fábrica y sin detalle", { let a = AjustesAvisos(); return !a.iphone && !a.iphoneDetalle && a.iphoneMargen == 2 }())
    ver("iphone: los ajustes de la 2.3 se conservan", { let x = try? JSONDecoder().decode(AjustesAvisos.self, from: Data(#"{"silencio":true,"desde":0,"iphoneMargen":999}"#.utf8)); return x?.silencio == true && x?.desde == .graves && x?.iphone == false && x?.iphoneMargen == 15 }())

    // Hora de la alarma: minuto entero, y nunca antes del margen
    let h = horaDeAlarma(ahora, margen: 2).timeIntervalSince(ahora)
    ver("iphone: la alarma cae en minuto entero y deja el margen", h >= 120 && h < 180 && horaDeAlarma(ahora, margen: 2).timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0 && horaDeAlarma(ahora, margen: 0) > en(59))

    // Crear, y solo lo suyo
    let f = RecFalso(), r = Recordador(f, carpeta: tmp)
    let s1 = r.enviar("Argos: a", notas: "", grave: true, margen: 2, ahora: ahora)
    ver("iphone: crea su lista y un recordatorio con alarma", s1 == .enviado(horaDeAlarma(ahora, margen: 2)) && f.listas.values.sorted() == ["Argos", "Compra"] && f.mios == ["Argos: a"])
    _ = r.enviar("Argos: b", notas: "", grave: true, margen: 2, ahora: en(5))
    ver("iphone: usa siempre la misma lista", f.listas.count == 2 && f.mios.count == 2)
    ver("iphone: lo apuntado se guarda solo para tu usuario y se recupera", { var s = stat(); stat(tmp.path + "/recordatorios.json", &s); return s.st_mode & 0o777 == 0o600 && Recordador(f, carpeta: tmp).g == r.g }())
    r.limpiar(vistos: true, ahora: en(20))
    ver("iphone: al mirar Argos se quitan los suyos, y lo ajeno ni se mira", f.mios.isEmpty && f.cosas["de-otro"] != nil && f.tocados.isDisjoint(with: ["de-otro", "ajena"]))

    // Hechos, viejos, cambiados y pruebas
    _ = r.enviar("Argos: hecho", notas: "", grave: true, margen: 2, ahora: en(30)); f.cosas[r.g.mios[0].id]?.hecho = true
    _ = r.enviar("Argos: cambiado", notas: "", grave: true, margen: 2, ahora: en(40)); let c = r.g.mios.last!.id; f.cosas[c]?.titulo = "Llamar a Ana"
    _ = r.enviar("Argos: queda", notas: "", grave: true, margen: 2, ahora: en(50))
    ver("iphone: quita los hechos y deja en paz el que cambió la persona", f.mios.sorted() == ["Argos: queda", "Llamar a Ana"] && r.g.mios.count == 1)
    r.limpiar(ahora: en(6 * 86400)); let seis = f.mios.count; r.limpiar(ahora: en(8 * 86400))
    ver("iphone: los viejos se van a los 7 días", seis == 2 && f.mios == ["Llamar a Ana"])
    _ = r.enviar("Argos: prueba", notas: "", grave: false, margen: 2, prueba: true, ahora: en(100)); r.limpiar(vistos: true, ahora: en(110)); let sigue = f.mios.contains("Argos: prueba"); r.limpiar(vistos: true, ahora: en(500))
    ver("iphone: la prueba no se quita antes de sonar", sigue && !f.mios.contains("Argos: prueba"))

    // Tope diario: los leves no dejan sin sitio a los graves
    f.cosas = f.cosas.filter { $0.value.lista == "ajena" }
    let dia = en(20 * 86400), l = (0..<11).map { r.enviar("Argos: leve \($0)", notas: "", grave: false, margen: 1, ahora: dia.addingTimeInterval(Double($0))) }, g = (0..<6).map { r.enviar("Argos: grave \($0)", notas: "", grave: true, margen: 1, ahora: dia.addingTimeInterval(20 + Double($0))) }
    ver("iphone: tope diario, con sitio reservado para los graves", l.filter { $0 == .tope }.count == 3 && g.filter { $0 == .tope }.count == 2 && f.mios.count == 12 && f.cosas.values.filter { $0.notas == "Hoy ya no se enviarán más al iPhone." }.count == 1)
    ver("iphone: al día siguiente se vuelve a enviar", r.enviar("Argos: otro", notas: "", grave: false, margen: 1, ahora: dia.addingTimeInterval(86400)) != .tope)
    r.limpiar(todos: true, ahora: dia.addingTimeInterval(86410))
    ver("iphone: al apagarlo no queda ninguno suyo", f.mios.isEmpty && r.g.mios.isEmpty && f.cosas["de-otro"] != nil)

    // Lo que puede fallar
    f.listas = ["ajena": "Compra"]; _ = r.enviar("Argos: z", notas: "", grave: true, margen: 2, ahora: en(40 * 86400))
    ver("iphone: si se borra la lista, se crea otra", f.listas.values.sorted() == ["Argos", "Compra"] && f.mios == ["Argos: z"])
    f.falla = true
    ver("iphone: si Recordatorios falla, se dice", { if case .fallo = r.enviar("Argos: y", notas: "", grave: true, margen: 2, ahora: en(40 * 86400 + 5)) { return true }; return false }())
    let sin = RecFalso(); sin.nube = false; let otra = tmp.appendingPathComponent("b"); try? FileManager.default.createDirectory(at: otra, withIntermediateDirectories: true)
    ver("iphone: sin iCloud se explica y no se crea nada", Recordador(sin, carpeta: otra).enviar("Argos: x", notas: "", grave: true, margen: 2, ahora: ahora) == .fallo(sinNube) && sin.mios.isEmpty && sin.listas.count == 1)
    let nd = RecFalso()
    ver("iphone: si no se puede apuntar, no deja un recordatorio perdido", { if case .fallo = Recordador(nd, carpeta: tmp.appendingPathComponent("no/existe")).enviar("Argos: x", notas: "", grave: true, margen: 2, ahora: ahora) { return nd.mios.isEmpty }; return false }())
    ver("iphone: la prueba dice a qué hora se envió", textoDePrueba(.enviado(en(120)), enviada: ahora).contains(horaConSegundos(ahora)))

    // El programa compilado no lleva ninguna orden para enumerar recordatorios. Los nombres van partidos para no encontrarse a sí mismos.
    let yo = (try? Data(contentsOf: URL(fileURLWithPath: Bundle.main.executablePath ?? ""), options: .mappedIfSafe)) ?? Data()
    let vetadas = [["calendars", "ForEntityType"], ["fetch", "RemindersMatching"], ["predicate", "ForReminders"], ["predicateFor", "IncompleteReminders"], ["predicateFor", "CompletedReminders"], ["default", "CalendarForNewReminders"], ["calendars", "ForSource"], ["events", "MatchingPredicate"], ["calendarItems", "WithExternalIdentifier"]]
    ver("iphone: no puede leer ni enumerar los recordatorios ajenos", yo.count > 100_000 && yo.range(of: Data("calendarItemWithIdentifier:".utf8)) != nil && !vetadas.contains { yo.range(of: Data($0.joined().utf8)) != nil })
    setenv("PRUEBA_AJENA", "x", 1); defer { unsetenv("PRUEBA_AJENA") }
    ver("seguridad: las herramientas no heredan variables de fuera", Set(ejecutar("/usr/bin/env", []).salida.split(separator: "\n").map { String($0.prefix { $0 != "=" }) }).subtracting(["PATH", "HOME", "LC_ALL", "__CF_USER_TEXT_ENCODING"]).isEmpty)

    // Permisos
    let p = permisosDeArgos(HechosPermisos(notificaciones: true, recordatorios: .negado, disco: false, arranque: false)), q = permisosDeArgos(HechosPermisos(notificaciones: nil, recordatorios: .concedido, disco: true, arranque: true))
    ver("permisos: cada uno con su estado, sin inventar el que no se sabe", p.map(\.estado) == [.si, .no, .no, .nose, .apagado, .cada] && q.map(\.estado) == [.no, .si, .si, .si, .si, .cada] && p.allSatisfy { !$0.para.isEmpty })
    ver("permisos: acceso total se mira sin leer", hayAccesoTotal(tmp.path + "/recordatorios.json") && !hayAccesoTotal(tmp.path + "/nada"))
    let d = tmp.appendingPathComponent("datos"), l2 = d.appendingPathComponent("Listas"), cu = d.appendingPathComponent("Cuarentena"), fm = FileManager.default
    for x in [d, l2, cu] { try? fm.createDirectory(at: x, withIntermediateDirectories: true); chmod(x.path, 0o755); fm.createFile(atPath: x.path + "/a", contents: Data()); chmod(x.path + "/a", 0o755) }
    symlink(cu.path + "/a", d.path + "/enlace")
    apretarPermisos(d)
    func modo(_ r: String) -> mode_t { var s = stat(); lstat(r, &s); return s.st_mode & 0o777 }
    ver("seguridad: datos solo para tu usuario, sin tocar la cuarentena ni seguir enlaces", modo(d.path) == 0o700 && modo(d.path + "/a") == 0o600 && modo(l2.path + "/a") == 0o600 && modo(cu.path + "/a") == 0o755)
}
