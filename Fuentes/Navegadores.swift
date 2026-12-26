import Foundation
import SQLite3

let soporte = NSHomeDirectory() + "/Library/Application Support/"
let chromium = [("Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge"), ("Brave", "BraveSoftware/Brave-Browser"),
                        ("Vivaldi", "Vivaldi"), ("Arc", "Arc/User Data"), ("Opera", "com.operasoftware.Opera"), ("Chromium", "Chromium")]

private let rastreadores: Set<String> = Set("""
    doubleclick.net googlesyndication.com googleadservices.com google-analytics.com adnxs.com criteo.com criteo.net \
    taboola.com outbrain.com scorecardresearch.com quantserve.com rubiconproject.com pubmatic.com openx.net \
    casalemedia.com adsrvr.org demdex.net everesttech.net bluekai.com krxd.net rlcdn.com mathtag.com amazon-adsystem.com \
    bidswitch.net smartadserver.com sharethis.com addthis.com hotjar.com mixpanel.com clarity.ms ads.linkedin.com \
    analytics.tiktok.com ads.twitter.com moatads.com media.net 3lift.com id5-sync.com adform.net agkn.com turn.com \
    tapad.com sitescout.com yieldmo.com contextweb.com crwdcntrl.net lijit.com sharethrough.com teads.tv 33across.com \
    gumgum.com indexww.com liadm.com zemanta.com exelator.com eyeota.net dotomi.com stackadapt.com simpli.fi \
    semasio.net zeotap.com adsymptotic.com branch.io appsflyer.com
    """.split(whereSeparator: \.isWhitespace).map(String.init))

func esRastreador(_ dominio: String) -> Bool {
    let partes = dominio.lowercased().split(separator: ".")
    return partes.indices.contains { rastreadores.contains(partes[$0...].joined(separator: ".")) }
}

struct FilaCookie { var sitio: String, nombre: String, caduca: Date?, https: Bool, oculta: Bool }

/// Lee solo columnas descriptivas, en modo de solo lectura y sin copiar la base.
private func consultar(_ ruta: String, _ sql: String, fecha: (Int64) -> Date?) throws -> [FilaCookie] {
    var mensaje = "no se pudo abrir"
    let permitidos = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#%"))
    let segura = ruta.addingPercentEncoding(withAllowedCharacters: permitidos) ?? ruta
    for extra in ["", "&immutable=1"] {  // el segundo intento sirve si el navegador tiene la base bloqueada
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2("file:\(segura)?mode=ro\(extra)", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              sqlite3_busy_timeout(db, 500) == SQLITE_OK, sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            if let db { mensaje = String(cString: sqlite3_errmsg(db)) }
            continue
        }
        func texto(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
        var res: [FilaCookie] = [], paso = sqlite3_step(st)
        while paso == SQLITE_ROW {
            res.append(FilaCookie(sitio: texto(0), nombre: texto(1), caduca: fecha(sqlite3_column_int64(st, 2)),
                                  https: sqlite3_column_int(st, 3) != 0, oculta: sqlite3_column_int(st, 4) != 0))
            paso = sqlite3_step(st)
        }
        if paso == SQLITE_DONE { return res }
        mensaje = String(cString: sqlite3_errmsg(db))
    }
    throw Fallo(mensaje)
}

/// Formato Cookies.binarycookies de Safari. Se salta el valor de cada cookie.
func interpretarSafari(_ b: [UInt8]) throws -> [FilaCookie] {
    let mal = Fallo("formato desconocido")
    func u32(_ i: Int, grande: Bool = false) throws -> Int {
        guard i >= 0, i + 4 <= b.count else { throw mal }
        let n = (0..<4).reduce(0) { $0 | Int(b[i + $1]) << (8 * (grande ? 3 - $1 : $1)) }
        return n
    }
    func texto(_ i: Int) throws -> String {
        guard i >= 0, i < b.count, let fin = b[i...].firstIndex(of: 0) else { throw mal }
        return String(decoding: b[i..<fin], as: UTF8.self)
    }
    guard b.count >= 8, Array(b[0..<4]) == Array("cook".utf8) else { throw mal }
    let paginas = try u32(4, grande: true)
    guard paginas <= b.count / 4 else { throw mal }
    var pos = 8 + 4 * paginas, res: [FilaCookie] = []
    for p in 0..<paginas {
        let n = try u32(pos + 4)
        guard n <= b.count / 4 else { throw mal }
        for k in 0..<n {
            let c = pos + (try u32(pos + 8 + 4 * k)), marcas = try u32(c + 8)
            guard c + 48 <= b.count else { throw mal }
            let bits = (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[c + 40 + $1]) << (8 * UInt64($1)) }
            let seg = Double(bitPattern: bits)
            res.append(FilaCookie(sitio: try texto(c + (try u32(c + 16))), nombre: try texto(c + (try u32(c + 20))),
                                  caduca: seg.isFinite && seg > 0 ? Date(timeIntervalSinceReferenceDate: seg) : nil,
                                  https: marcas & 1 != 0, oculta: marcas & 4 != 0))
        }
        pos += try u32(8 + 4 * p, grande: true)
    }
    return res
}

private func perfiles(_ base: String) -> [(String, String)] {
    let fm = FileManager.default
    let hijos = ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted()
        .filter { fm.fileExists(atPath: "\(base)/\($0)/Preferences") }.map { ($0, "\(base)/\($0)") }
    return [("Principal", base)] + hijos
}

/// Navegadores instalados cuya carpeta macOS no deja abrir a esta app. Sin esto parecería que no tienen cookies ni extensiones.
func navegadoresCerrados(_ lista: [(String, String)] = chromium.map { ($0.0, soporte + $0.1) } + [("Firefox", soporte + "Firefox/Profiles")]) -> [String] {
    lista.filter { _, ruta in
        guard let d = opendir(ruta) else { return errno == EPERM || errno == EACCES }
        closedir(d)
        return false
    }.map(\.0)
}
func notaSinLeer(_ n: [String]) -> String {
    n == [esperandoPermiso] ? "macOS está esperando a que respondas un aviso de permiso. Hasta entonces no se ven las cookies ni las extensiones."
        : "No se ven las cookies ni las extensiones de \(n.joined(separator: ", ")): macOS no deja leer sus datos. Si quieres verlas, da a esta app Acceso total al disco."
}
let esperandoPermiso = "?"

struct LecturaNavegadores { var cookies: [Cookie]?, avisos: [String] = [], extensiones: [Extension_]?, sinLeer: [String] = [], selloCookies = "", selloExtensiones = "" }
/// Relee solo lo que cambió desde la lectura anterior.
func leerNavegadores(safari: Bool, antes: (cookies: String, extensiones: String), repetir: Bool) -> LecturaNavegadores {
    let hora = "|\(Int(Date().timeIntervalSince1970 / 3600))"
    var r = LecturaNavegadores()
    r.sinLeer = navegadoresCerrados()
    let nota = r.sinLeer.joined(separator: ",")
    r.selloCookies = selloDeCookies() + "\(safari)" + nota + hora
    r.selloExtensiones = selloDeExtensiones() + nota + hora
    if r.selloCookies != antes.cookies || repetir { let c = leerCookies(conSafari: safari); r.cookies = c.0; r.avisos = c.1 }
    if r.selloExtensiones != antes.extensiones { r.extensiones = leerExtensiones() }
    return r
}

/// Los archivos que cambian cuando un navegador guarda una cookie, contando su registro de escritura.
func selloDeCookies() -> String {
    let bases = chromium.flatMap { perfiles(soporte + $0.1) }.flatMap { ["\($0.1)/Network/Cookies", "\($0.1)/Cookies"] } + ((try? FileManager.default.contentsOfDirectory(atPath: soporte + "Firefox/Profiles")) ?? []).map { soporte + "Firefox/Profiles/\($0)/cookies.sqlite" }
    return sello(bases.flatMap { [$0, $0 + "-wal"] } + [NSHomeDirectory() + "/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"].filter { _ in UserDefaults.standard.bool(forKey: "safari") })
}
func selloDeExtensiones() -> String {
    sello(chromium.flatMap { perfiles(soporte + $0.1) }.flatMap { p in [p.1 + "/Extensions"] + ((try? FileManager.default.contentsOfDirectory(atPath: p.1 + "/Extensions")) ?? []).sorted().map { p.1 + "/Extensions/" + $0 } })
}

func leerCookies(conSafari: Bool) -> ([Cookie], [String]) {
    var res: [Cookie] = [], avisos: [String] = []
    let fm = FileManager.default
    func agregar(_ nav: String, _ perfil: String, _ filas: [FilaCookie]) {
        for f in filas {
            let sitio = f.sitio.hasPrefix(".") ? String(f.sitio.dropFirst()) : f.sitio
            res.append(Cookie(id: "\(nav)|\(perfil)|\(f.sitio)|\(f.nombre)|\(res.count)", navegador: nav, perfil: perfil, sitio: sitio,
                              nombre: f.nombre, caduca: f.caduca, soloHTTPS: f.https, ocultaAScripts: f.oculta, rastreo: esRastreador(sitio)))
        }
    }
    func intentar(_ nav: String, _ perfil: String, _ fn: () throws -> [FilaCookie]) {
        do { agregar(nav, perfil, try fn()) } catch { avisos.append("\(nav) (\(perfil)): no se pudieron leer las cookies. \(error.localizedDescription)") }
    }
    for (nav, rel) in chromium {
        for (perfil, p) in perfiles(soporte + rel) {
            guard let f = ["/Network/Cookies", "/Cookies"].map({ p + $0 }).first(where: fm.fileExists(atPath:)) else { continue }
            intentar(nav, perfil) {
                try consultar(f, "SELECT host_key, name, expires_utc, is_secure, is_httponly FROM cookies") {
                    $0 == 0 ? nil : Date(timeIntervalSince1970: Double($0) / 1e6 - 11_644_473_600)
                }
            }
        }
    }
    let ff = soporte + "Firefox/Profiles"
    for perfil in (try? fm.contentsOfDirectory(atPath: ff)) ?? [] where fm.fileExists(atPath: "\(ff)/\(perfil)/cookies.sqlite") {
        intentar("Firefox", perfil) {
            try consultar("\(ff)/\(perfil)/cookies.sqlite", "SELECT host, name, expiry, isSecure, isHttpOnly FROM moz_cookies") {
                $0 == 0 ? nil : Date(timeIntervalSince1970: $0 > 100_000_000_000 ? Double($0) / 1000 : Double($0))
            }
        }
    }
    if conSafari {
        let f = NSHomeDirectory() + "/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"
        do {
            agregar("Safari", "Principal", try interpretarSafari([UInt8](try Data(contentsOf: URL(fileURLWithPath: f)))))
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            avisos.append("Safari: no hay cookies guardadas.")
        } catch let e as CocoaError where e.code == .fileReadNoPermission {
            avisos.append("Safari: macOS protege sus cookies. Hace falta dar a esta app Acceso total al disco.")
        } catch {
            avisos.append("Safari: no se pudieron leer las cookies. \(error.localizedDescription)")
        }
    }
    return (res, avisos)
}

func leerExtensiones() -> [Extension_] {
    let fm = FileManager.default
    func json(_ ruta: String) -> [String: Any]? {
        guard let d = fm.contents(atPath: ruta) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
    var res: [Extension_] = []
    for (nav, rel) in chromium {
        for (perfil, p) in perfiles(soporte + rel) {
            for clave in (try? fm.contentsOfDirectory(atPath: p + "/Extensions")) ?? [] {
                let dir = "\(p)/Extensions/\(clave)"
                let versiones = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { fm.fileExists(atPath: "\(dir)/\($0)/manifest.json") }
                guard let v = versiones.max(by: { $0.compare($1, options: .numeric) == .orderedAscending }),
                      let m = json("\(dir)/\(v)/manifest.json") else { continue }
                var nombre = m["name"] as? String ?? clave
                if nombre.hasPrefix("__MSG_"), nombre.hasSuffix("__") {
                    let k = nombre.dropFirst(6).dropLast(2).lowercased()
                    for idioma in [m["default_locale"] as? String ?? "en", "en"] {
                        let t = json("\(dir)/\(v)/_locales/\(idioma)/messages.json")?.first { $0.key.lowercased() == k }
                        if let texto = (t?.value as? [String: Any])?["message"] as? String { nombre = texto; break }
                    }
                }
                let permisos = (m["permissions"] as? [Any] ?? []).compactMap { $0 as? String }
                let sitios = (m["host_permissions"] as? [String] ?? [])
                    + (m["content_scripts"] as? [[String: Any]] ?? []).flatMap { $0["matches"] as? [String] ?? [] }
                let amplios: Set<String> = ["<all_urls>", "*://*/*", "https://*/*", "http://*/*"]
                res.append(Extension_(navegador: nav, perfil: perfil, clave: clave, nombre: nombre, version: m["version"] as? String ?? "",
                                      todosLosSitios: !amplios.isDisjoint(with: permisos + sitios),
                                      permisos: permisos.filter { !$0.contains("/") && $0 != "<all_urls>" }.sorted().joined(separator: ", ")))
            }
        }
    }
    return res
}
