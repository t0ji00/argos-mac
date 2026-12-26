// Compila la app y la deja en ~/Applications. Uso: swift construir.swift [--adhoc] [--sin-instalar | --firmar | --guardar | --instalar | --retirar-vieja | --solo-comprobar]
// Se firma con tu certificado, que se busca por la huella escrita en firma-local.txt. Lo crea crear-firma.swift y no se comparte.
// Sin certificado, --adhoc usa una firma sin identidad: funciona, pero macOS olvida los permisos de la app cada vez que se vuelve a compilar.
// Por pasos: --sin-instalar compila y prueba; --firmar firma esa misma copia; --instalar la pone en su sitio con Argos ya cerrado. Sin nada, los tres.
// Firmar usa la clave del llavero: macOS pregunta cada vez. --sin-instalar compila y prueba, sin firmar.
// --guardar deja en anterior/ la app instalada en un zip comprobado, con sus datos y ajustes, para poder volver atrás. En zip y no suelta: si no, Spotlight enseña todas las copias.
import Foundation

let raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent(), fm = FileManager.default
func correr(_ ruta: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ruta)
    p.arguments = args
    do { try p.run() } catch { print("No se pudo ejecutar \(ruta): \(error)"); exit(1) }
    p.waitUntilExit()
    if p.terminationStatus != 0 { print("Falló: \(ruta)"); exit(1) }
}
func leer(_ ruta: String, _ args: [String]) -> String {
    let p = Process(), s = Pipe()
    p.executableURL = URL(fileURLWithPath: ruta); p.arguments = args; p.standardOutput = s; p.standardError = s
    do { try p.run() } catch { return "" }
    let d = s.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}
let sinInstalar = CommandLine.arguments.contains("--sin-instalar")
let adhoc = CommandLine.arguments.contains("--adhoc")
// La identidad se busca por su huella exacta. Si falta, se para: la firma sin identidad solo se usa si se pide.
let huella = ((try? String(contentsOf: raiz.appendingPathComponent("firma-local.txt"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
guard adhoc || sinInstalar || huella.range(of: "^[0-9A-F]{40}$", options: .regularExpression) != nil else { print("Falta firma-local.txt con la huella del certificado. No se ha compilado ni instalado nada. Para crear el certificado: swift crear-firma.swift. Para seguir sin él: swift construir.swift --adhoc"); exit(1) }
guard adhoc || sinInstalar || leer("/usr/bin/security", ["find-identity", "-p", "codesigning"]).contains(huella) else { print("El certificado \(huella) o su clave no están en el llavero. No se ha compilado ni instalado nada."); exit(1) }
let requisito = "designated => identifier \"local.monitor-seguridad\" and certificate leaf = H\"\(huella)\""
if CommandLine.arguments.contains("--solo-comprobar") { print(adhoc ? "Se usará una firma sin identidad." : "Identidad lista: \(huella)"); exit(0) }
#if arch(arm64)
let arq = "arm64"
#else
let arq = "x86_64"
#endif
let app = raiz.appendingPathComponent("salida.noindex/Argos.app"), dentro = app.appendingPathComponent("Contents")
/// Hardened Runtime: ningún otro programa puede meter código en Argos para usar sus permisos. El único permiso que se declara es el que macOS exige para Recordatorios.
let derechos = raiz.appendingPathComponent("salida.noindex/derechos.plist"), endurecida = ["--options", "runtime", "--entitlements", derechos.path]
func firmar() {
    try! PropertyListSerialization.data(fromPropertyList: ["com.apple.security.personal-information.calendars": true], format: .xml, options: 0).write(to: derechos)
    defer { try? fm.removeItem(at: derechos) }
    if adhoc {
        print("ATENCIÓN: firma sin identidad (ad hoc), porque lo has pedido con --adhoc. Vale para este Mac. Al volver a compilar, macOS pedirá otra vez los permisos de la app.")
        correr("/usr/bin/codesign", ["--force", "--sign", "-"] + endurecida + ["--identifier", "local.monitor-seguridad", "--timestamp=none", app.path])
        return comprobarFirma(app.path)
    }
    print("Firmando: macOS va a preguntar si codesign puede usar la clave.")
    correr("/usr/bin/codesign", ["--force", "--sign", huella] + endurecida + ["--identifier", "local.monitor-seguridad", "--requirements", "=" + requisito, "--timestamp=none", app.path])
    comprobarFirma(app.path)
    print("Firmada y verificada: \(app.path)")
}
func comprobarFirma(_ r: String) {
    let d = leer("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", "-v", r])
    guard d.contains("(runtime)") || d.contains(",runtime"), d.contains("personal-information.calendars"), !d.contains("com.apple.security.cs.") else { print("La firma no lleva la protección esperada."); exit(1) }
    correr("/usr/bin/codesign", ["--verify", "--strict"] + (adhoc ? [] : ["-R=" + requisito.replacingOccurrences(of: "designated => ", with: "")]) + [r])
}
let argos = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Argos.app"), antigua = argos.deletingLastPathComponent().appendingPathComponent("Monitor de Seguridad.app")
func cerradas() -> Bool { [argos, antigua].allSatisfy { leer("/usr/bin/pgrep", ["-f", $0.path + "/Contents/MacOS/monitor"]).isEmpty } }
/// Se copia al lado y se cambia de una vez: nunca hay una app a medias en su sitio.
func instalar() throws {
    comprobarFirma(app.path)
    let destino = argos, nueva = destino.deletingLastPathComponent().appendingPathComponent(".Argos.nueva.app")
    guard cerradas() else { print("Argos está abierto. Ciérralo antes."); exit(1) }
    try fm.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.removeItem(at: nueva)
    try fm.copyItem(at: app, to: nueva)
    comprobarFirma(nueva.path)
    if fm.fileExists(atPath: destino.path) {
        guard renamex_np(nueva.path, destino.path, UInt32(RENAME_SWAP)) == 0 else { print("No se pudo cambiar la app: sigue la anterior."); exit(1) }
        try? fm.removeItem(at: nueva)
    } else { try fm.moveItem(at: nueva, to: destino) }
    // La compilada ya no hace falta: suelta, saldría como otra app.
    olvidar(app)
    print("Lista: \(destino.path)")
}
/// Quita una copia que ha hecho este mismo programa y le dice a macOS que esa ruta ya no existe.
func olvidar(_ u: URL) {
    _ = leer("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", u.path])
    try? fm.removeItem(at: u)
}
/// Comprime una app y no da el zip por bueno hasta haberlo extraído y ver que es idéntica y conserva su firma.
func comprimir(_ a: URL, en zip: URL) -> Bool {
    let tmp = raiz.appendingPathComponent("salida.noindex/comprobar-" + UUID().uuidString)
    defer { olvidar(tmp.appendingPathComponent(a.lastPathComponent)); try? fm.removeItem(at: tmp) }
    correr("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", a.path, zip.path])
    correr("/usr/bin/ditto", ["-x", "-k", zip.path, tmp.path])
    let b = tmp.appendingPathComponent(a.lastPathComponent)
    func codigo(_ u: URL) -> String { leer("/usr/bin/codesign", ["-d", "-vvv", u.path]).split(separator: "\n").filter { $0.hasPrefix("CDHash=") || $0.hasPrefix("Authority=") }.joined() }
    func ficha(_ u: URL) -> [String: String] {
        var r: [String: String] = [:]
        for x in fm.subpaths(atPath: u.path) ?? [] { let d = try? fm.attributesOfItem(atPath: u.path + "/" + x); r[x] = "\(d?[.posixPermissions] ?? "")|\(d?[.type] ?? "")" }
        return r
    }
    correr("/usr/bin/codesign", ["--verify", "--strict", b.path])
    return leer("/usr/bin/diff", ["-r", a.path, b.path]).isEmpty && codigo(a) == codigo(b) && codigo(a).contains("CDHash=") && ficha(a) == ficha(b)
}
func guardar() throws {
    let instalada = fm.fileExists(atPath: argos.path) ? argos : antigua, dia = DateFormatter()
    dia.dateFormat = "yyyy-MM-dd"
    let version = Bundle(url: instalada)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "sin-version"
    let a = raiz.appendingPathComponent("anterior/\(dia.string(from: Date()))-\(version)"), zip = a.appendingPathComponent("\(instalada.deletingPathExtension().lastPathComponent) \(version).zip"), datos = a.appendingPathComponent("datos")
    try fm.createDirectory(at: a, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if !fm.fileExists(atPath: zip.path), !comprimir(instalada, en: zip) { try? fm.removeItem(at: zip); print("El zip no salió igual que la app: no se ha guardado."); exit(1) }
    try? fm.removeItem(at: datos)
    correr("/usr/bin/ditto", [fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MonitorSeguridad").path, datos.path])
    correr("/usr/bin/defaults", ["export", "local.monitor-seguridad", a.appendingPathComponent("ajustes.plist").path])
    print("Guardada: \(zip.path)")
}
/// Quita la app con el nombre viejo, solo con Argos en marcha y su zip guardado idéntico.
func retirarVieja() {
    guard fm.fileExists(atPath: antigua.path) else { print("No hay app con el nombre viejo."); return }
    guard !leer("/usr/bin/pgrep", ["-f", argos.path + "/Contents/MacOS/monitor"]).isEmpty, leer("/usr/bin/pgrep", ["-f", antigua.path + "/Contents/MacOS/monitor"]).isEmpty else { print("Antes tiene que estar en marcha Argos y cerrada la vieja."); exit(1) }
    let v = Bundle(url: antigua)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", tmp = raiz.appendingPathComponent("salida.noindex/retirar-" + UUID().uuidString), base = raiz.appendingPathComponent("anterior")
    let zips = (fm.subpaths(atPath: base.path) ?? []).filter { ($0 as NSString).lastPathComponent == "Monitor de Seguridad \(v).zip" }
    guard let z = zips.last else { print("Falta su zip en anterior/: no se quita."); exit(1) }
    correr("/usr/bin/ditto", ["-x", "-k", base.appendingPathComponent(z).path, tmp.path])
    let copia = tmp.appendingPathComponent(antigua.lastPathComponent), igual = leer("/usr/bin/diff", ["-r", copia.path, antigua.path]).isEmpty && fm.fileExists(atPath: copia.path)
    olvidar(copia); try? fm.removeItem(at: tmp)
    guard igual else { print("El zip no es igual que la app: no se quita."); exit(1) }
    olvidar(antigua); print("Retirada. Se recupera con: ditto -x -k \"\(base.appendingPathComponent(z).path)\" <carpeta>")
}
if CommandLine.arguments.contains("--retirar-vieja") { retirarVieja(); exit(0) }
if CommandLine.arguments.contains("--guardar") { try guardar(); exit(0) }
if let i = CommandLine.arguments.firstIndex(of: "--comprimir"), CommandLine.arguments.count > i + 2 {
    let bien = comprimir(URL(fileURLWithPath: CommandLine.arguments[i + 1]), en: URL(fileURLWithPath: CommandLine.arguments[i + 2]))
    print(bien ? "Zip idéntico" : "NO COINCIDE"); exit(bien ? 0 : 1)
}
if CommandLine.arguments.contains("--firmar") { firmar(); exit(0) }
if CommandLine.arguments.contains("--instalar") { try instalar(); exit(0) }
try? fm.removeItem(at: app)
try fm.createDirectory(at: dentro.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
let uso = "Para comprobar la firma de los programas que se ejecutan desde esa carpeta. No lee tus documentos."
let usoRec = "Argos crea recordatorios en su propia lista para avisarte también en el iPhone. No lee ni cambia los demás."
let info: [String: Any] = [
    "CFBundleName": "Argos", "CFBundleDisplayName": "Argos", "CFBundleIdentifier": "local.monitor-seguridad",
    "CFBundleExecutable": "monitor", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "2.4", "CFBundleVersion": "10", "CFBundleIconFile": "Logo",
    "CFBundleDevelopmentRegion": "es", "LSMinimumSystemVersion": "13.0", "NSHighResolutionCapable": true,
    "NSDocumentsFolderUsageDescription": uso, "NSDesktopFolderUsageDescription": uso, "NSDownloadsFolderUsageDescription": uso,
    "NSRemindersFullAccessUsageDescription": usoRec, "NSRemindersUsageDescription": usoRec,
    "NSRemovableVolumesUsageDescription": uso, "NSNetworkVolumesUsageDescription": uso]
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: dentro.appendingPathComponent("Info.plist"))
let fuentes = try fm.contentsOfDirectory(atPath: raiz.appendingPathComponent("Fuentes").path).filter { $0.hasSuffix(".swift") }.sorted()
let binario = dentro.appendingPathComponent("MacOS/monitor").path
print("Compilando…")
correr("/usr/bin/xcrun", ["swiftc", "-O", "-swift-version", "5", "-parse-as-library", "-target", arq + "-apple-macos13.0", "-o", binario]
    + fuentes.map { raiz.appendingPathComponent("Fuentes/" + $0).path })
// El logo se dibuja con el mismo código que usa la app.
let iconos = raiz.appendingPathComponent("salida.noindex/Logo.iconset"), recursos = dentro.appendingPathComponent("Resources")
try? fm.removeItem(at: iconos)
try fm.createDirectory(at: recursos, withIntermediateDirectories: true)
correr(binario, ["--logo", iconos.path])
correr("/usr/bin/iconutil", ["-c", "icns", iconos.path, "-o", recursos.appendingPathComponent("Logo.icns").path])
correr(binario, ["--autoprueba"])
if sinInstalar, adhoc { firmar(); print("Compilada, probada y firmada sin identidad. No se ha instalado: \(app.path)"); exit(0) }
if sinInstalar { print("Compilada y probada, sin firmar ni instalar: \(app.path)"); exit(0) }
firmar()
try instalar()
