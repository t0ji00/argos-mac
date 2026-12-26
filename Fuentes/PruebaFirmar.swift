import Foundation

/// Apps, programas y scripts inventados en una carpeta temporal. El «administrador» simulado ejecuta el mismo guion como usuario normal,
/// en una carpeta de prueba y con una firma sin certificado: no aparece ningún aviso ni se toca el llavero.
func probarFirmar(_ ver: (String, Bool) -> Void, _ sucia: URL) {
    let fm = FileManager.default
    try? fm.createDirectory(at: sucia, withIntermediateDirectories: true)
    let t = String(cString: realpath(sucia.path, nil)!)
    func sh(_ r: String, _ a: [String]) -> Bool { ejecutar(r, a, limite: 60).codigo == 0 }
    func plist(_ d: [String: Any], _ r: String) { try? PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: URL(fileURLWithPath: r)) }
    func escribir(_ s: String, _ r: String) { try? s.write(toFile: r, atomically: true, encoding: .utf8) }
    /// Un programa mínimo, con firma sin certificado.
    func programa(_ r: String, id: String, permisos: String? = nil) {
        try? fm.removeItem(atPath: r); try? fm.copyItem(atPath: "/usr/bin/true", toPath: r); chmod(r, 0o755)
        _ = sh("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", id] + (permisos.map { ["--entitlements", $0] } ?? []) + [r])
    }
    let derechos = t + "/derechos.plist"; plist(["com.apple.security.device.audio-input": true], derechos)
    func app(_ n: String, id: String) -> String {
        let a = t + "/" + n + ".app"
        for d in ["/Contents/MacOS", "/Contents/Resources", "/Contents/Helpers", "/Contents/Frameworks/Pieza.framework/Versions/A/Resources"] { try? fm.createDirectory(atPath: a + d, withIntermediateDirectories: true) }
        plist(["CFBundleIdentifier": id, "CFBundleExecutable": "principal", "CFBundlePackageType": "APPL"], a + "/Contents/Info.plist")
        let p = a + "/Contents/Frameworks/Pieza.framework"
        plist(["CFBundleIdentifier": id + ".pieza", "CFBundleExecutable": "Pieza"], p + "/Versions/A/Resources/Info.plist")
        programa(p + "/Versions/A/Pieza", id: id + ".pieza")
        for (e, d) in [("Versions/Current", "A"), ("Pieza", "Versions/Current/Pieza"), ("Resources", "Versions/Current/Resources")] { try? fm.createSymbolicLink(atPath: p + "/" + e, withDestinationPath: d) }
        programa(a + "/Contents/Helpers/ayudante", id: id + ".ayudante")
        programa(a + "/Contents/MacOS/principal", id: id, permisos: derechos)
        escribir("hola", a + "/Contents/Resources/texto.txt")
        _ = sh("/usr/bin/codesign", ["--force", "--sign", "-", p]); _ = sh("/usr/bin/codesign", ["--force", "--sign", "-", "--entitlements", derechos, a])
        return a
    }
    var pedidas: [(String, String)] = [], modo = "bien", antes: (() -> Void)?
    let z = ZonaAdmin(base: t + "/zona", uid: getuid(), sinCertificado: true)
    let admin: AdminFw = { o, motivo in
        pedidas.append((o, motivo)); antes?(); antes = nil
        if modo == "cancelar" { return (1, "0:98: execution error: User canceled. (-128)") }
        return ejecutar("/bin/sh", ["-c", modo == "falla" ? o.replacingOccurrences(of: "/usr/bin/codesign --force", with: "/usr/bin/false --force") : o], limite: 120)
    }
    let datos = URL(fileURLWithPath: t + "/datos"); try? fm.createDirectory(at: datos, withIntermediateDirectories: true)
    let f = Firmador(carpeta: datos, zona: z, admin: admin)
    var cx = ContextoFirma(); cx.propia = t + "/Monitor.app"; cx.datos = datos.path
    let estricto = cx
    cx.clasificar = { r, f in clasificarPrograma(r.hasPrefix(t) ? "/Applications" + r.dropFirst(t.count) : r, f) }  // la carpeta temporal sale siempre en rojo
    f.fijar(cx)
    func ficha(_ r: String) -> FichaFirma? { if case .success(let x) = f.revisar(r) { return x }; return nil }
    func motivo(_ r: String, _ c: ContextoFirma? = nil) -> String { if case .failure(let e) = revisarParaFirmar(r, c ?? cx) { return e.mensaje }; return "" }
    func restos() -> [String] { z.lista("privado/trabajo") + z.lista("privado/copias") + z.lista("registro") + z.lista("salida").filter { !z.lista("salida/" + $0).isEmpty } }

    let raro = t + "/raro"; programa(raro, id: "local.prueba.raro")
    ver("firmar: nada en rojo", enCarpetaRara(raro) && motivo(raro, estricto).hasPrefix("Está en rojo"))

    let a = app("Ejemplo", id: "local.prueba.ejemplo")
    guard let fa = ficha(a) else { ver("firmar: una app propia se puede firmar (\(motivo(a)))", false); return }
    ver("firmar: muestra identificador, permisos y componentes de dentro hacia fuera", fa.id == "local.prueba.ejemplo" && fa.permisos == ["com.apple.security.device.audio-input"] && fa.componentes == ["/Contents/Frameworks/Pieza.framework", "/Contents/Helpers/ayudante", ""].sorted { ($0.isEmpty ? 1 : 0, $0) < ($1.isEmpty ? 1 : 0, $1) } || Set(fa.componentes) == ["/Contents/Frameworks/Pieza.framework", "/Contents/Helpers/ayudante", ""] && fa.componentes.last == "")
    ver("firmar: elegir algo de dentro firma la app entera, y un enlace lleva al original", { _ = symlink(a, t + "/enlace"); return ficha(a + "/Contents/Helpers/ayudante")?.ruta == a && ficha(t + "/enlace")?.ruta == a }())

    // Rechazados
    escribir("#!/bin/sh\necho hola\n", t + "/guion.sh"); escribir("texto", t + "/nota.txt")
    ver("firmar: rechaza Apple, sistema, scripts, documentos y lo que no existe", motivo("/usr/bin/true").contains("macOS") && motivo("/System/Applications/Calculator.app").contains("macOS") && motivo(t + "/guion.sh").contains("sellarlo") && motivo(t + "/nota.txt").contains("no se firma") && motivo("/no/existe").contains("no está"))
    _ = app("Monitor", id: "x.y")
    let falsa = app("Falsa", id: "local.monitor-seguridad"), manzana = app("Manzana", id: "com.apple.prueba")
    ver("firmar: rechaza Argos y su identificador", motivo(t + "/Monitor.app").contains("Argos") && motivo(falsa).contains("identificador de Argos") && motivo(manzana).contains("identificador de Apple") && motivo(datos.path + "/x") != "")
    let deOtro = ["/Applications/Google Chrome.app", "/Applications/Claude.app", "/Applications/Visual Studio Code.app"].first { leerFirma($0).tipo == .desarrollador }
    if let deOtro {
        ver("firmar: rechaza la app de otro desarrollador", !motivo(deOtro).isEmpty)
        var c2 = cx; c2.otras = { $0 == "local.prueba.ejemplo" ? [deOtro] : [] }
        ver("firmar: rechaza el identificador de otra app", motivo(a, c2).contains("mismo identificador"))
    }
    var c3 = cx; c3.rojo = { $0 == a ? "coincide con malware conocido." : nil }
    ver("firmar: rechaza lo que coincide con malware", motivo(a, c3).contains("malware"))
    let roto = t + "/roto"; programa(roto, id: "local.prueba.roto")
    if let h = FileHandle(forUpdatingAtPath: roto) { try? h.seek(toOffset: 16600); try? h.write(contentsOf: Data(repeating: 7, count: 64)); try? h.close() }
    ver("firmar: un programa con la firma rota no se firma encima", leerFirmaDirecta(roto).tipo != .invalida || motivo(roto).contains("rota") || motivo(roto).contains("rojo"))
    let fuera = app("Fuera", id: "local.prueba.fuera"); try? fm.createSymbolicLink(atPath: fuera + "/Contents/Resources/x", withDestinationPath: "/etc/hosts")
    ver("firmar: rechaza enlaces a archivos de fuera", motivo(fuera).contains("enlace"))

    // Sin autorización no hay firma
    modo = "cancelar"
    let c = f.firmar(fa)
    ver("firmar: cancelar no cambia nada ni es un error, y se puede anotar", c.r.ok && c.id == nil && c.r.texto.contains("Cancelaste") && huellaDeContenido(a) == fa.huella && restos().isEmpty && f.firmadas.isEmpty && pedidas.count == 1)
    modo = "falla"
    let x1 = f.firmar(fa)
    ver("firmar: si falla a medias, el original queda igual y no quedan restos", !x1.r.ok && huellaDeContenido(a) == fa.huella && restos().isEmpty && (try? fm.contentsOfDirectory(atPath: datos.path + "/Firmar"))?.isEmpty != false)
    modo = "bien"
    // Cambia la copia que se entrega, justo cuando ya se ha aprobado.
    antes = { if let d = try? fm.contentsOfDirectory(atPath: datos.path + "/Firmar").first { escribir("malo", datos.path + "/Firmar/\(d)/Ejemplo.app/Contents/Resources/texto.txt") } }
    let x2 = f.firmar(fa)
    ver("firmar: si la copia no es la aprobada, no se firma", !x2.r.ok && x2.r.texto.contains("cambió después") && restos().isEmpty && huellaDeContenido(a) == fa.huella)
    antes = { escribir("cambiado", a + "/Contents/Resources/texto.txt") }
    let x3 = f.firmar(fa)
    ver("firmar: si el original cambia mientras tanto, no se sustituye", !x3.r.ok && (try? String(contentsOfFile: a + "/Contents/Resources/texto.txt", encoding: .utf8)) == "cambiado" && f.firmadas.isEmpty)
    ver("firmar: lo que cambió desde que se mostró no se firma", { let n = pedidas.count; return !f.firmar(fa).r.ok && pedidas.count == n }())
    escribir("hola", a + "/Contents/Resources/texto.txt")

    // Bien
    guard let fb = ficha(a) else { ver("firmar: se puede volver a mirar", false); return }
    let modoAntes = datosDeArchivo(a + "/Contents/MacOS/principal")?.st_mode, viejo = infoDeCodigo(a)?.cdhash, n0 = pedidas.count, r = f.firmar(fb)
    let i = infoDeCodigo(a)
    ver("firmar: firma, verifica y sustituye con un solo permiso (\(r.r.texto.prefix(90)))", r.r.ok && r.id != nil && pedidas.count == n0 + 1 && pedidas.last!.1.contains("Ejemplo.app") && sh("/usr/bin/codesign", ["--verify", "--strict", "--deep", a]))
    ver("firmar: conserva identificador, permisos especiales y modo", i?.id == fb.id && i?.permisos.keys.sorted() == fb.permisos && datosDeArchivo(a + "/Contents/MacOS/principal")?.st_mode == modoAntes && datosDeArchivo(a)?.st_uid == getuid())
    ver("firmar: queda anotada con su copia, y nada en las carpetas de paso", f.firmadas.map(\.ruta) == [a] && z.lista("privado/copias").count == 1 && z.lista("privado/trabajo").isEmpty && (datosDeArchivo(z.base + "/privado")?.st_mode ?? 0) & 0o777 == 0o700)
    f.vigilar(ya: true)
    ver("firmar: sin cambios no avisa", f.tomarAvisos().isEmpty)
    guard let reg = f.firmadas.first else { return }
    modo = "cancelar"; ver("deshacer: también exige permiso", f.deshacer(reg).texto.contains("Cancelaste") && f.firmadas == [reg]); modo = "bien"
    let d = f.deshacer(reg)
    ver("deshacer: vuelve exactamente lo de antes (\(d.texto.prefix(80)))", d.ok && huellaDeContenido(a) == fb.huella && infoDeCodigo(a)?.cdhash == viejo && f.firmadas.isEmpty)
    if let fc = ficha(a), f.firmar(fc).r.ok, let r2 = f.firmadas.first {
        programa(a + "/Contents/MacOS/principal", id: "local.prueba.ejemplo"); _ = sh("/usr/bin/codesign", ["--force", "--sign", "-", a])
        f.vigilar(ya: true)
        let av = f.tomarAvisos(); f.vigilar(ya: true)
        ver("firmar: avisa una vez si pierde la firma, y no deja deshacer encima de un cambio", av.count == 1 && av[0].nivel == .alta && f.tomarAvisos().isEmpty && !f.deshacer(r2).ok)
    } else { ver("firmar: se puede firmar otra vez tras deshacer", false) }

    // En uso
    let duerme = t + "/duerme"; try? fm.copyItem(atPath: "/bin/sleep", toPath: duerme); _ = sh("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", "local.prueba.duerme", duerme])
    let p = Process(); p.executableURL = URL(fileURLWithPath: duerme); p.arguments = ["30"]
    if (try? p.run()) != nil {
        usleep(200_000)
        let fd = ficha(duerme), n = pedidas.count
        ver("firmar: un programa abierto se para antes de pedir permiso", fd?.abierto.isEmpty == false && fd.map { !f.firmar($0).r.ok } == true && pedidas.count == n && p.isRunning)
        p.terminate(); p.waitUntilExit()
    }
    if let fd = ficha(duerme) { ver("firmar: un programa suelto", fd.abierto.isEmpty && f.firmar(fd).r.ok && sh("/usr/bin/codesign", ["--verify", "--strict", duerme])) } else { ver("firmar: un programa suelto (\(motivo(duerme)))", false) }

    // Valores maliciosos
    // Si algo del nombre se ejecutara, la orden moriría.
    let malo = t + "/it's $(kill -9 $$); `kill -9 $$` \"x\""; programa(malo, id: "local.prueba.malo")
    if let fm2 = ficha(malo) { let r = f.firmar(fm2); ver("firmar: un nombre con comillas y $(…) llega como texto", r.r.ok) } else { ver("firmar: nombre raro (\(motivo(malo)))", false) }
    let g = GuionesFirma(z: .real), h64 = String(repeating: "a", count: 64), h40 = String(repeating: "A", count: 40)
    func guion(_ n: String = "X.app", comp: [String] = [""], huella: String? = nil, cert: String? = nil) -> String? {
        g.firmar(entrada: "/e", ficha: FichaFirma(ruta: "/Applications/" + n, esApp: true, firma: Firma(tipo: .local), id: "x", permisos: [], huella: huella ?? h64, componentes: comp), registro: "{}", id: UUID(), huellaCert: cert ?? h40, uid: 501, gid: 20, olvidar: []) }
    ver("firmar: valores que no se admiten no llegan a la orden", guion() != nil && guion(comp: ["/../../otro", ""]) == nil && guion(comp: ["/a\nid", ""]) == nil && guion(huella: "a'; id") == nil && guion(cert: "-") == nil && guion("-x") == nil && guion(comp: ["/a"]) == nil)
    let habia = fm.fileExists(atPath: ZonaAdmin.real.base)
    let todos = [g.crear(), g.borrar(), guion() ?? "", g.devolver(UUID(), nombre: "X.app", huella: h64, nueva: UUID(), uid: 501, gid: 20) ?? "", g.sello(poner: (UUID(), "{\"a\":\"it's\"}"), quitar: [UUID()]) ?? ""]
    ver("firmar: las órdenes son válidas, exigen root y no usan firmas sin certificado", todos.allSatisfy { !$0.isEmpty && ejecutar("/bin/sh", ["-n", "-c", $0]).codigo == 0 && $0.contains("id -u)\" = 0 ]") && !$0.contains("--sign -") && !$0.contains("sudo") && !$0.contains("Keychains") && !$0.contains("add-trusted") && !$0.contains("list-keychains") })
    ver("firmar: sin ser administrador, la orden real no hace nada", todos.allSatisfy { let r = ejecutar("/bin/sh", ["-c", $0]); return r.codigo != 0 && r.salida.contains("Falta el permiso") } && fm.fileExists(atPath: ZonaAdmin.real.base) == habia)
    ver("firmar: sin certificado no se llega a pedir nada", { let n = pedidas.count, s = Firmador(carpeta: datos, zona: ZonaAdmin(base: t + "/otra", uid: getuid()), admin: admin); s.fijar(cx); guard let q = ficha(raro) ?? ficha(duerme) else { return true }; return !s.firmar(q).r.ok && pedidas.count == n }())
    // Lo escrito por otro no se cree.
    ver("firmar: un registro que no es del administrador no cuenta", { var otra = z; otra.uid = 0; return otra.leer("registro/" + (z.lista("registro").first ?? "")) == nil && z.lista("registro").first.map { z.leer("registro/" + $0) != nil } == true }())

    // Sellos
    guard case .success(let s) = prepararSello(t + "/guion.sh") else { ver("sellar: un script", false); return }
    ver("sellar: guarda la huella y no toca el archivo", f.sellar(s, en: nil).ok && f.sellos == [s] && f.comprobar(s, aunqueProtegida: false) == .intacto && (try? String(contentsOfFile: s.ruta, encoding: .utf8)) == "#!/bin/sh\necho hola\n")
    f.vigilar(ya: true); let limpio = f.tomarAvisos().isEmpty
    escribir("#!/bin/sh\necho adios\n", s.ruta); f.vigilar(ya: true)
    let av = f.tomarAvisos(); f.vigilar(ya: true)
    ver("sellar: si cambia, avisa una vez", limpio && f.comprobar(s, aunqueProtegida: false) == .cambiado && av.count == 1 && f.tomarAvisos().isEmpty)
    modo = "cancelar"
    if case .success(let n) = prepararSello(s.ruta) {
        ver("sellar: resellar y quitar exigen permiso", f.sellar(n, en: s.id).texto.contains("Cancelaste") && f.quitarSello(s).texto.contains("Cancelaste") && f.sellos == [s]); modo = "bien"
        ver("sellar: resellar sustituye al anterior, y se puede quitar", f.sellar(n, en: s.id).ok && f.sellos == [n] && f.quitarSello(n).ok && f.sellos.isEmpty)
    }
    ver("sellar: rechaza programas y lo que no es un script", { if case .success = prepararSello("/usr/bin/true") { return false }; if case .success = prepararSello(t + "/nota.txt") { return false }; return true }())
    // Una ruta protegida que no existe: si se intentara leer, saldría «No está» en vez de «Sin comprobar».
    let prot = Sello(ruta: NSHomeDirectory() + "/Documents/no-existe-\(UUID().uuidString).py", sha256: h64)
    ver("sellar: en segundo plano no se leen carpetas protegidas", f.comprobar(prot, aunqueProtegida: false) == .sinComprobar && leerFirma(prot.ruta) == firmaProtegida)
    ver("firmar: lo firmado por la persona es «conocido», y en una carpeta rara sigue en rojo", clasificarPrograma("/Applications/A.app/Contents/MacOS/A", Firma(tipo: .local, autor: firmadoPorTi)).clase == .conocido && clasificarPrograma("/private/tmp/x", Firma(tipo: .local, autor: firmadoPorTi)).clase == .sospechoso)
    let pf = peticionFirma(.firmar(fa), hayCertificado: true)
    ver("firmar: la confirmación enseña permisos y avisa de la contraseña", pf.exacta.contains("com.apple.security.device.audio-input") && pf.pasara.contains { $0.contains("administrador") } && pf.orden != nil)
}
