import Darwin
import Foundation

/// Programa ficticio para las pruebas: espera y nada más. `terco` no atiende la orden de cerrarse; `hijo` lanza otro igual.
func dormir(terco: Bool, hijo: Bool) -> Never {
    if terco { signal(SIGTERM, SIG_IGN) }
    if hijo { let p = Process(); p.executableURL = URL(fileURLWithPath: rutaDePid(Int(getpid())) ?? ""); p.arguments = ["--dormir"]; try? p.run() }
    alarm(120)  // por si la prueba se corta: nunca queda suelto
    while true { sleep(60) }
}

/// Prueba las acciones de verdad, pero solo con programas, archivos y un inicio automático ficticios en una carpeta temporal.
func probarAcciones(_ ver: (String, Bool) -> Void) {
    let fm = FileManager.default, yo = rutaDePid(Int(getpid())) ?? CommandLine.arguments[0]
    let tmp = fm.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString)
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    guard let rp = realpath(tmp.path, nil) else { return ver("acciones: carpeta temporal", false) }
    let base = String(cString: rp)
    free(rp)
    var lanzados: [Process] = []
    defer {
        for p in lanzados where p.isRunning { kill(p.processIdentifier, SIGKILL) }
        for s in procesosDentro(base) { kill(pid_t(s.pid), SIGKILL) }
        for f in (try? fm.subpathsOfDirectory(atPath: base)) ?? [] { chmod(base + "/" + f, 0o700) }
        for f in (try? fm.contentsOfDirectory(atPath: base + "/almacen")) ?? [] { chmod(base + "/almacen/" + f, 0o700) }
        try? fm.removeItem(atPath: base)
    }
    func copiar(_ nombre: String) -> String {
        let r = base + "/" + nombre
        try? fm.createDirectory(atPath: (r as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.copyItem(atPath: yo, toPath: r)
        return r
    }
    func lanzar(_ ruta: String, _ args: [String] = []) -> SelloProceso {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ruta)
        p.arguments = ["--dormir"] + args
        try? p.run()
        lanzados.append(p)
        usleep(500_000)
        return SelloProceso(pid: Int(p.processIdentifier), inicio: datosDeKernel(Int(p.processIdentifier))?.inicio ?? 0, ruta: rutaDePid(Int(p.processIdentifier)) ?? "")
    }
    /// Con el Mac cargado, un proceso puede tardar en arrancar: se espera a que ocurra, no un tiempo fijo.
    func esperar(_ listo: () -> Bool) { let fin = Date().addingTimeInterval(10); while !listo(), Date() < fin { usleep(50_000) } }
    let falso = copiar("falso"), mio = getuid()

    // Procesos
    let a = lanzar(falso)
    ver("acciones: identifica un proceso", comprobar(a) == .mismo && a.ruta == falso)
    let reusado = SelloProceso(pid: a.pid, inicio: a.inicio - 1, ruta: a.ruta), otraRuta = SelloProceso(pid: a.pid, inicio: a.inicio, ruta: "/otra")
    let r1 = cerrar([reusado], forzar: false, espera: 1), r2 = pausar([otraRuta]), r3 = cerrar([otraRuta], forzar: true, espera: 1)
    ver("acciones: un PID reutilizado no se toca", !r1.ok && !r2.ok && !r3.ok && vivo(a) && datosDeKernel(a.pid)?.parado == false)
    let p1 = pausar([a]), parado = datosDeKernel(a.pid)?.parado == true, p2 = reanudar([a])
    ver("acciones: pausar y reanudar", p1.ok && parado && p1.pausados == [a] && p2.ok && datosDeKernel(a.pid)?.parado == false)
    _ = pausar([a])
    let c1 = cerrar([a], forzar: false, espera: 3)
    ver("acciones: cerrar, también en pausa", c1.ok && !vivo(a) && c1.texto.contains("se cerró"))
    ver("acciones: cerrar lo ya cerrado no inventa", cerrar([a], forzar: false, espera: 1).texto.contains("ya había terminado"))
    let t = lanzar(falso, ["--terco"]), c2 = cerrar([t], forzar: false, espera: 1)
    ver("acciones: si no se cierra, lo dice", !c2.ok && c2.siguen == [t] && vivo(t) && !c2.texto.contains("se cerró"))
    ver("acciones: forzar el cierre", cerrar(c2.siguen, forzar: true, espera: 2).ok && !vivo(t))
    let padre = lanzar(falso, ["--hijo"])
    esperar { todosLosPids().contains { datosDeKernel($0)?.ppid == padre.pid && rutaDePid($0) == falso } }
    let hijos = todosLosPids().filter { datosDeKernel($0)?.ppid == padre.pid }.map { SelloProceso(pid: $0, inicio: datosDeKernel($0)?.inicio ?? 0, ruta: rutaDePid($0) ?? "") }
    let familia = [padre] + hijos, pf = pausar(familia), todos = familia.allSatisfy { datosDeKernel($0.pid)?.parado == true }, rf = reanudar(familia), cf = cerrar(familia, forzar: false, espera: 3)
    ver("acciones: un agente con lo que ha lanzado", hijos.count == 1 && pf.ok && todos && rf.ok && cf.ok && !familia.contains(where: vivo))

    func bloquea(_ pid: Int, _ ruta: String, _ uid: UInt32?) -> Bool { motivoBloqueo(pid: pid, ruta: ruta, uid: uid, propia: "/Applications/Monitor.app") != nil }
    let cs = "/System/Library/CoreServices/"
    ver("bloqueo: macOS, otros usuarios y el propio Argos", bloquea(1, "/sbin/launchd", 0) && bloquea(50, cs + "Dock.app/Contents/MacOS/Dock", mio) && bloquea(50, cs + "Finder.app/Contents/MacOS/Finder", mio)
        && bloquea(50, cs + "loginwindow.app/Contents/MacOS/loginwindow", mio) && bloquea(50, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 88)
        && bloquea(50, "/usr/libexec/cualquiera", mio) && bloquea(50, "/Applications/A.app/Contents/MacOS/A", mio + 1) && bloquea(50, "/Applications/A.app/Contents/MacOS/A", nil)
        && bloquea(Int(getpid()), "/x", mio) && bloquea(50, "/Applications/Monitor.app/Contents/MacOS/monitor", mio))
    ver("bloqueo: lo demás se puede", !bloquea(50, "/Applications/A.app/Contents/MacOS/A", mio) && !bloquea(50, "/System/Applications/Mail.app/Contents/MacOS/Mail", mio)
        && !bloquea(50, "/Applications/Dock.app/Contents/MacOS/Dock", mio) && !bloquea(50, "/Applications/Monitor.app2/x", mio))
    let propio = SelloProceso(pid: Int(getpid()), inicio: datosDeKernel(Int(getpid()))?.inicio ?? 0, ruta: yo)
    ver("bloqueo: se comprueba también al actuar", !cerrar([propio], forzar: true, espera: 0).ok && !pausar([propio]).ok && !cerrar([SelloProceso(pid: 1, inicio: datosDeKernel(1)?.inicio ?? 0, ruta: "/sbin/launchd")], forzar: false, espera: 0).ok)

    // Cuarentena
    let almacen = Almacen(carpeta: URL(fileURLWithPath: base + "/almacen")), nada = Firma(tipo: .sinFirma)
    func objetivo(_ r: String, _ f: Firma = Firma(tipo: .sinFirma)) -> Objetivo? { try? objetivoDeCuarentena(r, f, propia: "/Applications/Monitor.app", almacen: base + "/almacen").get() }
    let dentroApp = copiar("Falsa.app/Contents/MacOS/Falsa"), app = base + "/Falsa.app", enlace = base + "/enlace"
    chmod(app, 0o750)
    symlink(dentroApp, enlace)
    let o = objetivo(enlace)
    ver("cuarentena: sigue el enlace hasta la app real", o?.ruta == app && o?.esApp == true && objetivo(dentroApp) == o)
    ver("cuarentena: no se ofrece para macOS, Apple, carpetas ni Argos", objetivo("/bin/ls") == nil && objetivo("/System/Applications/Mail.app/Contents/MacOS/Mail") == nil && objetivo("/etc") == nil
        && objetivo(falso, Firma(tipo: .apple)) == nil && objetivo(base) == nil && objetivo("relativa") == nil && objetivo("/no/existe") == nil && (try? objetivoDeCuarentena(falso, nada, propia: falso).get()) == nil)
    guard let o else { return ver("cuarentena: objetivo", false) }
    let q = lanzar(dentroApp), inodo = o.inodo, k1 = ponerEnCuarentena(o, forzar: false, almacen: almacen, espera: 3)
    let funda = almacen.carpeta.appendingPathComponent(k1.retirado?.id.uuidString ?? "x").path
    ver("cuarentena: cierra y mueve", k1.ok && !vivo(q) && !fm.fileExists(atPath: app) && almacen.lista() == [k1.retirado].compactMap { $0 } && k1.retirado?.origen == app && k1.retirado?.modo == 0o750)
    ver("cuarentena: desde ahí no se puede abrir", datosDeArchivo(funda).map { $0.st_mode & 0o777 == 0 } == true && access(funda + "/Falsa.app/Contents/MacOS/Falsa", X_OK) != 0)
    if let r = k1.retirado {
        try? "ocupado".write(toFile: app, atomically: true, encoding: .utf8)
        let mal = restaurar(r, almacen: almacen)
        ver("restaurar: no sobrescribe", !mal.ok && (try? String(contentsOfFile: app, encoding: .utf8)) == "ocupado" && almacen.lista().count == 1 && datosDeArchivo(funda).map { $0.st_mode & 0o777 == 0 } == true)
        unlink(app)
        let bien = restaurar(r, almacen: almacen), s = datosDeArchivo(app)
        ver("restaurar: vuelve igual a su sitio", bien.ok && s?.st_ino == inodo && s.map { $0.st_mode & 0o777 == 0o750 } == true && fm.isExecutableFile(atPath: dentroApp) && almacen.lista().isEmpty && !fm.fileExists(atPath: funda))
    } else { ver("restaurar", false) }
    let terca = lanzar(dentroApp, ["--terco"]), k2 = ponerEnCuarentena(o, forzar: false, almacen: almacen, espera: 1)
    ver("cuarentena: si no se cierra, no se mueve", !k2.ok && k2.siguen == [terca] && fm.fileExists(atPath: app) && almacen.lista().isEmpty)
    let k3 = ponerEnCuarentena(o, forzar: true, almacen: almacen, espera: 2)
    ver("cuarentena: forzando sí", k3.ok && !vivo(terca) && !fm.fileExists(atPath: app))
    if let r = k3.retirado { _ = restaurar(r, almacen: almacen) }
    let suelto = copiar("suelto")
    if let x = objetivo(suelto) {
        rename(suelto, suelto + "2"); try? fm.copyItem(atPath: yo, toPath: suelto)
        ver("cuarentena: si cambió el archivo, no se mueve", !ponerEnCuarentena(x, forzar: false, almacen: almacen).ok && fm.fileExists(atPath: suelto))
        unlink(suelto); symlink(falso, suelto)
        ver("cuarentena: si ahora es un enlace, no se mueve", !ponerEnCuarentena(x, forzar: false, almacen: almacen).ok && fm.fileExists(atPath: falso) && datosDeArchivo(suelto) != nil)
    } else { ver("cuarentena: archivo suelto", false) }

    // Inicio automático
    let agentes = base + "/LaunchAgents", etiqueta = "local.monitor-seguridad.prueba." + UUID().uuidString.lowercased(), plist = agentes + "/" + etiqueta + ".plist"
    try? fm.createDirectory(atPath: agentes, withIntermediateDirectories: true)
    let dic: [String: Any] = ["Label": etiqueta, "ProgramArguments": [falso, "--dormir"], "RunAtLoad": true]
    let datos = (try? PropertyListSerialization.data(fromPropertyList: dic, format: .xml, options: 0)) ?? Data()
    try? datos.write(to: URL(fileURLWithPath: plist))
    let item = interpretarAgente(datos, archivo: plist, tipo: "Tu usuario")
    var ordenes: [[String]] = []
    let ajeno: Launchctl = { ordenes.append($0); return (0, "\tpath = /System/Library/LaunchAgents/otro.plist") }
    let d1 = desactivarInicio(item, carpeta: agentes, almacen: almacen, launchctl: ajeno)
    ver("inicio: una etiqueta copiada no detiene a otro servicio", d1.ok && !fm.fileExists(atPath: plist) && !ordenes.contains { $0[0] == "bootout" })
    let d2 = d1.retirado.map { restaurar($0, almacen: almacen, launchctl: ajeno) }
    ver("inicio: se restaura idéntico", d2?.ok == true && fm.contents(atPath: plist) == datos)
    ver("inicio: los del sistema no se tocan", !desactivarInicio(interpretarAgente(datos, archivo: "/Library/LaunchAgents/x.plist", tipo: ""), almacen: almacen, launchctl: ajeno).ok)
    var cambiado = dic; cambiado["ProgramArguments"] = [falso, "--otra"]
    try? PropertyListSerialization.data(fromPropertyList: cambiado, format: .xml, options: 0).write(to: URL(fileURLWithPath: plist))
    ver("inicio: si cambió el archivo, no se toca", !desactivarInicio(item, carpeta: agentes, almacen: almacen, launchctl: ajeno).ok && fm.fileExists(atPath: plist))
    try? datos.write(to: URL(fileURLWithPath: plist))
    // Con el launchd de verdad y una etiqueta única, que se descarga al acabar.
    let dominio = "gui/\(getuid())"
    if launchctlReal(["bootstrap", dominio, plist]).codigo == 0 {
        defer { _ = launchctlReal(["bootout", dominio + "/" + etiqueta]) }
        esperar { procesosDentro(falso).count == 1 }
        let antes = procesosDentro(falso).count, e1 = desactivarInicio(item, carpeta: agentes, almacen: almacen)
        esperar { procesosDentro(falso).isEmpty }
        ver("inicio: desactivar lo detiene", antes == 1 && e1.ok && e1.retirado?.cargado == true && procesosDentro(falso).isEmpty && launchctlReal(["print", dominio + "/" + etiqueta]).codigo != 0)
        let e2 = e1.retirado.map { restaurar($0, almacen: almacen) }
        esperar { procesosDentro(falso).count == 1 }
        ver("inicio: activar lo devuelve", e2?.ok == true && fm.fileExists(atPath: plist) && procesosDentro(falso).count == 1)
    } else { print("omitida  inicio: launchd no aceptó el servicio de prueba") }
}

/// Lectura de agentes, MCP, claves y conexiones locales, con datos inventados.
func probarAgentes(_ ver: (String, Bool) -> Void) {
    // Conexiones locales
    let ls = interpretarLsof("""
        p10
        cUno
        Lana
        f1
        PTCP
        n127.0.0.1:50000->127.0.0.1:3000
        TST=ESTABLISHED
        f3
        PTCP
        n192.168.1.5:50001->192.168.1.5:4000
        TST=ESTABLISHED
        f4
        PTCP
        n127.0.0.1:50002->127.0.0.1:631
        TST=ESTABLISHED
        f5
        PTCP
        n192.168.1.5:50003->192.168.1.9:445
        TST=ESTABLISHED
        p20
        cDos
        Lana
        f1
        PTCP
        n[::ffff:127.0.0.1]:3000->[::ffff:127.0.0.1]:50000
        TST=ESTABLISHED
        f2
        PTCP
        n*:3000
        TST=LISTEN
        f3
        PTCP
        n192.168.1.5:4000->192.168.1.5:50001
        TST=ESTABLISHED
        """)
    let cs = clasificarRed(lsof: ls, netstat: [], procesos: []).0
    func con(_ pid: Int, _ p: Int) -> Conexion? { cs.first { $0.pid == pid && $0.puerto == p } }
    ver("local: empareja los dos programas", con(10, 3000)?.pareja == "Dos (PID 20)" && con(20, 3000)?.pareja == "Uno (PID 10)" && con(20, 3000)?.entrante == true)
    ver("local: la propia dirección de red es este Mac", con(10, 4000)?.alcance == .local && con(10, 4000)?.pareja == "Dos (PID 20)")
    ver("local: sin pareja a la vista no inventa", con(10, 631)?.pareja == "" && con(10, 631)?.textoPareja == "No visible" && con(10, 445)?.alcance == .red)

    // El servidor MCP que añade la persona: por la ruta real del script, no por «python».
    let suyo = AjustesIA(nombres: ["script|/p/herramientas/servidor_mcp.py": "Servidor MCP de ejemplo"])
    func mcpDe(_ a: [String], _ c: String, _ r: String = "/x/bin/python3") -> Deteccion? { detectarIA(r, (r as NSString).lastPathComponent, Firma(tipo: .local), suyo, args: { a }, carpeta: { c }) }
    ver("MCP propio: relativa, absoluta, con puntos y como módulo", [mcpDe(["python3", "herramientas/servidor_mcp.py"], "/p"), mcpDe(["python3", "-u", "/p/herramientas/servidor_mcp.py"], "/"), mcpDe(["python3", "../herramientas/./servidor_mcp.py"], "/p/otra"),
        mcpDe(["python3", "-m", "herramientas.servidor_mcp"], "/p"), mcpDe(["uv", "run", "herramientas/servidor_mcp.py"], "/p", "/x/bin/uv")].allSatisfy { $0?.nombre == "Servidor MCP de ejemplo" && $0?.tipo == .mcp })
    ver("MCP propio: el mismo nombre en otra carpeta es otro", mcpDe(["python3", "herramientas/servidor_mcp.py"], "/q").map { $0.nombre != "Servidor MCP de ejemplo" && $0.tipo == .mcp } == true && mcpDe(["python3", "herramientas/server.py"], "/p") == nil)
    ver("MCP propio: sale parado si no hay proceso", agentesParados(suyo, Estado()) == [Deteccion(clave: "script|/p/herramientas/servidor_mcp.py", nombre: "Servidor MCP de ejemplo", tipo: .mcp)])
    probarMCPReal(ver)

    // Claves
    let o1 = ordenSinClaves(["/usr/bin/x", "--api-key", "abc123", "--token=zzz", "-H", "Authorization: Bearer q", "--puerto", "80", "OPENAI_API_KEY=sk-1", "https://ana:pw@h.example/a?key=1", "hola que tal", "sk-ant-api03-AAAABBBB"])
    ver("claves: se ocultan", !["abc123", "zzz", "Bearer q", "sk-1", "pw", "key=1", "hola", "AAAA", "ana"].contains(where: o1.contains) && o1.contains("--puerto 80") && o1.contains("h.example/a"))
    let o2 = ordenSinClaves(["/bin/zsh", "-lc", "curl -u ana:pw https://h.example/?t=9 -H 'X-Key: 77' && PASSWORD=mia npm test"])
    ver("claves: también dentro de una orden de shell", !["pw", "t=9", "77", "mia"].contains(where: o2.contains) && o2.contains("curl") && o2.contains("npm test"))
    ver("claves: una ruta normal se queda igual", ordenSinClaves(["/opt/homebrew/bin/node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js", "--verbose"])
        == "/opt/homebrew/bin/node /opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js --verbose")
    var b = withUnsafeBytes(of: Int32(2)) { Array($0) } + Array("/bin/x\0\0\0\0x\0--uno\0SECRETO=1\0".utf8)
    ver("argumentos: las variables de entorno no se leen", interpretarArgumentos(b) == ["x", "--uno"])
    b.removeLast(20)
    ver("argumentos: datos cortados no rompen", interpretarArgumentos(b).count <= 2 && interpretarArgumentos([1, 0]).isEmpty)

    // Reconocimiento
    let anth = Firma(tipo: .desarrollador, autor: "Anthropic PBC (ABC)"), otro = Firma(tipo: .desarrollador, autor: "Otra (XYZ)"), nada = Firma(tipo: .sinFirma), goo = Firma(tipo: .desarrollador, autor: "Google LLC (X)")
    func ia(_ r: String, _ f: Firma, _ a: [String] = []) -> String? { reconocerIA(r, f, args: { a })?.nombre }
    ver("agentes: por ruta y firma", ia("/Applications/Claude.app/Contents/MacOS/Claude", anth) == "Claude" && ia("/Users/a/Library/Application Support/Claude/v/claude.app/Contents/MacOS/claude", anth) == "Claude Code"
        && ia("/opt/homebrew/bin/claude", anth) == "Claude Code" && ia("/Applications/Antigravity.app/Contents/MacOS/Antigravity", goo) == "Antigravity" && ia("/opt/homebrew/Cellar/ollama/1.0/bin/ollama", Firma(tipo: .local)) == "Ollama")
    ver("agentes: por su script", ia("/opt/homebrew/bin/node", nada, ["node", "--no-warnings", "/opt/homebrew/bin/gemini"]) == "Gemini CLI" && ia("/x/bin/node", nada, ["node", "/n/node_modules/@openai/codex/bin/codex.js"]) == "Codex"
        && ia("/x/bin/node", nada, ["node", "/x/servidor.js", "/bin/gemini"]) == nil)
    ver("agentes: el nombre solo no basta", ia("/private/tmp/claude", nada) == nil && ia("/Applications/Claude.app/Contents/Frameworks/H.app/Contents/MacOS/H", anth) == nil && ia("/Applications/Cursor.app/Contents/Resources/x", otro) == nil)

    func det(_ r: String, _ a: [String], _ aj: AjustesIA = AjustesIA()) -> Deteccion? { detectarIA(r, (r as NSString).lastPathComponent, nada, aj, args: { a }, carpeta: { "/p" }) }
    ver("detección: servidores MCP", det("/x/bin/node", ["node", "/n/node_modules/@modelcontextprotocol/server-files/dist/index.js"])?.tipo == .mcp && det("/x/bin/python3", ["python3", "-u", "/u/Mi MCP/server.py"])?.nombre == "Mi MCP"
        && det("/x/bin/uv", ["uv", "run", "mcp-server-git"])?.tipo == .mcp && det("/x/bin/github-mcp-server", [])?.tipo == .mcp && det("/x/bin/python3", ["python3", "-m", "mcp_server_time"])?.tipo == .mcp)
    ver("detección: posibles agentes", det("/x/bin/python3", ["python3", "agents/equipo.py"])?.tipo == .posible && det("/x/bin/python3", ["python3", "agente.py"])?.clave == "script|/p/agente.py"
        && det("/x/bin/python3", ["python3", "/p/servidor.py"]) == nil && det("/usr/bin/ssh-agent", []) == nil && det("/x/bin/node", ["node", "/p/a.js", "habla de mcp aqui"]) == nil)
    let kk = "script|/p/agente.py"
    ver("detección: añadir y quitar a mano", det("/x/bin/python3", ["python3", "agente.py"], AjustesIA(quitados: [kk: "x"])) == nil && det("/x/bin/python3", ["python3", "cosa.py"], AjustesIA(nombres: ["script|/p/cosa.py": "Cosa"]))?.nombre == "Cosa"
        && det("/Applications/Otra.app/Contents/MacOS/Otra", [], AjustesIA(nombres: ["programa|/Applications/Otra.app": "Otra"]))?.tipo == .agente)

    // Árbol
    func p(_ pid: Int, _ ppid: Int, _ ruta: String, _ f: Firma, cpu: Double = 1) -> Proceso { Proceso(pid: pid, ppid: ppid, usuario: "a", cpu: cpu, mb: 10, tiempo: "1", ruta: ruta, inicio: UInt64(pid), uid: getuid(), firma: f) }
    var e = Estado()
    let app = "/Applications/Claude.app/Contents/MacOS/Claude", cc = "/opt/homebrew/bin/claude"
    e.procesos = [p(1, 0, "/sbin/launchd", nada), p(10, 1, app, anth), p(11, 10, app + "-ayuda", anth), p(20, 10, cc, anth), p(21, 20, "/bin/zsh", Firma(tipo: .apple)), p(22, 21, "/private/tmp/malo", nada), p(23, 20, cc, anth), p(30, 1, "/Applications/Otra.app/Contents/MacOS/Otra", otro)]
    e.fichas = [10: FichaIA(producto: "Claude", firmado: true), 20: FichaIA(producto: "Claude Code", firmado: true), 23: FichaIA(producto: "Claude Code", firmado: true)]
    e.puertos = [Puerto(id: "a", puerto: 11434, servicio: "", programa: "claude", ruta: cc, usuario: "", proto: "TCP", alcance: .todas, pid: 20, firma: anth), Puerto(id: "b", puerto: 9, servicio: "", programa: "x", ruta: app, usuario: "", proto: "TCP", alcance: .local, pid: 11, firma: anth)]
    _ = recalcular(&e, [:])
    let c1 = e.agentes.first { $0.producto == "Claude" }, c2 = e.agentes.first { $0.producto == "Claude Code" }
    ver("árbol: cada proceso cuenta una sola vez", e.agentes.count == 2 && c1?.procesos.map(\.pid) == [10, 11] && c2?.procesos.map(\.pid) == [20, 21, 22, 23] && c2?.cpu == 4 && c2?.mb == 40)
    ver("árbol: niveles y agente dentro de otro", c1?.otros == ["Claude Code"] && c2?.nodos.map(\.nivel) == [0, 1, 2, 1] && c1?.puertos.count == 1 && c1?.expuestos.isEmpty == true)
    ver("agentes: avisa de puerto a la red y de programa rojo", Set(e.hallazgos.map { $0.id.components(separatedBy: ":")[0] }).isSuperset(of: ["agente-puerto", "agente-rojo"]))
    ver("agentes: sus avisos llevan a la sección y tienen acciones", recomendar(e, arranque: true, notificaciones: true).filter { $0.id.hasPrefix("agente-") }.allSatisfy { $0.accion == .seccion(.agentes, nil) && entradasDeAsunto($0.clave, e).contains { $0.gesto != nil || !$0.hijos.isEmpty } })
    let menu = c2.map { entradas($0, e) } ?? []
    var avisa = false, sellos = 0
    for x in menu { if case .pedir(let q)? = x.gesto, case .cerrar(let s, forzar: false)? = q.orden { avisa = q.pasara.contains { $0.contains("se corta") } && q.pasara.contains { $0.contains("sin guardar") || $0.contains("no hayas guardado") }; sellos = s.count } }
    ver("agentes: cerrar avisa de la tarea y del trabajo sin guardar", avisa && sellos == 4)
    var bucle = Estado()
    bucle.procesos = [p(5, 6, cc, anth), p(6, 5, "/bin/zsh", nada)]
    bucle.fichas = [5: FichaIA(producto: "Claude Code")]
    ver("árbol: un bucle no lo cuelga", armarAgentes(bucle).count <= 1)

    var cadena = Estado()
    cadena.procesos = [p(1, 0, "/sbin/launchd", nada), p(20, 1, cc, anth), p(40, 20, "/x/npx", nada), p(41, 40, "/x/node", nada), p(50, 1, "/x/python3", nada)]
    cadena.fichas = [20: FichaIA(producto: "Claude Code", firmado: true), 40: FichaIA(producto: "mcp-uno", tipo: .mcp), 41: FichaIA(producto: "otro-mcp", tipo: .mcp), 50: FichaIA(producto: "server", tipo: .mcp, clave: "script|/u/tareas-mcp/server.py")]
    cadena.mcp = [ServidorMCP(nombre: "tareas_mcp", programa: "python3", agente: "Cursor")]
    let ms = armarAgentes(cadena).filter { $0.tipo == .mcp }
    ver("MCP en marcha: elemento propio con su agente", ms.count == 2 && ms.first { $0.raiz.pid == 40 }?.usadoPor == "Claude Code" && ms.first { $0.raiz.pid == 50 }?.usadoPor == "Cursor" && ms.first { $0.raiz.pid == 40 }?.procesos.count == 2)

    // MCP
    let j = #"{"mcpServers":{"uno":{"command":"/x/npx","args":["--key","SECRETO"],"env":{"K":"SECRETO"}},"web":{"url":"https://h/?k=SECRETO","headers":{"A":"SECRETO"}}},"projects":{"/p":{"mcpServers":{"tres":{"command":"uvx"}},"history":["PRIVADO"]}}}"#
    let m1 = interpretarMCP(json: Data(j.utf8), agente: "A")
    ver("MCP: solo nombre y programa", Set(m1.map(\.nombre)) == ["uno", "web", "tres"] && m1.first { $0.nombre == "uno" }?.programa == "/x/npx" && !"\(m1)".contains("SECRETO") && !"\(m1)".contains("PRIVADO"))
    let m2 = interpretarMCP(toml: "[mcp_servers.uno]\ncommand = \"npx\"\nargs = [\"SECRETO\"]\n[mcp_servers.uno.env]\ncommand = \"SECRETO\"\n[mcp_servers.\"dos x\"]\nurl = \"https://h/SECRETO\"\n[otra]\ncommand = \"no\"", agente: "Codex")
    ver("MCP: TOML de Codex", Set(m2.map(\.nombre)) == ["uno", "dos x"] && m2.first { $0.nombre == "uno" }?.programa == "npx" && !"\(m2)".contains("SECRETO"))

    // Menús y registro
    let ajeno = Proceso(pid: 7, ppid: 1, usuario: "root", cpu: 0, mb: 1, tiempo: "", ruta: "/Library/X/x", uid: 0, firma: otro)
    let pide = ajeno.acciones(e).contains { if case .pedir(let q)? = $0.gesto, case .cuarentena? = q.orden { return false } else if case .pedir(let q)? = $0.gesto { return q.orden != nil } else { return false } }
    ver("menú: lo bloqueado solo se explica", !pide && ajeno.acciones(e).contains { $0.titulo.hasPrefix("Por qué no se puede cerrar") })
    ver("navegador: páginas de cada uno", paginaDeExtension("Chrome", "abc") == "chrome://extensions/?id=abc" && paginaDeExtension("Edge", "abc").hasPrefix("edge://") && paginaDeCookies("Firefox").isEmpty)
    var mem = Memoria()
    mem.acciones = [RegistroAccion(accion: "Cerrar", objeto: "x", ruta: "/x", resultado: "Se cerró.", ok: true)]
    let vuelta = (try? JSONEncoder().encode(mem)).flatMap { try? JSONDecoder().decode(Memoria.self, from: $0) }
    ver("registro: se guarda y se lee", vuelta?.acciones.count == 1 && (try? JSONDecoder().decode(Memoria.self, from: Data("{}".utf8)))?.acciones.isEmpty == true)
}

/// Arranca un script ficticio de verdad, con ruta relativa, y comprueba que se reconoce en marcha y que después sale parado.
private func probarMCPReal(_ ver: (String, Bool) -> Void) {
    let fm = FileManager.default, dir = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("monitor-prueba-" + UUID().uuidString), script = dir.appendingPathComponent("herramientas/servidor_mcp.py")
    defer { try? fm.removeItem(at: dir) }
    try? fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    let p = Process()
    // Una copia de este programa con nombre de intérprete: no depende de que haya Python y no ejecuta nada.
    try? Data("# ficticio\n".utf8).write(to: script)
    let base = realpath(script.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? script.path
    try? fm.copyItem(atPath: rutaDePid(Int(getpid())) ?? CommandLine.arguments[0], toPath: dir.path + "/python3")
    p.executableURL = dir.appendingPathComponent("python3"); p.arguments = ["herramientas/servidor_mcp.py", "--dormir"]; p.currentDirectoryURL = dir
    guard (try? p.run()) != nil else { return ver("MCP propio: proceso real", false) }
    defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    usleep(400_000)
    let aj = AjustesIA(nombres: ["script|" + base: "Mi servidor"]), archivo = dir.appendingPathComponent("h.json")
    func mirar() -> Estado { var e = Estado(); e.procesos = (try? leerProcesos()) ?? []; e.fichas = LectorIA().fichas(e.procesos, aj); e.agentes = armarAgentes(e); return e }
    let e = mirar(), a = e.agentes.first { $0.producto == "Mi servidor" }
    let vivo = a?.raiz.pid == Int(p.processIdentifier) && a?.tipo == .mcp && agentesParados(aj, e).isEmpty
    kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
    ver("MCP propio: proceso real, en marcha y luego parado", vivo && agentesParados(aj, mirar()).count == 1)
    var m = Memoria(); m.ignorados = ["x"]; m.agentes.nombres = ["script|/otro.py": "Otro"]
    try? JSONEncoder().encode(m).write(to: archivo)
    let hecho = seguirDesdeOrden("/a/../b/servidor_mcp.py", "Nuevo", archivo: archivo), n = (try? Data(contentsOf: archivo)).flatMap { try? JSONDecoder().decode(Memoria.self, from: $0) }
    ver("MCP propio: se añade sin perder lo demás", hecho && n?.agentes.nombres == ["script|/otro.py": "Otro", "script|/b/servidor_mcp.py": "Nuevo"] && n?.ignorados == ["x"])
}
