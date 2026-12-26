import Darwin
import SwiftUI

// Sección «Agentes»: agentes y herramientas de IA en marcha. Todo lo suyo está en este archivo.
// No lee conversaciones ni credenciales, y nunca guarda las órdenes con que se lanzó cada programa.

// MARK: - Catálogo

/// `apps`: su ejecutable principal. `binarios`: herramientas de terminal. `scripts`: parte de la ruta del script que ejecuta Node o Python.
struct ProductoIA {
    let nombre: String
    var apps: [String] = [], binarios: [String] = [], scripts: [String] = [], autores: [String] = []
}

let productosIA: [ProductoIA] = [
    ProductoIA(nombre: "Claude Code", apps: ["claude.app"], binarios: ["claude"], scripts: ["/@anthropic-ai/claude-code/"], autores: ["Anthropic"]),
    ProductoIA(nombre: "Claude", apps: ["Claude.app"], autores: ["Anthropic"]),
    ProductoIA(nombre: "Codex", apps: ["Codex.app"], binarios: ["codex"], scripts: ["/@openai/codex/"], autores: ["OpenAI"]),
    ProductoIA(nombre: "ChatGPT", apps: ["ChatGPT.app"], autores: ["OpenAI"]),
    ProductoIA(nombre: "Gemini CLI", scripts: ["/@google/gemini-cli/", "/bin/gemini"], autores: ["Google"]),
    ProductoIA(nombre: "Copilot", apps: ["Copilot.app", "CopilotAppHost.app"], autores: ["Microsoft"]),
    ProductoIA(nombre: "GitHub Copilot CLI", binarios: ["copilot"], scripts: ["/@github/copilot/", "/bin/copilot"], autores: ["GitHub"]),
    ProductoIA(nombre: "Cursor", apps: ["Cursor.app"], binarios: ["cursor-agent"], scripts: ["/cursor-agent/"], autores: ["Anysphere", "Hilary Stout"]),
    ProductoIA(nombre: "Antigravity", apps: ["Antigravity.app", "Antigravity IDE.app"], autores: ["Google"]),
    ProductoIA(nombre: "Windsurf", apps: ["Windsurf.app"], autores: ["Exafunction", "Codeium"]),
    ProductoIA(nombre: "Ollama", apps: ["Ollama.app"], binarios: ["ollama"], autores: ["Infra Technologies", "Ollama"]),
    ProductoIA(nombre: "LM Studio", apps: ["LM Studio.app"], binarios: ["lms"], autores: ["Element Labs"]),
    ProductoIA(nombre: "OpenCode", binarios: ["opencode"], scripts: ["/opencode-ai/"], autores: ["Anomaly"]),
    ProductoIA(nombre: "Aider", scripts: ["/bin/aider"])]

private let sitiosHabituales = ["/homebrew/", "/usr/local/", "/.local/", "/node_modules/", "/.npm", "/.bun/", "/.nvm/", "/.cargo/", "/.volta/", "/Applications/", "/Library/Application Support/"]
func esInterprete(_ ruta: String) -> Bool {
    let n = (ruta as NSString).lastPathComponent.lowercased()
    return ["node", "bun", "deno"].contains(n) || n.hasPrefix("python")
}

/// Por la ruta y la firma. El nombre solo no basta: un «claude» en una carpeta cualquiera y sin firma no se da por bueno.
func reconocerIA(_ ruta: String, _ f: Firma, args: () -> [String]) -> ProductoIA? {
    if esInterprete(ruta) {
        // Solo el script, que es el primer argumento que no es una opción.
        guard let script = args().dropFirst().first(where: { !$0.hasPrefix("-") }) else { return nil }
        return productosIA.first { $0.scripts.contains { script.contains($0) || script.hasSuffix($0) } }
    }
    // Se recuerda por programa y firma: son cientos de procesos en cada revisión.
    return porRuta(ruta + "\0" + f.sello).map { productosIA[$0] }
}
private let porRuta = Recuerdo<Int?> { k in
    let partes = k.components(separatedBy: "\0"), ruta = partes[0], sello = partes[1].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
    let f = Firma(tipo: TipoFirma(rawValue: String(sello[0])) ?? .desconocida, autor: String(sello[1]))
    let habitual = sitiosHabituales.contains { ruta.contains($0) }
    return productosIA.firstIndex { p in
        guard habitual || p.firmadoPor(f) || !ruta.hasPrefix("/") else { return false }
        if p.binarios.contains((ruta as NSString).lastPathComponent) { return true }
        return p.apps.contains { app in
            guard let r = ruta.range(of: "/" + app + "/Contents/MacOS/") else { return false }
            return !ruta[r.upperBound...].contains("/")
        }
    }
}

extension ProductoIA {
    func firmadoPor(_ f: Firma) -> Bool { f.tipo == .desarrollador && autores.contains { f.autor.localizedCaseInsensitiveContains($0) } }
}

// MARK: - Detección general

enum TipoIA: String, Codable { case agente = "Agente", posible = "Posible agente", mcp = "Servidor MCP" }

/// `clave` identifica el programa o el script entre reinicios, para añadirlo o quitarlo a mano.
struct Deteccion: Equatable { var clave: String, nombre: String, tipo: TipoIA }

/// Lo que la persona añade o quita de la sección.
struct AjustesIA: Codable, Equatable {
    var nombres: [String: String] = [:], quitados: [String: String] = [:]
}

private let lanzadores: Set<String> = ["uv", "uvx", "docker", "npx", "bunx", "pipx"]
private let pistaMCP = #/(?i)(^|[\/@_.\-\s])mcp([\/_.\-\s@]|$)|modelcontextprotocol|fastmcp|mcp[_-]?server|server[_-]?mcp/#
private let pistaAgente = #/(?i)claude[_-]agent[_-]sdk|openai[_-]agents|langgraph|langchain|crewai|autogen|smolagents|pydantic[_-]ai|llama[_-]index|(^|\/)agents?\/[^\/]+\.(py|js|ts|mjs)$|(^|[\/_\-])agente?\.(py|js|ts|mjs)$/#

/// Empieza por «/», sin barras repetidas ni al final, y ningún tramo es «.» ni «..».
private func yaLimpia(_ r: String) -> Bool {
    var r = r
    return r.withUTF8 { u in
        guard u.count > 1, u[0] == 47, u[u.count - 1] != 47 else { return false }
        for i in 1..<u.count where u[i - 1] == 47 {
            if u[i] == 47 { return false }
            if u[i] == 46 { let j = i + 1; if j == u.count || u[j] == 47 || (u[j] == 46 && (j + 1 == u.count || u[j + 1] == 47)) { return false } }
        }
        return true
    }
}

/// Quita «.», «..» y barras repetidas sin mirar el disco: las carpetas protegidas harían esperar al permiso.
func rutaLimpia(_ r: String) -> String {
    if yaLimpia(r) { return r }
    var p: [Substring] = []
    for x in r.split(separator: "/") where x != "." { if x == ".." { _ = p.popLast() } else { p.append(x) } }
    return "/" + p.joined(separator: "/")
}

/// Un módulo («-m paquete.modulo») como el archivo que sería en la carpeta de trabajo.
private func archivoDeModulo(_ script: String, _ carpeta: () -> String) -> String? {
    script.hasPrefix("módulo ") ? rutaLimpia(carpeta() + "/" + script.dropFirst(7).replacingOccurrences(of: ".", with: "/") + ".py") : nil
}

/// El script o módulo que ejecuta un intérprete, con su ruta completa.
func scriptDe(_ args: [String], carpeta: () -> String) -> String? {
    var i = 1
    while i < args.count {
        let a = args[i]
        if a == "-m", i + 1 < args.count { return "módulo " + args[i + 1] }
        if a == "-c" || a == "-e" || a == "--eval" { return nil }
        if a.hasPrefix("-") { i += 1; continue }
        return rutaLimpia(a.hasPrefix("/") ? a : carpeta() + "/" + a)
    }
    return nil
}

/// Primero lo que decidió la persona, luego el catálogo y al final las pistas de la orden de arranque.
func detectarIA(_ ruta: String, _ nombre: String, _ f: Firma, _ aj: AjustesIA, args: () -> [String], carpeta: () -> String) -> Deteccion? {
    let interprete = esInterprete(ruta), lanzador = lanzadores.contains((ruta as NSString).lastPathComponent)
    let a = interprete || lanzador ? args() : [], script = interprete ? scriptDe(a, carpeta: carpeta) : nil
    var clave = script.map { "script|" + $0 } ?? "programa|" + identidad(ruta, nombre), corto = script.map { ($0 as NSString).lastPathComponent } ?? nombre
    // De los lanzadores y servidores se mira qué argumento da la pista; los textos con espacios no se miran.
    let sueltos = a.dropFirst().filter { !$0.hasPrefix("-") && !$0.contains(" ") && !$0.contains("=") && !$0.contains("://") }.prefix(6)
    let mcp = script.flatMap { $0.contains(pistaMCP) ? $0 : nil } ?? (lanzador ? sueltos.first { $0.contains(pistaMCP) } : nil)
        ?? (!interprete && !lanzador && !ruta.contains(".app/") && nombre.contains(pistaMCP) ? ruta : nil)
    if let mcp {
        if lanzador { clave = "script|" + limpiarPalabra(mcp) }
        // «server.py» no dice nada: se usa la parte de la ruta que nombra al servidor.
        let partes = mcp.split(separator: "/").map(String.init)
        corto = partes.last { $0.contains(pistaMCP) } ?? corto
    }
    // Lo que añadió la persona se reconoce también si se arranca como módulo o con un lanzador como uv.
    if aj.nombres[clave] == nil, !aj.nombres.isEmpty {
        let otras = [script.flatMap { archivoDeModulo($0, carpeta) }] + (lanzador ? sueltos.map { rutaLimpia($0.hasPrefix("/") ? $0 : carpeta() + "/" + $0) } : [])
        if let k = otras.compactMap({ $0.map { "script|" + $0 } }).first(where: { aj.nombres[$0] != nil }) { clave = k }
    }
    if aj.quitados[clave] != nil { return nil }
    if let n = aj.nombres[clave] { return Deteccion(clave: clave, nombre: n, tipo: mcp == nil && !clave.contains(pistaMCP) ? .agente : .mcp) }
    if let ia = reconocerIA(ruta, f, args: { a }) { return Deteccion(clave: clave, nombre: ia.nombre, tipo: .agente) }
    if mcp != nil { return Deteccion(clave: clave, nombre: limpiarPalabra(corto), tipo: .mcp) }
    if let script, script.contains(pistaAgente) { return Deteccion(clave: clave, nombre: limpiarPalabra(corto), tipo: .posible) }
    return nil
}

/// La clave de un proceso cualquiera, para añadirlo a mano.
func claveIA(_ p: Proceso) -> (clave: String, nombre: String) {
    let script = esInterprete(p.ruta) ? scriptDe(argumentosDe(p.pid), carpeta: { carpetaDeTrabajo(p.pid) }) : nil
    return script.map { ("script|" + $0, ($0 as NSString).lastPathComponent) } ?? ("programa|" + identidad(p.ruta, p.nombre), p.nombre)
}

// MARK: - Argumentos, sin claves

/// Solo los argumentos. El mismo bloque trae detrás las variables de entorno, que no se leen.
func interpretarArgumentos(_ b: [UInt8]) -> [String] {
    guard b.count > 4 else { return [] }
    let n = b.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    guard n > 0, n < 10_000, var i = b[4...].firstIndex(of: 0) else { return [] }
    while i < b.count, b[i] == 0 { i += 1 }
    var r: [String] = []
    while r.count < n, i < b.count {
        let fin = b[i...].firstIndex(of: 0) ?? b.count
        r.append(String(decoding: b[i..<fin], as: UTF8.self))
        i = fin + 1
    }
    return r
}

func argumentosDe(_ pid: Int) -> [String] {
    var mib = [CTL_KERN, KERN_PROCARGS2, Int32(pid)], n = 0
    guard sysctl(&mib, 3, nil, &n, nil, 0) == 0, n > 4 else { return [] }
    var b = [UInt8](repeating: 0, count: n)
    guard sysctl(&mib, 3, &b, &n, nil, 0) == 0 else { return [] }
    return interpretarArgumentos(Array(b.prefix(n)))
}

private let oculto = "•••"
private let palabrasClave = #/(?i)(key|token|secret|passw|pwd|auth|credential|bearer|cookie|session|clave|contrase|jwt|signature)/#
private let claveConocida = #/(sk-|sk_|pk_|rk_|gh[opsu]_|github_pat_|glpat-|xox[a-z]-|AKIA|ASIA|AIza|ya29\.|eyJ|hf_|npm_|dop_v1_|SG\.)[A-Za-z0-9_\-.\/+=]{6,}/#
private let tiraLarga = #/[A-Za-z0-9_\-+=]{24,}/#

private func limpiarPalabra(_ p: String) -> String {
    var s = p
    // En una dirección quedan el protocolo, el servidor y la ruta; usuario, contraseña y parámetros se quitan.
    if let r = s.firstMatch(of: #/([A-Za-z][A-Za-z0-9+.\-]*:\/\/)([^\/?#\s"']*)([^?#\s"']*)([?#][^\s"']*)?/#) {
        let servidor = String(r.2).components(separatedBy: "@").last ?? ""
        s.replaceSubrange(r.range, with: r.1 + (r.2.contains("@") ? oculto + "@" : "") + servidor + r.3 + (r.4 == nil ? "" : "?" + oculto))
    } else if let i = s.firstIndex(where: { $0 == "=" || $0 == ":" }), i != s.startIndex {
        let nombre = s[..<i], variable = nombre.wholeMatch(of: #/['"]?[A-Z][A-Z0-9_]*/#) != nil && s[i] == "="
        if variable || nombre.contains(palabrasClave) { return nombre + String(s[i]) + oculto }
    }
    s = s.replacing(claveConocida, with: oculto)
    return s.replacing(tiraLarga) { m in m.0.contains(where: \.isNumber) && m.0.contains(where: \.isLetter) ? oculto : String(m.0) }
}

/// Orden para enseñar en pantalla. Oculta claves y también los textos largos, que pueden ser parte de una conversación.
func ordenSinClaves(_ args: [String]) -> String {
    var r: [String] = [], taparSiguiente = false, esOrden = false
    let shell = ["sh", "bash", "zsh", "dash", "fish"].contains(((args.first ?? "") as NSString).lastPathComponent.replacingOccurrences(of: "-", with: ""))
    for (i, a) in args.enumerated() {
        if taparSiguiente { r.append(oculto); taparSiguiente = false; continue }
        if i > 0, a.hasPrefix("-") {
            let nombre = a.split(separator: "=", maxSplits: 1).first.map(String.init) ?? a
            let sensible = nombre.contains(palabrasClave) || ["-H", "-u", "--header", "--user", "-e", "--env"].contains(nombre)
            if a.contains("=") { r.append(sensible || a.contains(" ") ? nombre + "=" + oculto : nombre + "=" + limpiarPalabra(String(a.dropFirst(nombre.count + 1)))) } else {
                r.append(limpiarPalabra(a))
                taparSiguiente = sensible
                esOrden = shell && a.hasSuffix("c")
            }
        } else if i == 0 {
            r.append(a.contains(" ") && !a.hasPrefix("/") ? limpiarPalabra(String(a.split(separator: " ")[0])) : a)
        } else if a.contains(where: \.isWhitespace) {
            // El texto de `sh -c` es una orden y se limpia palabra por palabra; cualquier otro texto no se enseña.
            r.append(esOrden ? ordenSinClaves(a) : "[texto oculto]")
            esOrden = false
        } else { r.append(limpiarPalabra(a)) }
    }
    let t = r.joined(separator: " ")
    return t.count > 300 ? t.prefix(300) + "…" : t
}

/// Para una orden escrita en una sola línea. Lo que va entre comillas cuenta como un solo argumento, así una cabecera se tapa entera.
func ordenSinClaves(_ linea: String) -> String {
    var partes = [""], actual = "", comilla: Character?, hay = false
    for c in linea {
        if let q = comilla { if c == q { comilla = nil } else { actual.append(c) } }
        else if c == "'" || c == "\"" { comilla = c; hay = true }
        else if c.isWhitespace { if hay { partes.append(actual) }; actual = ""; hay = false }
        else { actual.append(c); hay = true }
    }
    if hay { partes.append(actual) }
    return ordenSinClaves(partes).trimmingCharacters(in: .whitespaces)
}

func carpetaDeTrabajo(_ pid: Int) -> String {
    var v = proc_vnodepathinfo()
    let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(Int32(pid), PROC_PIDVNODEPATHINFO, 0, &v, n) == n else { return "" }
    return withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

// MARK: - Árbol

/// Lo que hay que preguntar al kernel de un proceso relacionado con un agente. Solo está en memoria.
struct FichaIA { var producto: String?, tipo = TipoIA.agente, clave = "", orden = "", carpeta = "", esScript = false, firmado = false }

/// Lo que añadió la persona y ahora no tiene ningún proceso.
func agentesParados(_ aj: AjustesIA, _ e: Estado) -> [Deteccion] {
    let vivos = Set(e.agentes.map(\.claveIA))
    return aj.nombres.filter { !vivos.contains($0.key) }.map { Deteccion(clave: $0.key, nombre: $0.value, tipo: $0.key.contains(pistaMCP) ? .mcp : .agente) }.sorted { ($0.nombre, $0.clave) < ($1.nombre, $1.clave) }
}

struct NodoAgente: Identifiable {
    var id: Int { proceso.pid }
    let nivel: Int, proceso: Proceso, orden: String
    var agente: String?  // es otro agente, con su propia tarjeta
}

struct Agente: Identifiable {
    var id: String { "\(raiz.pid)|\(raiz.inicio)" }
    let producto: String, raiz: Proceso, carpeta: String, nodos: [NodoAgente], conexiones: [Conexion], puertos: [Puerto], v: Veredicto
    var tipo = TipoIA.agente, claveIA = "", usadoPor = ""
    /// Los procesos propios, sin los de otros agentes que haya lanzado.
    var procesos: [Proceso] { nodos.filter { $0.agente == nil }.map(\.proceso) }
    var otros: [String] { nodos.compactMap(\.agente) }
    var cpu: Double { procesos.reduce(0) { $0 + $1.cpu } }
    var mb: Double { procesos.reduce(0) { $0 + $1.mb } }
    var estado: String { raiz.parado ? "En pausa" : "En marcha" }
    var expuestos: [Puerto] { puertos.filter { $0.expuesto && $0.proto == "TCP" } }
    var clave: String { producto + "|" + identidad(raiz.ruta, raiz.nombre) }
}

/// Guarda los argumentos ya limpios de cada proceso, para no volver a leerlos en cada revisión.
final class LectorIA {
    private var datos: [String: (script: [String], orden: String)] = [:]
    /// Lo ya decidido de cada proceso. Se vuelve a mirar si cambia su programa, su firma o los ajustes. Si dependió de la carpeta de trabajo, que puede cambiar, no se recuerda.
    private var decididos: [String: (nombre: String, tipo: TipoIA, clave: String)?] = [:], ajustesDecididos: AjustesIA?
    func fichas(_ ps: [Proceso], _ aj: AjustesIA = AjustesIA()) -> [Int: FichaIA] {
        var usados: [String: (script: [String], orden: String)] = [:], r: [Int: FichaIA] = [:]
        func leer(_ p: Proceso) -> (script: [String], orden: String) {
            let k = "\(p.pid)|\(p.inicio)|\(p.ruta)"
            let x = usados[k] ?? datos[k] ?? { let a = argumentosDe(p.pid); return (Array(a.prefix(12)), ordenSinClaves(a)) }()
            usados[k] = (esInterprete(p.ruta) || lanzadores.contains(p.nombre) ? x.script : [], x.orden)
            return x
        }
        if ajustesDecididos != aj { ajustesDecididos = aj; decididos = [:] }
        var siguen = decididos
        siguen.removeAll(keepingCapacity: true)
        for p in ps where p.mio {
            let k = "\(p.pid)|\(p.inicio)|\(p.ruta)|\(p.firma.tipo.rawValue)|\(p.firma.autor)"
            var mirada = false
            let d0 = decididos[k] ?? detectarIA(p.ruta, p.nombre, p.firma, aj, args: { leer(p).script }, carpeta: { mirada = true; return carpetaDeTrabajo(p.pid) }).map { ($0.nombre, $0.tipo, $0.clave) }
            if !mirada { siguen[k] = .some(d0); if let x = datos["\(p.pid)|\(p.inicio)|\(p.ruta)"] { usados["\(p.pid)|\(p.inicio)|\(p.ruta)"] = x } }
            guard let d = d0 else { continue }
            let ia = productosIA.first { $0.nombre == d.nombre }
            r[p.pid] = FichaIA(producto: d.nombre, tipo: d.tipo, clave: d.clave, esScript: esInterprete(p.ruta), firmado: ia?.firmadoPor(p.firma) ?? true)
        }
        if !r.isEmpty {
            let hijos = Dictionary(grouping: ps, by: \.ppid)
            var cola = ps.filter { r[$0.pid] != nil }, vistos = Set<Int>()
            while let p = cola.popLast() {
                guard vistos.insert(p.pid).inserted else { continue }
                r[p.pid, default: FichaIA()].orden = p.mio ? leer(p).orden : ""
                if r[p.pid]?.producto != nil { r[p.pid]?.carpeta = carpetaDeTrabajo(p.pid) }
                cola += (hijos[p.pid] ?? []).filter { $0.pid != p.pid }
            }
        }
        datos = usados; decididos = siguen
        return r
    }
}

/// Cada proceso cuenta para el agente más cercano por encima de él, así que nada se suma dos veces.
func armarAgentes(_ e: Estado) -> [Agente] {
    guard e.fichas.contains(where: { $0.value.producto != nil }) else { return [] }
    let porPid = Dictionary(e.procesos.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    let hijos = Dictionary(grouping: e.procesos, by: \.ppid)
    func agenteEncima(_ p: Proceso) -> FichaIA? {
        var x = p.ppid, vueltas = 0
        while let q = porPid[x], vueltas < 100 { if let f = e.fichas[x], f.producto != nil { return f }; x = q.ppid; vueltas += 1; if x == q.pid { break } }
        return nil
    }
    let raices = Set(e.procesos.filter { p in 
        guard let f = e.fichas[p.pid], f.producto != nil else { return false }
        guard let g = agenteEncima(p) else { return true }
        // Un servidor MCP suele ser una cadena (npx, node, sh, node): cuenta como uno.
        return f.tipo == .agente ? f.producto != g.producto : f.tipo != g.tipo
    }.map(\.pid))
    return raices.compactMap { porPid[$0] }.map { raiz in
        let ficha = e.fichas[raiz.pid]!, producto = ficha.producto!
        var nodos: [NodoAgente] = [], vistos = Set<Int>()
        func bajar(_ p: Proceso, _ nivel: Int) {
            guard vistos.insert(p.pid).inserted, nivel < 60 else { return }
            let otro = nivel > 0 && raices.contains(p.pid) ? e.fichas[p.pid]?.producto : nil
            nodos.append(NodoAgente(nivel: nivel, proceso: p, orden: e.fichas[p.pid]?.orden ?? "", agente: otro))
            if otro == nil { for h in (hijos[p.pid] ?? []).sorted(by: { $0.pid < $1.pid }) { bajar(h, nivel + 1) } }
        }
        bajar(raiz, 0)
        let suyos = Set(nodos.filter { $0.agente == nil }.map(\.proceso.pid))
        var v = raiz.v
        if !v.marcado, v.clase > .conocido {
            if ficha.esScript { v = Veredicto(clase: .conocido, motivo: "Se reconoce por la ruta de su script. Los scripts no llevan firma, así que no se puede comprobar quién lo hizo.") }
            else if !ficha.firmado, raiz.firma.concluyente { v = Veredicto(clase: .conocido, motivo: "Está donde se instala \(producto), pero lo firma otro desarrollador.") }
        }
        if !v.marcado, ficha.tipo != .agente, v.clase > .conocido {
            v = Veredicto(clase: .conocido, motivo: ficha.tipo == .mcp ? "Es un servidor MCP: da herramientas a tus agentes. Comprueba que lo reconoces." : "Puede ser un agente, por el nombre o las piezas de su orden de arranque. No es seguro.")
        }
        return Agente(producto: producto, raiz: raiz, carpeta: ficha.carpeta, nodos: nodos, conexiones: e.conexiones.filter { suyos.contains($0.pid) },
                      puertos: e.puertos.filter { suyos.contains($0.pid) }, v: v,
                      tipo: ficha.tipo, claveIA: ficha.clave, usadoPor: agenteEncima(raiz)?.producto ?? e.mcp.first { ficha.tipo == .mcp && mismoMCP($0.nombre, ficha) }?.agente ?? "")
    }.sorted { ($0.producto, $0.raiz.pid) < ($1.producto, $1.raiz.pid) }
}

/// Relaciona un servidor en marcha con el nombre que tiene en la configuración de un agente.
private func mismoMCP(_ nombre: String, _ f: FichaIA) -> Bool {
    func normal(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    let n = normal(nombre)
    return n.count > 3 && normal(f.clave).contains(n)
}

// MARK: - Servidores MCP

struct ServidorMCP: Identifiable, Hashable {
    var id: String { agente + "|" + nombre + "|" + programa }
    let nombre: String, programa: String, agente: String
}

/// Solo declara el nombre y el programa: variables de entorno, cabeceras, argumentos y direcciones ni se decodifican.
private struct ConfigMCP: Decodable {
    struct Servidor: Decodable {
        let command: String?
        enum CodingKeys: CodingKey { case command }
        init(from d: Decoder) throws { command = try? d.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .command) }
    }
    struct Proyecto: Decodable { let mcpServers: [String: Servidor]? }
    let mcpServers: [String: Servidor]?, servers: [String: Servidor]?, projects: [String: Proyecto]?
}

private func programaMCP(_ command: String?) -> String { command.map { ordenSinClaves([$0]) } ?? "Servidor remoto (dirección no mostrada)" }

func interpretarMCP(json d: Data, agente: String) -> [ServidorMCP] {
    guard let c = try? JSONDecoder().decode(ConfigMCP.self, from: d) else { return [] }
    let grupos = [c.mcpServers, c.servers].compactMap { $0 } + (c.projects?.values.compactMap(\.mcpServers) ?? [])
    return Array(Set(grupos.flatMap { $0.map { ServidorMCP(nombre: limpiarPalabra($0.key), programa: programaMCP($0.value.command), agente: agente) } }))
}

/// Codex usa TOML: [mcp_servers.nombre] y dentro command = "…". Las tablas .env y demás se saltan.
func interpretarMCP(toml t: String, agente: String) -> [ServidorMCP] {
    var r: [String: String?] = [:], actual: String?
    for l in t.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if l.hasPrefix("[") {
            actual = l.wholeMatch(of: #/\[mcp_servers\.("[^"]+"|[^.\]"]+)\]\s*(#.*)?/#).map { String($0.1).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            if let a = actual { r[a] = .some(nil) }
        } else if let a = actual, let m = l.firstMatch(of: #/^command\s*=\s*["']([^"']*)["']/#) { r[a] = String(m.1) }
    }
    return r.map { ServidorMCP(nombre: limpiarPalabra($0.key), programa: programaMCP($0.value), agente: agente) }
}

private let configsMCP: [(String, String)] = {
    let app = "/Library/Application Support/"
    return [("Claude Code", "/.claude.json"), ("Claude", app + "Claude/claude_desktop_config.json"), ("Gemini CLI", "/.gemini/settings.json"),
                 ("Antigravity", "/.gemini/config/mcp_config.json"), ("Antigravity", "/.gemini/antigravity/mcp_config.json"), ("Antigravity", "/.gemini/antigravity-ide/mcp_config.json"),
                 ("Antigravity", "/.gemini/antigravity-cli/mcp_config.json"), ("Cursor", "/.cursor/mcp.json"), ("Windsurf", "/.codeium/windsurf/mcp_config.json"),
                 ("VS Code (Copilot)", app + "Code/User/mcp.json"), ("GitHub Copilot CLI", "/.copilot/mcp-config.json"), ("LM Studio", "/.lmstudio/mcp.json")]
}()
func selloDeMCP(casa: String = NSHomeDirectory()) -> String { sello(configsMCP.map { casa + $0.1 } + [casa + "/.codex/config.toml"]) }
func leerMCP(casa: String = NSHomeDirectory()) -> [ServidorMCP] {
    var r = configsMCP.flatMap { a, f in FileManager.default.contents(atPath: casa + f).map { interpretarMCP(json: $0, agente: a) } ?? [] }
    if let d = FileManager.default.contents(atPath: casa + "/.codex/config.toml") { r += interpretarMCP(toml: String(decoding: d, as: UTF8.self), agente: "Codex") }
    return Array(Set(r)).sorted { ($0.agente, $0.nombre, $0.programa) < ($1.agente, $1.nombre, $1.programa) }
}

// MARK: - Avisos

/// Asuntos propios de los agentes. El primer agente visto se avisa aparte, como novedad.
func hallazgosDeAgentes(_ e: Estado) -> [Hallazgo] {
    var r: [String: Hallazgo] = [:]
    for a in e.agentes {
        for p in a.expuestos where !p.v.marcado {
            let id = "agente-puerto:\(a.clave)|\(p.puerto < 49152 ? String(p.puerto) : "variable")"
            r[id] = Hallazgo(id: id, nivel: .media, titulo: "\(a.producto) tiene el puerto \(p.puerto) abierto a la red", detalle: p.ruta,
                             consejo: "Otros equipos de tu red pueden intentar usar ese agente. Si no lo necesitas, configúralo para que escuche solo en este Mac.", clave: p.claveMarca)
        }
        for n in a.nodos where n.nivel > 0 && n.agente == nil && n.proceso.v.clase == .sospechoso {
            let id = "agente-rojo:\(a.producto)|\(identidad(n.proceso.ruta, n.proceso.nombre))"
            r[id] = Hallazgo(id: id, nivel: .alta, titulo: "\(a.producto) ha lanzado un programa sospechoso: \(n.proceso.nombre)", detalle: n.proceso.ruta,
                             consejo: n.proceso.v.motivo + " Si el agente estaba compilando o probando algo tuyo, puede ser normal.", clave: n.proceso.claveMarca)
        }
    }
    return Array(r.values)
}

// MARK: - Vista

struct VistaAgentes: View {
    @EnvironmentObject var m: Modelo
    let q: String
    var body: some View {
        VStack(spacing: 0) {
            Picker("Ver", selection: m.filtro("Agentes")) { ForEach(["Agentes", "Conexiones con API"], id: \.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.vertical, 10)
            if m.recorrido.actual.filtro == "Conexiones con API" { VistaAPI(q: q) } else { lista }
        }
    }
    private var lista: some View {
        let e = m.estado
        let proyecto = e.inventario.deProyecto
        let agentes = e.agentes.filter { a in
            (m.recorrido.actual.color ?? a.v.clase) == a.v.clase && (coincide(q, a.producto, a.carpeta, a.raiz.ruta) || a.nodos.contains { coincide(q, $0.proceso.nombre, $0.orden) })
        }
        let mcp = e.mcp.filter { coincide(q, $0.nombre, $0.programa, $0.agente) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Agentes y herramientas de IA en marcha, reconocidos por su ruta y su firma. Cada uno suma los procesos que ha lanzado.").foregroundStyle(.secondary)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                if agentes.isEmpty {
                    Text(e.actualizado == nil ? "Haciendo la primera revisión…" : e.agentes.isEmpty ? "No hay ningún agente de IA conocido en marcha." : "Ningún agente coincide con el filtro.")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16).modifier(Panel())
                }
                ForEach(e.inventario.grupos) { g in
                    VistaGrupo(g: g)
                    ForEach(agentes.filter { proyecto[$0.raiz.pid] == g.inv.proyecto }) { TarjetaAgente(a: $0) }
                }
                if !e.inventario.grupos.isEmpty { Text("Otros agentes").font(.headline).padding(.horizontal, 4).accessibilityAddTraits(.isHeader) }
                ForEach(agentes.filter { $0.tipo == .agente && proyecto[$0.raiz.pid] == nil }) { TarjetaAgente(a: $0) }
                grupo("Servidores MCP en marcha", "Un agente los abre cuando los necesita, así que pueden aparecer y desaparecer.", agentes.filter { $0.tipo == .mcp && proyecto[$0.raiz.pid] == nil })
                grupo("Posibles agentes", "Detectados por su orden de arranque. Si uno no lo es, quítalo con ⋯.", agentes.filter { $0.tipo == .posible && proyecto[$0.raiz.pid] == nil })
                ForEach(agentesParados(m.agentesManuales, e).filter { coincide(q, $0.nombre, $0.clave) }, id: \.clave) { x in
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz").foregroundStyle(.secondary).accessibilityHidden(true)
                        Celda(texto: x.nombre, sub: x.clave.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "")
                        Spacer()
                        if x.tipo != .agente { Text(x.tipo.rawValue).foregroundStyle(.secondary) }
                        Text(e.actualizado == nil ? "Comprobando…" : "No está en marcha").foregroundStyle(.secondary)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                }
                BloqueInventarios()
                Bloque("Añadir o quitar a mano") { Button("Añadir programa o script…") { m.elegirAgente() } } contenido: {
                    Text("También puedes añadir un proceso en marcha desde Procesos, con ⋯ > Seguir como agente.").foregroundStyle(.secondary)
                    ForEach((m.agentesManuales.nombres.map { ($0.key, $0.value, true) } + m.agentesManuales.quitados.map { ($0.key, $0.value, false) }).sorted { ($0.1, $0.0) < ($1.1, $1.0) }, id: \.0) { x in
                        HStack(spacing: 10) {
                            Celda(texto: x.1, sub: (x.2 ? "Añadido por ti. " : "Quitado por ti. ") + (x.0.split(separator: "|", maxSplits: 1).last.map(String.init) ?? ""))
                            Spacer()
                            Button(x.2 ? "Dejar de seguir" : "Volver a mostrar") { m.seguirAgente(x.0, x.1, nil) }
                        }
                    }
                }
                Bloque("Servidores MCP configurados") { Text("\(mcp.count)").foregroundStyle(.secondary).monospacedDigit() } contenido: {
                    Text("Programas que tus agentes pueden usar como herramientas. Solo se lee el nombre y el programa: ni claves, ni variables, ni direcciones.")
                        .font(.caption).foregroundStyle(.secondary)
                    if mcp.isEmpty { Text("No hay ninguno en los archivos de configuración conocidos.").foregroundStyle(.secondary) }
                    ForEach(mcp) { s in
                        HStack(spacing: 12) {
                            Celda(texto: s.nombre, sub: s.programa)
                            Spacer()
                            Text(s.agente).foregroundStyle(.secondary)
                        }
                    }
                }
                Bloque("Lo que esta sección no ve") { EmptyView() } contenido: {
                    Text("""
                        • Qué archivos lee o cambia un agente, ni qué le pides o te responde.
                        • Los agentes que viven dentro de otra app, como Copilot en Visual Studio Code, o en la nube.
                        • Los programas que un agente deja sueltos: aparecen en Procesos, pero no en su árbol.
                        • Los servidores MCP definidos dentro de la carpeta de un proyecto.
                        """).foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
    }
    @ViewBuilder private func grupo(_ t: String, _ nota: String, _ x: [Agente]) -> some View {
        if !x.isEmpty {
            Bloque(t) { Text("\(x.count)").foregroundStyle(.secondary) } contenido: { Text(nota).foregroundStyle(.secondary) }
            ForEach(x) { TarjetaAgente(a: $0) }
        }
    }
}

extension Modelo {
    /// true añade, false quita, nil vuelve a lo automático.
    func seguirAgente(_ clave: String, _ nombre: String, _ si: Bool?) {
        agentesManuales.nombres[clave] = si == true ? nombre : nil
        agentesManuales.quitados[clave] = si == false ? nombre : nil
        motor.ajustarAgentes(agentesManuales)
    }
    func elegirAgente() {
        let p = NSOpenPanel()
        p.message = "Elige la app, el programa o el script de tu agente."
        p.prompt = "Añadir"
        p.treatsFilePackagesAsDirectories = false
        guard p.runModal() == .OK, let u = p.url else { return }
        let script = ["py", "js", "ts", "mjs", "cjs"].contains(u.pathExtension.lowercased())
        seguirAgente(script ? "script|" + u.path : "programa|" + identidad(u.path, u.lastPathComponent), u.deletingPathExtension().lastPathComponent, true)
    }
}

struct TarjetaAgente: View {
    @EnvironmentObject var m: Modelo
    let a: Agente
    @EstadoLocal private var arbol: Bool
    @EstadoLocal private var red: Bool
    init(a: Agente, abierta: Bool = false) { self.a = a; _arbol = EstadoLocal(initialValue: abierta); _red = EstadoLocal(initialValue: abierta) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Etiqueta(v: a.v)
                Text(a.producto).font(.headline).accessibilityAddTraits(.isHeader)
                if a.tipo != .agente { Text(a.tipo.rawValue).foregroundStyle(.secondary) }
                Text(a.estado).foregroundStyle(a.raiz.parado ? Color.orange : .secondary)
                Spacer()
                BotonAcciones { entradas(a, m.estado) } marcar: { MenuMarcar.color([a.raiz], m) }
            }
            Text(a.v.motivo + (a.usadoPor.isEmpty ? a.tipo == .mcp ? " No se sabe qué agente lo usa." : "" : a.tipo == .mcp ? " Lo usa \(a.usadoPor)." : " Lo abrió \(a.usadoPor).")).font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .topLeading)], alignment: .leading, spacing: 10) {
                dato("Activo desde hace", a.raiz.tiempo)
                dato("CPU, % del Mac", enDelMac(a.cpu))
                dato("Memoria", enMB(a.mb))
                dato("Procesos", "\(a.procesos.count)")
                dato("Conexiones", "\(a.conexiones.count)")
                dato("Puertos", a.puertos.isEmpty ? "Ninguno" : "\(a.puertos.count)" + (a.expuestos.isEmpty ? ", solo este Mac" : ", abierto a la red"))
            }
            Celda(texto: "Carpeta de trabajo: " + (a.carpeta.isEmpty ? "no disponible" : (a.carpeta as NSString).abbreviatingWithTildeInPath),
                  sub: a.raiz.ruta + (a.raiz.firma.autor.isEmpty ? "" : ". " + a.raiz.firma.autor))
            if a.nodos.count > 1 {
                DisclosureGroup("Árbol de procesos (\(a.nodos.count))", isExpanded: $arbol) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(a.nodos.prefix(150)) { n in
                            HStack(spacing: 6) {
                                Punto(clase: n.proceso.v.clase)
                                Celda(texto: n.agente.map { "\($0) (tiene su propia tarjeta)" } ?? n.proceso.nombre, sub: n.orden)
                                Spacer()
                                Text(verbatim: "PID \(n.proceso.pid)").foregroundStyle(.secondary).monospacedDigit()
                                Text(n.proceso.textoMemoria).foregroundStyle(.secondary).monospacedDigit().frame(width: 90, alignment: .trailing)
                                BotonAcciones { entradas(n.proceso, m.estado) } marcar: { MenuMarcar.color([n.proceso], m) }
                            }
                            .padding(.leading, CGFloat(min(n.nivel, 8)) * 18)
                        }
                        if a.nodos.count > 150 { Text("Y \(a.nodos.count - 150) más, en Procesos.").foregroundStyle(.secondary) }
                    }
                    .padding(.top, 6)
                }
            }
            if !a.conexiones.isEmpty || !a.puertos.isEmpty {
                DisclosureGroup("Conexiones y puertos (\(a.conexiones.count + a.puertos.count))", isExpanded: $red) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(a.puertos) { p in
                            HStack(spacing: 6) { Punto(clase: p.v.clase); Celda(texto: "Puerto \(p.puerto) \(p.proto)", sub: p.programa); Spacer(); Text(p.acceso).foregroundStyle(.secondary) }
                        }
                        ForEach(a.conexiones.sorted { ($0.destino, $0.id) < ($1.destino, $1.id) }.prefix(100)) { c in
                            HStack(spacing: 6) {
                                Punto(clase: c.v.clase)
                                Celda(texto: (c.pareja.isEmpty ? c.destino : c.pareja) + ":" + String(c.puerto), sub: c.programa)
                                Spacer()
                                Text(c.direccion + ", " + c.textoAlcance).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }
    private func dato(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(t).font(.caption).foregroundStyle(.secondary); Text(verbatim: v).monospacedDigit() }
    }
}
