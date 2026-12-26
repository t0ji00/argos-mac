import Foundation

/// Todo con un ejecutor simulado: ninguna prueba cambia el cortafuegos ni hace aparecer el aviso de contraseña.
func probarCortafuegos(_ ver: (String, Bool) -> Void, _ tmp: URL) {
    func falla(_ r: ReglaPf) -> Bool { if case .failure = revisarRegla(r, EntornoRed()) { return true }; return false }
    func avisos(_ r: ReglaPf, _ e: EntornoRed = EntornoRed(router: ["192.168.1.1"], dns: ["203.0.113.53", "fe80::1"], locales: ["198.51.100.0/24"])) -> [String] { if case .success(let v) = revisarRegla(r, e) { return v.avisos }; return ["no válida"] }
    // Direcciones
    ver("cortafuegos: IPv4, IPv6 y rangos se limpian", RangoIP("203.0.113.77/24")?.texto == "203.0.113.0/24" && RangoIP("2001:DB8:0::1")?.texto == "2001:db8::1" && RangoIP("2001:db8:ffff::/33")?.texto == "2001:db8:8000::/33" && RangoIP(" 10.1.2.3 ")?.texto == "10.1.2.3")
    let malas = ["", "example.com", "203.0.113.5; rm -rf /", "203.0.113.5\npass all", "$(id)", "`id`", "1.2.3", "1.2.3.4/33", "1.2.3.4/-1", "1.2.3.4/", "1.2.3.4/2 4", "2001:db8::/129", "' or '", "1.2.3.4/٣", "any", "0x7f000001", "<tabla>"]
    ver("cortafuegos: lo que no es una dirección se rechaza", malas.allSatisfy { RangoIP($0) == nil && (falla(ReglaPf(direccion: $0)) || $0.isEmpty) && textoPf(ReglaPf(direccion: $0)).isEmpty })
    ver("cortafuegos: puertos", puertoPf("443") == "443" && puertoPf(" 8000-8010 ") == "8000:8010" && ["0", "65536", "80:80", "90:80", "-1", "80;", "80 443", "٤", "1:2:3", "999999", "80\n", ""].dropLast(2).allSatisfy { puertoPf($0) == nil })
    ver("cortafuegos: bloqueos peligrosos rechazados", [ReglaPf(), ReglaPf(direccion: "127.0.0.1"), ReglaPf(direccion: "127.5.0.0/16"), ReglaPf(direccion: "::1"), ReglaPf(direccion: "0.0.0.0/0"), ReglaPf(direccion: "::/0"), ReglaPf(direccion: "0.0.0.0"), ReglaPf(direccion: "128.0.0.0/1"), ReglaPf(direccion: "2000::/3"), ReglaPf(direccion: "126.0.0.0/7"), ReglaPf(direccion: "::ffff:127.0.0.1"), ReglaPf(puerto: "1:65535")].allSatisfy(falla))
    ver("cortafuegos: router, DNS y red local piden otra confirmación", avisos(ReglaPf(direccion: "192.168.1.0/24")).contains { $0.contains("router") } && avisos(ReglaPf(direccion: "203.0.113.0/24")).contains { $0.contains("DNS") } && avisos(ReglaPf(direccion: "198.51.100.9")).contains { $0.contains("red local") }
        && avisos(ReglaPf(direccion: "fe80::1%en0")).contains { $0.contains("DNS") } && avisos(ReglaPf(sentido: .sale, puerto: "443")).count == 1 && avisos(ReglaPf(direccion: "192.0.2.4")).isEmpty && avisos(ReglaPf(sentido: .entra, puerto: "8080")).isEmpty)
    // Reglas
    let id = UUID(uuidString: "ABCDEF01-0000-0000-0000-000000000000")!
    let r1 = ReglaPf(id: id, direccion: "203.0.113.5", puerto: "443"), r2 = ReglaPf(sentido: .entra, proto: .tcp, puerto: "8080"), r3 = ReglaPf(sentido: .sale, proto: .udp, direccion: "2001:db8::/32"), r4 = ReglaPf(direccion: "198.51.100.0/24")
    ver("cortafuegos: texto de las reglas", textoPf(r1) == ["block drop in quick on ! lo0 inet proto { tcp udp } from 203.0.113.5 to any port 443 label \"monitor-abcdef01\"", "block drop out quick on ! lo0 inet proto { tcp udp } from any to 203.0.113.5 port 443 label \"monitor-abcdef01\""]
        && textoPf(r2).count == 1 && textoPf(r2)[0].hasPrefix("block drop in quick on ! lo0 proto tcp from any to any port 8080") && textoPf(r3)[0].contains("out quick on ! lo0 inet6 proto udp from any to 2001:db8::/32 label"))
    // -n solo comprueba la sintaxis: no carga nada ni necesita contraseña.
    let todas = [r1, r2, r3, r4, ReglaPf(sentido: .ambos, proto: .tcp, puerto: "8000:8010")].flatMap(textoPf), fr = tmp.appendingPathComponent("reglas.pf")
    try? (todas.joined(separator: "\n") + "\n").write(to: fr, atomically: true, encoding: .utf8)
    let bien = ejecutar("/sbin/pfctl", ["-n", "-f", fr.path]).codigo
    try? "block drp in\n".write(to: fr, atomically: true, encoding: .utf8)
    ver("cortafuegos: macOS acepta la sintaxis de \(todas.count) reglas y rechaza una mala", bien == 0 && ejecutar("/sbin/pfctl", ["-n", "-f", fr.path]).codigo != 0)
    // Órdenes: nada de la persona llega como orden
    let rara = tmp.path + "/it's $(touch \(tmp.path)/hackeado); `id` \"x\".app"
    try? FileManager.default.createDirectory(atPath: rara, withIntermediateDirectories: true)
    var rr = ""; if case .success(let x) = rutaParaFw(rara) { rr = x }
    let eco = ejecutar("/bin/sh", ["-c", "/usr/bin/printf '%s' " + (citar(rr) ?? "MAL")]).salida
    ver("cortafuegos: una ruta con comillas y $(…) llega como texto", !rr.isEmpty && eco == rr && !FileManager.default.fileExists(atPath: tmp.path + "/hackeado") && citar("a\nb") == nil && citar("a\u{2028}b") == nil && citar("") == nil)
    func falloRuta(_ s: String) -> Bool { if case .failure = rutaParaFw(s) { return true }; return false }
    ver("cortafuegos: solo apps y programas que existen", falloRuta("/no/existe.app") && falloRuta("Safari") && falloRuta("/etc/hosts") && falloRuta("/tmp") && falloRuta(NSHomeDirectory() + "/Documents/x.app") && !falloRuta("/usr/bin/true"))
    let o = ordenPf([r1, r2], mantener: true, encender: true, cortar: r1), sinNada = ordenPf([], mantener: false, encender: true, soltar: "123")
    ver("cortafuegos: solo toca su grupo y sus archivos, sin temporales", o.components(separatedBy: "-a '").dropFirst().allSatisfy { $0.hasPrefix(grupoPf + "'") } && !o.contains("/etc/pf.conf") && !o.contains("/tmp") && o.contains("-f - ") && o.components(separatedBy: "> '").dropFirst().allSatisfy { $0.hasPrefix(archivoPf) || $0.hasPrefix(plistPf) }
        && sinNada.contains("-F rules") && sinNada.contains("-X 123") && !sinNada.contains("-E") && !ordenPf([], mantener: false, encender: false, soltar: "1; id").contains("; id") && !o.contains("sudo"))
    ver("cortafuegos: la orden es válida para sh y cada herramienta va con su ruta", ejecutar("/bin/sh", ["-n", "-c", o]).codigo == 0 && ejecutar("/bin/sh", ["-n", "-c", ordenVer]).codigo == 0 && ejecutar("/bin/sh", ["-n", "-c", ordenApp(rr, .bloquear) ?? "("]).codigo == 0 && o.range(of: #"(^|[;|&{] )(pfctl|printf|rm|chmod|chown|grep|head) "#, options: .regularExpression) == nil)
    let pl = (try? PropertyListSerialization.propertyList(from: Data(plistDeServicio.joined(separator: "\n").utf8), format: nil)) as? [String: Any]
    ver("cortafuegos: el servicio solo llama a pfctl", (pl?["ProgramArguments"] as? [String])?.first == "/sbin/pfctl" && (pl?["ProgramArguments"] as? [String])?.contains(archivoPf) == true && pl?["KeepAlive"] == nil)

    // Aplicar con un macOS simulado
    final class Mac { var ordenes: [String] = [], respuesta: ((String) -> (Int32, String))?, apps: [EntradaFw] = [EntradaFw(ruta: "/Applications/Otra.app", bloquea: true)], hora = 1000.0 }
    let mac = Mac(), carpeta = tmp.appendingPathComponent("fw"); try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
    // Responde como pfctl: devuelve normalizadas las reglas que recibe.
    func responder(_ o: String) -> (Int32, String) {
        if let r = mac.respuesta { return r(o) }
        if o.contains("--blockapp") || o.contains("--unblockapp") || (o.contains("--remove") && !o.contains("pfctl")) {
            mac.apps.removeAll { $0.ruta == "/usr/bin/true" }
            if !o.contains("--remove") { mac.apps.append(EntradaFw(ruta: "/usr/bin/true", bloquea: o.contains("--blockapp"))) }
            return (0, "")
        }
        let l = o.components(separatedBy: "/sbin/pfctl -q -a")[0].components(separatedBy: "'").filter { $0.hasPrefix("block drop") }.map { $0.replacingOccurrences(of: " port ", with: " port = ") }
        return (0, "=== puestas\nToken : 987\n" + (o.contains("> '\(archivoPf)'") ? "=== guardadas\n" : "=== sin guardar\n") + "=== reglas\n" + l.joined(separator: "\n") + "\n=== info\nStatus: Enabled for 0 days 00:00:01\n")
    }
    func nuevo() -> Cortafuegos { Cortafuegos(carpeta: carpeta, admin: { o, _ in mac.ordenes.append(o); return responder(o) }, arranque: { mac.hora }, listar: { mac.apps }) }
    var fw = nuevo()
    let a1 = fw.aplicar(.agregar(r1)), a2 = fw.aplicar(.agregar(r2))
    ver("cortafuegos: agregar relee y dice cuántas hay", a1.r.ok && a1.r.texto.contains("1 regla") && a2.r.texto.contains("2 reglas") && a1.deshacer == .quitar([r1]) && fw.guardado.token == "987" && mac.ordenes[0].contains("pfctl -E") && !mac.ordenes[1].contains("pfctl -E") && mac.ordenes[0].contains("-k 0.0.0.0/0 -k 203.0.113.5"))
    var igual = r1; igual.id = UUID()
    ver("cortafuegos: no repite una regla igual ni pide contraseña para eso", !fw.aplicar(.agregar(igual)).r.ok && !fw.aplicar(.agregar(ReglaPf(direccion: "::1"))).r.ok && mac.ordenes.count == 2)
    mac.respuesta = { _ in (1, "0:98: execution error: User canceled. (-128)") }
    let c1 = fw.aplicar(.quitar([r1]))
    ver("cortafuegos: cancelar la contraseña no es un error ni cambia nada", c1.r.ok && !c1.anotar && c1.deshacer == nil && fw.guardado.reglas.count == 2)
    mac.respuesta = { _ in (0, "stdin:1: syntax error\npfctl: Syntax error in config file: pf rules not loaded\n=== reglas\n=== info\nStatus: Enabled") }
    ver("cortafuegos: si macOS lo rechaza, siguen las de antes", !fw.aplicar(.quitar([r1])).r.ok && fw.guardado.reglas.count == 2)
    mac.respuesta = { _ in (0, "=== puestas\n=== reglas\n=== info\nStatus: Enabled") }
    let p1 = fw.aplicar(.agregar(r3))
    ver("cortafuegos: si al releer faltan reglas, lo dice", !p1.r.ok && p1.r.texto.contains("no coinciden") && p1.deshacer == .quitar([r3]))
    mac.respuesta = nil; _ = fw.aplicar(.quitar([r3]))
    mac.respuesta = { o in let x = (mac.respuesta = nil, responder(o)).1; return (x.0, x.1.replacingOccurrences(of: "=== guardadas\n", with: "")) }
    let m0 = fw.aplicar(.mantener(true))
    ver("cortafuegos: si no se pudieron guardar, no dice que se mantendrán", !m0.r.ok && !fw.guardado.mantener && fw.guardado.reglas.count == 2)
    mac.respuesta = nil
    var n1 = r1; n1.activa = false
    let e1 = fw.aplicar(.cambiar(r1, por: n1))
    ver("cortafuegos: desactivar y deshacer", e1.r.ok && e1.r.texto.contains("1 regla") && e1.deshacer == .cambiar(n1, por: r1) && sirve(e1.deshacer!, fw.guardado) && !sirve(a1.deshacer!, fw.guardado) && fw.aplicar(e1.deshacer!).r.ok && fw.guardado.reglas.contains(r1))
    mac.hora = 90_000; fw = nuevo()
    ver("cortafuegos: tras reiniciar sabe que ya no están y las repone", !fw.siguenPuestas && fw.guardado.reglas.count == 2 && fw.aplicar(.reponer).r.ok && fw.siguenPuestas && mac.ordenes.last!.contains("pfctl -E"))
    let m1 = fw.aplicar(.mantener(true)); mac.hora = 200_000
    ver("cortafuegos: mantener tras reiniciar", m1.r.ok && m1.r.texto.contains("mantendrán") && fw.siguenPuestas && m1.deshacer == .mantener(false))
    // Apps
    let b1 = fw.aplicar(.app("/usr/bin/true", .bloquear)), b2 = fw.aplicar(.app("/usr/bin/true", .permitir))
    ver("cortafuegos: apps, con su estado anterior", b1.r.ok && b1.deshacer == .app("/usr/bin/true", .nada) && b2.deshacer == .app("/usr/bin/true", .bloquear) && fw.guardado.apps == [ReglaApp(ruta: "/usr/bin/true", bloquear: false, antes: .nada)] && !fw.aplicar(.app("/no/existe.app", .bloquear)).r.ok)
    let q1 = fw.aplicar(.quitarTodo)
    ver("cortafuegos: quitar todas solo quita las de esta app", q1.r.ok && fw.guardado.reglas.isEmpty && fw.guardado.apps.isEmpty && !fw.guardado.mantener && mac.ordenes.last!.contains("--remove '/usr/bin/true'") && mac.ordenes.last!.contains("rm -f '\(plistPf)' '\(archivoPf)'") && !mac.ordenes.last!.contains("Otra.app") && mac.apps.contains { $0.ruta == "/Applications/Otra.app" && $0.bloquea })
    mac.respuesta = { _ in (0, "=== info\nStatus: Enabled for 1 days\n=== principales\nscrub-anchor \"com.apple/*\" all fragment reassemble\nanchor \"com.apple/*\" all\npass in all label \"otro\"\n=== grupos\nblock drop in quick label \"monitor-abcdef01\"\npass quick on lo0\n=== reglas\nblock drop in quick label \"monitor-abcdef01\"\n=== info\nStatus: Enabled") }
    let v1 = fw.aplicar(.verActivas)
    ver("cortafuegos: separa las de macOS, las de otros y las de esta app", v1.r.ok && !v1.anotar && fw.activas?.macOS.count == 3 && fw.activas?.otras == ["pass in all label \"otro\""] && fw.activas?.mias.count == 1 && fw.activas?.encendido == true)
    mac.respuesta = { _ in (0, "=== info\n=== principales\n=== grupos\n=== reglas\n") }
    ver("cortafuegos: si no puede leer, no dice que no hay reglas", !fw.aplicar(.verActivas).r.ok)
    // Lectura sin contraseña
    let lista = "Total number of apps = 2 \n1 : /usr/libexec/x \n             (Block incoming connections) \n2 : /Applications/A B.app \n             (Allow incoming connections) \n"
    let f1 = interpretarFw(estado: "Firewall is blocking all non-essential incoming connections. (State = 2)", sigilo: "Firewall stealth mode is on", todo: "Firewall is blocking all non-essential incoming connections.", firmadas: "Automatically allow built-in signed software ENABLED.\nAutomatically allow downloaded signed software ENABLED.", apps: lista)
    let f2 = interpretarFw(estado: "Firewall is disabled. (State = 0)", sigilo: "Firewall stealth mode is off", todo: "Firewall has block all state set to disabled.", firmadas: "x", apps: "error")
    ver("cortafuegos: estado y apps de socketfilterfw", f1.activo == true && f1.bloqueaTodo == true && f1.sigiloso == true && f1.firmadas == true && f1.apps == [EntradaFw(ruta: "/usr/libexec/x", bloquea: true), EntradaFw(ruta: "/Applications/A B.app", bloquea: false)] && f2.activo == false && f2.sigiloso == false && f2.bloqueaTodo == false && f2.firmadas == nil && f2.apps == nil)
    ver("cortafuegos: reconoce si el Mac carga su grupo", cargaGrupo("scrub-anchor \"com.apple/*\"\nanchor \"com.apple/*\"\n") && !cargaGrupo("#anchor \"com.apple/*\"\nnat-anchor \"com.apple/*\"\n"))
    var peligrosa = false, normal = false
    if case .success(let p) = peticionFw(.agregar(ReglaPf(direccion: "192.168.1.1")), EntornoRed(router: ["192.168.1.1"]), GuardadoFw()) { peligrosa = p.orden == nil && p.siguiente.first?.orden != nil }
    if case .success(let p) = peticionFw(.agregar(r1), EntornoRed(), GuardadoFw()) { normal = p.orden != nil && p.siguiente.isEmpty && p.exacta == textoPf(r1) && p.pasara.contains { $0.contains("todos los programas") } }
    ver("cortafuegos: confirmación con la regla exacta, y doble si es peligrosa", peligrosa && normal)
    var est = Estado(); est.actualizado = Date()
    let con = Conexion(id: "1", programa: "x", ruta: "/x", entrante: false, ip: "203.0.113.5", puerto: 443, servicio: "", alcance: .internet, proto: "TCP", estado: ""), loc = Conexion(id: "2", programa: "x", ruta: "/x", entrante: false, ip: "127.0.0.1", puerto: 1, servicio: "", alcance: .local, proto: "TCP", estado: "")
    ver("cortafuegos: bloquear desde el menú de una conexión, no en las locales", con.acciones(est).contains { $0.titulo == "Bloquear esta dirección…" } && !loc.acciones(est).contains { $0.titulo == "Bloquear esta dirección…" })

    // XProtect
    let xv = interpretarVersionXP(#"{"xprotect_bundle_install_date":"2026-01-10T12:00:00Z","xprotect_bundle_version":"5300"}"#), xs = interpretarEstadoXP(#"{"xprotect_launch_scans":true,"xprotect_background_scans":false}"#)
    ver("xprotect: versión y estado", xv?.version == "5300" && xv?.fecha != nil && xs.alAbrir == true && xs.fondo == false && interpretarVersionXP("command not found") == nil && interpretarVersionXP("{}") == nil && interpretarEstadoXP("error").alAbrir == nil)
    let xr = interpretarRegistroXP("Timestamp               Ty Process[PID:TID]\n2026-01-15 03:10:00.123 Df XProtect[1:2] [com.apple.XProtectFramework:Runner] Starting system scan, running as 0\n2026-01-15 03:12:00.123 Df XProtect[1:2] [x:Runner] Finished system scan, ran as 0\n2026-01-15 04:00:00.000 Df syspolicyd[1:2] [com.apple.xprotect:xprotect] Forwarding detection succeeded!\n")
    ver("xprotect: actividad, y registro vacío", xr.lineas == 3 && xr.analisis != nil && xr.terminado! > xr.analisis! && xr.comportamiento == 1 && xr.menciones == 0 && interpretarRegistroXP("Timestamp               Ty Process[PID:TID]\n") == ActividadXP())
    var fx = FotoXP(); fx.ajustes = interpretarAjustes(["CriticalUpdateInstall": 0, "ConfigDataInstall": 1]); fx.definiciones = VersionXP(version: "1", fecha: Date(timeIntervalSinceNow: -90 * 86400))
    ver("xprotect: una clave que falta es el valor por defecto, no desactivado", fx.ajustes.first { $0.clave == "AutomaticCheckEnabled" }?.valor == nil && avisosXP(fx).count == 2 && avisosXP(FotoXP()).isEmpty)
}
