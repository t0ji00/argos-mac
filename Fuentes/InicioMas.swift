import Foundation

// Lo que las apps llevan dentro para arrancar solas y las extensiones del sistema. Todo se lee de archivos que cualquiera puede leer:
// las herramientas de macOS que lo cuentan mejor piden la contraseña de administrador, y Argos no la pide por mirar.

let tipoDeApp = "Ayudante de una app", tipoExtension = "Extensión del sistema"
extension ItemInicio {
    var deApp: Bool { tipo == tipoDeApp }
    var esExtension: Bool { tipo == tipoExtension }
}

private func apps(_ carpetas: [String]) -> [String] {
    carpetas.flatMap { c in ((try? FileManager.default.contentsOfDirectory(atPath: c)) ?? []).sorted().filter { $0.hasSuffix(".app") }.map { c + "/" + $0 } }
}
let carpetasDeApps = ["/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
func nacidoEl(_ r: String) -> Date? {
    var s = stat()
    guard lstat(r, &s) == 0, s.st_birthtimespec.tv_sec > 0 else { return nil }
    return Date(timeIntervalSince1970: Double(s.st_birthtimespec.tv_sec))
}

/// Que una app lleve un ayudante no significa que esté activado: eso solo lo sabe macOS. `activos` son los que launchd tiene cargados en tu sesión.
func leerInicioDeApps(_ carpetas: [String] = carpetasDeApps, activos: Set<String>) -> [ItemInicio] {
    var r: [ItemInicio] = []
    let fm = FileManager.default
    for a in apps(carpetas) where !enCarpetaProtegida(a) && a != Bundle.main.bundlePath {
        let base = a + "/Contents/Library/", nombre = ((a as NSString).lastPathComponent as NSString).deletingPathExtension
        for c in ["LaunchAgents", "LaunchDaemons"] {
            for f in ((try? fm.contentsOfDirectory(atPath: base + c)) ?? []).sorted() where f.hasSuffix(".plist") {
                let ruta = base + c + "/" + f
                guard let d = try? Data(contentsOf: URL(fileURLWithPath: ruta)), d.count < 1_000_000 else { continue }
                var i = interpretarAgente(d, archivo: ruta, tipo: tipoDeApp)
                // Aquí el programa puede ir escrito a partir de la app.
                if let p = ((try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any])?["BundleProgram"] as? String {
                    i = ItemInicio(archivo: ruta, tipo: tipoDeApp, etiqueta: i.etiqueta, programa: a + "/" + p, orden: a + "/" + p, interprete: i.interprete)
                }
                i.estado = nombre + ". " + (activos.contains(i.etiqueta) ? "Activo ahora" : c == "LaunchDaemons" ? "Es del sistema: no se sabe si está activo" : "No está activo ahora")
                r.append(i)
            }
        }
        for f in ((try? fm.contentsOfDirectory(atPath: base + "LoginItems")) ?? []).sorted() where f.hasSuffix(".app") {
            let ruta = base + "LoginItems/" + f, info = NSDictionary(contentsOfFile: ruta + "/Contents/Info.plist"), id = info?["CFBundleIdentifier"] as? String ?? f
            let p = ruta + "/Contents/MacOS/" + (info?["CFBundleExecutable"] as? String ?? (f as NSString).deletingPathExtension)
            var i = ItemInicio(archivo: ruta, tipo: tipoDeApp, etiqueta: (f as NSString).deletingPathExtension, programa: p, orden: p, interprete: false)
            i.estado = nombre + ". " + (activos.contains { $0 == id || $0.contains(id) } ? "Activo ahora" : "No está activo ahora")
            r.append(i)
        }
    }
    return r
}
/// Etiquetas cargadas en tu sesión: «PID estado etiqueta» por línea.
func interpretarLaunchctl(_ s: String) -> Set<String> { Set(s.split(separator: "\n").dropFirst().compactMap { $0.split(separator: "\t").last.map(String.init) }) }

func interpretarExtensiones(_ d: Data, archivo: String) -> [ItemInicio] {
    guard let x = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] else { return [] }
    return (x["extensions"] as? [[String: Any]] ?? []).compactMap { e in
        guard let id = e["identifier"] as? String, let estado = e["state"] as? String else { return nil }
        if estado.hasPrefix("terminated") { return nil }  // se está quitando
        let u = ((e["stagedBundleURL"] as? [String: Any])?["relative"] as? String).flatMap(URL.init(string:))?.path ?? e["originPath"] as? String ?? ""
        let app = (((e["container"] as? [String: Any])?["bundlePath"] as? String ?? "") as NSString).lastPathComponent, ejecuta = u.isEmpty ? "" : (u.hasSuffix("/") ? String(u.dropLast()) : u)
        let clase = (e["categories"] as? [String] ?? []).map { ["com.apple.system_extension.network_extension": "red", "com.apple.system_extension.endpoint_security": "seguridad", "com.apple.system_extension.cmio": "cámara", "com.apple.system_extension.driver_extension": "controlador"][$0] ?? "otra" }.joined(separator: ", ")
        var i = ItemInicio(archivo: archivo, tipo: tipoExtension, etiqueta: id, programa: ejecuta, orden: ejecuta, interprete: false)
        i.estado = (app.isEmpty ? "" : (app as NSString).deletingPathExtension + ". ") + "De \(clase). " + (["activated_enabled": "Activa", "activated_waiting_for_user": "Espera tu permiso", "activated_disabled": "Desactivada"][estado] ?? "Estado: " + estado.replacingOccurrences(of: "_", with: " "))
        i.desde = ejecuta.isEmpty ? nil : nacidoEl(ejecuta)
        return i
    }
}
let archivoExtensiones = "/Library/SystemExtensions/db.plist"
func leerExtensionesSistema() -> [ItemInicio] { (try? Data(contentsOf: URL(fileURLWithPath: archivoExtensiones))).map { interpretarExtensiones($0, archivo: archivoExtensiones) } ?? [] }
