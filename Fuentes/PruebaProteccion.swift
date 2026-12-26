import CryptoKit
import Foundation

/// Prueba la protección con reglas, listas y archivos inofensivos hechos aquí. No descarga nada.
func probarProteccion(_ ver: (String, Bool) -> Void) {
    let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString)
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    func archivo(_ n: String, _ d: Data) -> String { let u = tmp.appendingPathComponent(n); try? d.write(to: u); return u.path }

    // MARK: Motor de reglas
    func casa(_ regla: String, _ d: Data) -> Bool? {
        guard let j = try? leerReglas(Data(regla.utf8), fuente: "p"), j.descartadas.isEmpty else { return nil }
        return !Buscador([j]).buscar(d).isEmpty
    }
    func t(_ s: String) -> Data { Data(s.utf8) }
    func r(_ textos: String, _ cond: String) -> String { "rule x { strings: \(textos) condition: \(cond) }" }
    let a = r("$a = \"PRUEBA-inofensiva\"", "$a")
    ver("reglas: texto que está y que no está", casa(a, t("xx PRUEBA-inofensiva yy")) == true && casa(a, t("xx prueba-inofensiva yy")) == false && casa(a, t("PRUEBA-inofensiv")) == false)
    ver("reglas: al principio y al final del archivo", casa(a, t("PRUEBA-inofensiva")) == true && casa(r("$a = \"fin\"", "$a"), t("....fin")) == true)
    let ancho = Data("Hola1".utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })
    ver("reglas: wide, ascii y nocase", casa(r("$a = \"Hola1\" wide", "$a"), ancho) == true && casa(r("$a = \"Hola1\" wide", "$a"), t("Hola1")) == false && casa(r("$a = \"hOLA1\" ascii wide nocase", "$a"), t("HoLa1")) == true
        && casa(r("$a = \"hola1\" ascii wide nocase", "$a"), ancho) == true && casa(r("$a = \"a@b\" nocase", "$a"), t("A`B")) == false)
    ver("reglas: fullword", casa(r("$a = \"clave\" fullword", "$a"), t("la clave.")) == true && casa(r("$a = \"clave\" fullword", "$a"), t("laclave ")) == false && casa(r("$a = \"clave\" fullword", "$a"), t("clave9")) == false)
    let hx = "$a = { 01 0? ?3 [2-4] ( AA BB | CC ) EF }"
    ver("reglas: bytes con comodines, saltos y alternativas", casa(r(hx, "$a"), Data([0, 1, 5, 0x73, 9, 9, 9, 0xCC, 0xEF])) == true && casa(r(hx, "$a"), Data([1, 5, 0x73, 9, 9, 0xAA, 0xBB, 0xEF])) == true
        && casa(r(hx, "$a"), Data([1, 5, 0x73, 9, 0xCC, 0xEF])) == false && casa(r(hx, "$a"), Data([1, 0x15, 0x73, 9, 9, 0xCC, 0xEF])) == false)
    ver("reglas: bytes sin cuatro seguidos", casa(r("$a = { A? ?? ?? 91 0? ?? ?? F9 }", "$a"), Data([0, 0, 0xA7, 1, 2, 0x91, 0x03, 4, 5, 0xF9])) == true && casa(r("$a = { A? ?? ?? 91 0? ?? ?? F9 }", "$a"), Data([0xA7, 1, 2, 0x91, 0x13, 4, 5, 0xF9])) == false)
    let tres = "$a1 = \"uno1\" $a2 = \"dos2\" $b = \"tres3\""
    ver("reglas: N of, all, any, conjuntos, and, or y paréntesis", casa(r(tres, "2 of them"), t("uno1 tres3")) == true && casa(r(tres, "2 of them"), t("uno1")) == false && casa(r(tres, "all of ($a*) or $b"), t("uno1")) == false
        && casa(r(tres, "all of ($a*) and not $b"), t("uno1dos2")) == true && casa(r(tres, "any of ($a*) and ($b or $a2)"), t("uno1")) == false && casa(r(tres, "1 of ($a2, $b)"), t("tres3")) == true)
    ver("reglas: cuentas, tamaño, posición y cabecera", casa(r("$a = \"zz9z\"", "#a > 1 and filesize < 1KB"), t("zz9z zz9z")) == true && casa(r("$a = \"zz9z\"", "#a > 1"), t("zz9z")) == false
        && casa(r("$a = \"zz9z\"", "$a at 2"), t("..zz9z")) == true && casa(r("$a = \"zz9z\"", "$a at 1"), t("..zz9z")) == false && casa("rule x { condition: uint32(0) == 0x04030201 }", Data([1, 2, 3, 4])) == true
        && casa("rule x { condition: not uint32(9) == 1 }", Data([1, 2, 3, 4])) == false)
    ver("reglas: huella dentro de la regla", casa("import \"hash\" rule x { condition: hash.sha256(0, filesize) == \"\(SHA256.hash(data: t("abc")).hexa)\" }", t("abc")) == true)
    let raras = "rule uno { strings: $a = /ab+c/ condition: $a } rule dos { strings: $a = \"si/no}\" condition: $a } rule tres { strings: $a = \"x1y2\" xor condition: $a } rule cuatro { strings: $a = \"q\" condition: for any i in (1..3) : ( @a[i] < 9 ) } rule cinco { condition: uno } rule seis { condition: pe.is_dll() }"
    let jr = try? leerReglas(t(raras), fuente: "p")
    ver("reglas: lo que no se entiende se descarta entero y se cuenta", jr?.reglas.map(\.nombre) == ["dos"] && jr?.descartadas.map(\.nombre) == ["uno", "tres", "cuatro", "cinco", "seis"])
    ver("reglas: un archivo dañado se rechaza", (try? leerReglas(t("<html>error</html>"), fuente: "p")) == nil && (try? leerReglas(t("rule x { strings: $a = \"abc"), fuente: "p")) == nil)

    // MARK: Listas
    func drop(_ n: Int, _ dice: Int) -> Data { t((0..<n).map { "{\"cidr\":\"203.0.\($0).0/24\",\"sblid\":\"S\"}" }.joined(separator: "\n") + "\n{\"type\":\"metadata\",\"records\":\(dice)}\n") }
    ver("listas: Spamhaus completa, incompleta y dañada", (try? interpretarDrop(drop(30, 30)))?.count == 30 && (try? interpretarDrop(drop(29, 30))) == nil && (try? interpretarDrop(t("<html>"))) == nil && (try? interpretarDrop(t("{\"cidr\":\"0.0.0.0/1\"}\n{\"type\":\"metadata\",\"records\":1}"), minimo: 1)) == nil)
    func en(_ red: String, _ ip: String) -> Bool { Red(red)!.contiene(IP(ip)!) }
    ver("listas: rangos de direcciones", en("192.0.2.0/24", "192.0.2.255") && !en("192.0.2.0/24", "192.0.3.0") && en("198.51.100.7/32", "198.51.100.7") && en("2001:db8::/33", "2001:db8:7fff::1") && !en("2001:db8::/33", "2001:db8:8000::1")
        && en("192.0.2.0/24", "::ffff:192.0.2.9") && !en("2001:db8::/33", "192.0.2.1") && Red("192.0.2.0/33") == nil && Red("hola") == nil)
    let tf = interpretarThreatFox(t("# \"first_seen\",\"ioc\"\n\"2026-01-01\", \"1\", \"203.0.113.5:4444\", \"ip:port\", \"x\"\n\"2026-01-01\", \"2\", \"malo.example\", \"domain\", \"x\"\n"))
    ver("listas: ThreatFox, solo direcciones con puerto", tf == ["203.0.113.5:4444"])
    var rep = Reputacion(); rep.pares = tf; rep.redes = [Red("192.0.2.0/24")!]
    ver("listas: dirección que está y que no está", rep.mirar("203.0.113.5", 4444)?.lista == .threatfox && rep.mirar("203.0.113.5", 443) == nil && rep.mirar("192.0.2.9", 443)?.lista == .spamhaus && rep.mirar("198.51.100.1", 443) == nil)

    let malo = t("archivo inofensivo de prueba"), h = SHA256.hash(data: malo).hexa
    var lh = LectorHuellas()
    for trozo in ["# \(String(repeating: "a", count: 64))\n\"2026\",\"\(h.prefix(20))", "\(h.dropFirst(20))\",\"\(String(repeating: "b", count: 40))\"\n", String(repeating: "c", count: 64)] { lh.leer(t(trozo)) }
    lh.cerrar()
    let bin = tmp.appendingPathComponent("h.bin")
    try? TablaHuellas.guardar(lh.huellas.union((0..<500).compactMap { Huella256(hexa: Array(SHA256.hash(data: t("\($0)")).hexa.utf8)) }), en: bin)
    ver("listas: huella conocida y desconocida", lh.huellas.count == 2 && TablaHuellas(bin)?.cantidad == 502 && TablaHuellas(bin)?.contiene(h) == true && TablaHuellas(bin)?.contiene(SHA256.hash(data: t("7")).hexa) == true && TablaHuellas(bin)?.contiene(SHA256.hash(data: t("otro")).hexa) == false)

    // Una descarga mala no pisa la última buena, y la clave no aparece en ningún mensaje ni archivo.
    let clave = "CLAVE-de-prueba-0123456789"
    var pedidas: [String] = [], respuesta = drop(40, 40)
    let dir = tmp.appendingPathComponent("Listas")
    let ls = Listas(carpeta: dir) { u, _, c in
        pedidas.append(u)
        if u.contains("{clave}") { _ = c; throw Fallo(Descargador.explicar(403)) }
        let x = fm.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString); try respuesta.write(to: x); return x
    }
    let buena = (try? ls.actualizar(.spamhaus, clave: ""))?.0
    respuesta = t("<html>mantenimiento</html>")
    let mala = (try? ls.actualizar(.spamhaus, clave: ""))
    ver("listas: si llega dañada se conserva la anterior", buena == 80 && mala == nil && Reputacion(ls).redes.count == 80 && pedidas.allSatisfy { $0.hasPrefix("https://") })
    func fallo(_ l: Lista, _ c: String) -> String { do { _ = try ls.actualizar(l, clave: c); return "" } catch { return error.localizedDescription } }
    ver("clave: sin ella lo dice y no pide nada", fallo(.bazaar, "") == "Falta la clave" && fallo(.threatfox, "") == "Falta la clave")
    let mensajes = fallo(.bazaar, clave) + fallo(.threatfox, clave)
    let real = { () -> String in do { _ = try Descargador.bajar("https://127.0.0.1:9/{clave}/x", tope: 10, clave: clave); return "" } catch { return error.localizedDescription } }()
    let lla = Llavero(servicio: "local.monitor-seguridad.prueba." + UUID().uuidString), g = Guardia(carpeta: tmp.appendingPathComponent("g"), conRed: false, listas: ls, llavero: lla)
    try? fm.createDirectory(at: tmp.appendingPathComponent("g"), withIntermediateDirectories: true)
    g.arrancar()
    let puesta = g.ponerClave(clave), leida = lla.leer() == clave
    var aj = AjustesGuardia(); aj.reglasMac = false; aj.reglasElastic = false
    g.ajustar(aj)
    let enDisco = ((try? fm.subpathsOfDirectory(atPath: tmp.path)) ?? []).contains { (try? String(contentsOfFile: tmp.path + "/" + $0, encoding: .isoLatin1))?.contains(clave) == true }
    let quitada = g.ponerClave("") && !lla.hay
    ver("clave: solo en el Llavero; nunca en mensajes ni archivos", puesta && leida && quitada && !enDisco && !mensajes.isEmpty && !real.isEmpty && !(mensajes + real).contains(clave))
    ver("clave: se rechaza si no tiene forma de clave", !Llavero.valida("a/../b?x=1#aaaaaaaaaaaa") && !Llavero.valida("corta") && Llavero.valida(clave))

    // MARK: Análisis
    let regla = try! leerReglas(t(a), fuente: "Prueba"), b = Buscador([regla])
    let f1 = archivo("malo.bin", t("...PRUEBA-inofensiva...")), f2 = archivo("bueno.bin", t("nada que ver"))
    symlink(f1, tmp.path + "/enlace")
    let x1 = analizarArchivo(f1, b, version: "1", conHuella: true), x2 = analizarArchivo(f2, b, version: "1", conHuella: false)
    ver("análisis: archivo que casa, que no, enlace y vacío", x1?.reglas == ["Prueba: x"] && x1?.huella == SHA256.hash(data: t("...PRUEBA-inofensiva...")).hexa && x2?.reglas == [] && analizarArchivo(tmp.path + "/enlace", b, version: "1", conHuella: false) == nil
        && analizarArchivo(archivo("vacio", Data()), b, version: "1", conHuella: false) == nil)
    var est = Estado()
    est.guardia.coincidencias = [Coincidencia(ruta: f1, sello: x1?.sello ?? "", motivos: x1?.reglas ?? [])]
    let ha = analizar(est).first { $0.id.hasPrefix("malware:") }
    let ofrece = ha.map { entradasDeAsunto($0.clave, est).contains { if case .pedir(let p)? = $0.gesto, case .cuarentena? = p.orden { return true }; return false } } ?? false
    ver("análisis: sale en rojo, ofrece cuarentena y no mueve nada", ha?.nivel == .alta && ofrece && fm.fileExists(atPath: f1))
    if case .success(let o) = objetivoDeCuarentena(f1, leerFirma(f1)) {
        let al = Almacen(carpeta: tmp.appendingPathComponent("almacen")), q = ponerEnCuarentena(o, forzar: false, almacen: al), fuera = !fm.fileExists(atPath: f1)
        let v = q.retirado.map { restaurar($0, almacen: al) }
        ver("cuarentena: un archivo suelto va y vuelve", q.ok && fuera && v?.ok == true && (try? Data(contentsOf: URL(fileURLWithPath: f1))) == t("...PRUEBA-inofensiva..."))
    } else { ver("cuarentena: un archivo suelto va y vuelve", false) }

    // MARK: Comportamiento
    ver("comportamiento: una o dos señales no alertan", juzgar([.descargado]) == nil && juzgar([.sinAutor, .lanza]) == nil && juzgar([.sinAutor, .lanza, .conecta]) == nil && juzgar([.descargado, .conecta]) == nil && juzgar([.enLista]) == nil)
    ver("comportamiento: las combinaciones sí", juzgar([.descargado, .arranque, .conecta]) == .media && juzgar([.descargado, .arranque, .conecta, .sinAutor]) == .alta && juzgar([.temporal, .sinAutor, .conecta]) == .alta && juzgar([.sinAutor, .lanza, .descargado]) == .alta && juzgar([.enLista, .sinAutor]) == .alta)
    let ahora = Date(), us = UInt64((ahora.timeIntervalSince1970 - 60) * 1_000_000)
    func pr(_ pid: Int, _ pp: Int, _ ru: String, _ fi: TipoFirma) -> Proceso { Proceso(pid: pid, ppid: pp, usuario: "ana", cpu: 0, mb: 1, tiempo: "1", ruta: ru, inicio: us + UInt64(pid), uid: getuid(), firma: Firma(tipo: fi)) }
    var ec = Estado()
    ec.procesos = [pr(10, 1, "/Applications/Terminal.app/Contents/MacOS/Terminal", .apple), pr(20, 10, "/private/tmp/raro", .local), pr(21, 20, "/usr/bin/curl", .apple), pr(30, 1, "/Applications/Buena.app/Contents/MacOS/Buena", .desarrollador)]
    ec.conexiones = [Conexion(id: "c", programa: "raro", ruta: "/private/tmp/raro", entrante: false, ip: "203.0.113.5", puerto: 4444, servicio: "", alcance: .internet, proto: "TCP", estado: "", pid: 20)]
    ec.inicio = [ItemInicio(archivo: "/i.plist", tipo: "", etiqueta: "com.raro", programa: "/private/tmp/raro", orden: "/private/tmp/raro", interprete: false)]
    ec.guardia.malas = ["c": "ThreatFox"]
    let hechos: (String) -> HechosArchivo = { $0 == "/private/tmp/raro" ? HechosArchivo(descarga: ahora.addingTimeInterval(-7200), creado: ahora.addingTimeInterval(-3600)) : $0 == "/i.plist" ? HechosArchivo(creado: ahora.addingTimeInterval(-1800)) : HechosArchivo(creado: ahora.addingTimeInterval(-9e7)) }
    ver("comportamiento: se reconocen las señales", señalesDe(ec.procesos[1], ec, ahora: ahora, hechos: hechos) == Set(Señal.allCases) && señalesDe(ec.procesos[3], ec, ahora: ahora, hechos: hechos).isEmpty)
    let accion = RegistroAccion(accion: "Pausar", objeto: "raro", ruta: "/private/tmp/raro", resultado: "raro está en pausa.", ok: true)
    let li = reconstruir(ec.procesos[1], ec, destinos: [Destino(programa: "raro", ip: "203.0.113.5", puerto: 4444, entrante: false, primera: ahora, ultima: ahora)], acciones: [accion], hechos: hechos, abiertos: { _ in ["/x/abierto.txt"] }, cercanos: { [("/x/cerca", $0)] })
    let te = li.map(\.texto).joined(separator: "\n")
    ver("línea de tiempo: orden, quién lo abrió, inicio, conexión, archivos y tus acciones", li.map(\.fecha) == li.map(\.fecha).sorted() && te.contains("Lo abrió Terminal") && te.contains("raro abrió curl") && te.contains("inicio automático: com.raro") && te.contains("Primera conexión con 203.0.113.5:4444")
        && te.contains("Tiene abierto /x/abierto.txt") && te.contains("Tú: pausar") && li.filter(\.posible).map(\.texto) == ["Cambió /x/cerca"] && li.contains { $0.tipo == .lista })
    ver("línea de tiempo: no repite ni pierde lo anterior", sumar(li, li).count == li.count && sumar([Suceso(fecha: .distantPast, tipo: .accion, texto: "antiguo")], li).first?.texto == "antiguo")

    // MARK: Señuelos
    let casa = tmp.appendingPathComponent("casa").path
    for c in ["Documents", "Desktop", "Pictures"] { try? fm.createDirectory(atPath: casa + "/" + c, withIntermediateDirectories: true) }
    let plan = Señuelos.planeados(casa)
    try? Data("mío".utf8).write(to: URL(fileURLWithPath: plan[0]))
    let (ss, fallos) = Señuelos.crear(plan)
    ver("señuelos: se crean con nombre claro y no pisan nada", ss.count == 2 && fallos.count == 1 && (try? String(contentsOfFile: plan[0], encoding: .utf8)) == "mío" && ss.allSatisfy { $0.ruta.contains("Señuelo de Argos") && Señuelos.mirar($0) == .bien })
    let deAntes = tmp.appendingPathComponent("Señuelo del Monitor de Seguridad (no tocar).txt").path
    try? Data(Señuelos.textoViejo.utf8).write(to: URL(fileURLWithPath: deAntes))
    ver("señuelos: los puestos antes de llamarse Argos siguen valiendo", Señuelos.mirar(Señuelo(ruta: deAntes, inodo: 0, huella: SHA256.hash(data: Data(Señuelos.textoViejo.utf8)).hexa)) == .bien)
    try? Data(String(repeating: "x", count: Señuelos.texto.utf8.count).utf8).write(to: URL(fileURLWithPath: ss[0].ruta))
    try? fm.moveItem(atPath: ss[1].ruta, toPath: ss[1].ruta + ".cifrado")
    ver("señuelos: detecta un cambio del mismo tamaño y un cambio de nombre", Señuelos.mirar(ss[0]) == .cambiado && Señuelos.mirar(ss[1]) == .falta)
    try? fm.moveItem(atPath: ss[1].ruta + ".cifrado", toPath: ss[1].ruta)
    let quedan = Señuelos.quitar(ss)
    ver("señuelos: al quitar solo borra los intactos", quedan.map(\.ruta) == [ss[0].ruta] && !fm.fileExists(atPath: ss[1].ruta) && fm.fileExists(atPath: ss[0].ruta) && fm.fileExists(atPath: plan[0]))
    try? fm.removeItem(atPath: ss[0].ruta)
    let gs = Guardia(carpeta: tmp.appendingPathComponent("g2"), conRed: false, llavero: lla)
    try? fm.createDirectory(at: tmp.appendingPathComponent("g2"), withIntermediateDirectories: true)
    gs.arrancar()
    let creados = gs.ponerSeñuelos(true, rutas: [ss[0].ruta])
    try? Data("cifrado".utf8).write(to: URL(fileURLWithPath: ss[0].ruta))
    gs.ver(ec, Memoria())
    var espera = 0
    while gs.foto().incidentes.first(where: { $0.clave.hasPrefix("senuelo|") }) == nil, espera < 60 { usleep(100_000); espera += 1 }
    ec.guardia = gs.foto()
    let hs = hallazgosDeGuardia(ec).first { $0.clave.hasPrefix("incidente|senuelo|") }, inc = ec.guardia.incidentes.first { $0.clave.hasPrefix("senuelo|") }
    ver("señuelos: avisa y propone programas solo como posibles", creados.ok && hs?.nivel == .alta && inc?.sucesos.filter { $0.tipo == .programa }.allSatisfy(\.posible) == true && inc?.sospechosos.contains(20) == true && inc?.sospechosos.contains(10) == false)
    // Con el Mac cargado, la otra puede tardar en escribir: se le da tiempo antes de reabrir.
    var otra = Guardia(carpeta: tmp.appendingPathComponent("g2"), conRed: false, llavero: lla)
    otra.arrancar()
    for _ in 0..<100 where otra.foto().incidentes.count != gs.foto().incidentes.count { usleep(100_000); otra = Guardia(carpeta: tmp.appendingPathComponent("g2"), conRed: false, llavero: lla); otra.arrancar() }
    ver("protección: se conserva al reabrir y solo la lee tu usuario", otra.foto().señuelos.first?.como == .cambiado && otra.foto().incidentes.count == gs.foto().incidentes.count && (datosDeArchivo(tmp.path + "/g2/proteccion.json")?.st_mode ?? 0) & 0o777 == 0o600)
    ver("protección: lo que pide permiso o crea archivos viene apagado", !AjustesGuardia().descargas && Guardia(carpeta: tmp, conRed: false).foto().señuelos.isEmpty)
}

/// Descarga las listas a una carpeta temporal y analiza programas de confianza para ver si hay falsas alarmas. Solo cantidades. Uso: monitor --proteccion
func informeProteccion() {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString), ls = Listas(carpeta: tmp)
    defer { try? FileManager.default.removeItem(at: tmp) }
    for l in [Lista.elastic, .spamhaus] { do { let r = try ls.actualizar(l, clave: ""); print("\(l.nombre): \(r.0) entradas, \(r.1) descartadas") } catch { print("\(l.nombre): \(error.localizedDescription)") } }
    var js: [JuegoLeido] = [(try? leerReglas((try? Data(contentsOf: ls.archivo("elastic.yar"))) ?? Data(), fuente: "Elastic")) ?? JuegoLeido()]
    for n in ["XProtect.yara", "XPScripts.yr"] { if let d = try? Data(contentsOf: URL(fileURLWithPath: "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources/" + n)), let j = try? leerReglas(d, fuente: "macOS") { js.append(j) } }
    let b = Buscador(js)
    print("reglas en uso: \(b.visibles), descartadas: \(b.descartadas.count) \(Dictionary(grouping: b.descartadas, by: \.motivo).mapValues(\.count))")
    func pasar(_ t: String, _ rs: [String]) {
        var n = 0, c: [String: Int] = [:], mb = 0.0
        let i = Date()
        for r in rs { guard let x = analizarArchivo(r, b, version: "", conHuella: false) else { continue }; n += 1; mb += Double(datosDeArchivo(r)?.st_size ?? 0) / 1e6; for k in x.reglas { c[k, default: 0] += 1 } }
        print(String(format: "%@: %d archivos, %.0f MB, %.1f s, coincidencias: %d %@", t, n, mb, Date().timeIntervalSince(i), c.values.reduce(0, +), c.isEmpty ? "" : "\(c)"))
    }
    func binarios(_ c: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: c)) ?? []).flatMap { a in let m = c + "/" + a + "/Contents/MacOS"; return ((try? FileManager.default.contentsOfDirectory(atPath: m)) ?? []).map { m + "/" + $0 } } }
    pasar("apps de macOS", binarios("/System/Applications") + binarios("/System/Applications/Utilities"))
    pasar("herramientas de macOS", ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].flatMap { c in ((try? FileManager.default.contentsOfDirectory(atPath: c)) ?? []).map { c + "/" + $0 } })
    pasar("apps instaladas", binarios("/Applications"))
    if let p = try? leerProcesos() { pasar("programas en marcha", Array(Set(p.map(\.ruta).filter { $0.hasPrefix("/") && !enCarpetaProtegida($0) })).sorted()) }
    pasar("inicio automático", Array(Set(leerInicio().map(\.programa).filter { $0.hasPrefix("/") && !enCarpetaProtegida($0) })))
    if let (c, _, _) = try? leerRed((try? leerProcesos()) ?? []) { let r = Reputacion(ls); print("conexiones a internet: \(c.filter { $0.alcance == .internet }.count), en listas: \(c.filter { $0.alcance == .internet && r.mirar($0.ip, $0.puerto) != nil }.count)") }
}
