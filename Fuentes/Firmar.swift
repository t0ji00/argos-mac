import CryptoKit
import Foundation
import Security

// Firmar los programas de la persona con su certificado «Mis apps (local)», y sellar sus scripts.
//
// La clave no está en el llavero de la persona: vive en una carpeta de root que solo root puede leer, y solo se usa dentro de una orden
// que macOS autoriza con la contraseña de un administrador. Sin esa autorización, ni esta app ni ningún otro programa llega a la clave.
// La orden con privilegios no escribe nunca en carpetas de la persona ni ejecuta nada suyo: copia, comprueba la huella aprobada, firma la
// copia y la deja lista. Quien la pone en su sitio es la app, con los permisos normales.

let nombreCertPropio = "Mis apps (local)", firmadoPorTi = "Firmado por ti"

/// Dónde trabaja la parte con privilegios. En las pruebas es una carpeta temporal, el usuario normal y una firma sin certificado.
struct ZonaAdmin {
    var base = "/Library/Application Support/MonitorSeguridad-Firma", uid: UInt32 = 0
    var sinCertificado = false  // solo pruebas
    static let real = ZonaAdmin()
    /// Lo que escribió root y nadie más puede cambiar.
    func leer(_ nombre: String) -> Data? {
        let r = base + "/" + nombre
        for x in [base, (r as NSString).deletingLastPathComponent, r] {
            guard let s = datosDeArchivo(x), s.st_uid == uid, s.st_mode & 0o022 == 0, s.st_mode & S_IFMT == (x == r ? S_IFREG : S_IFDIR) else { return nil }
        }
        return FileManager.default.contents(atPath: r)
    }
    func lista(_ carpeta: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: base + "/" + carpeta)) ?? []).sorted() }
}

struct Identidad: Equatable { let huella: String, caduca: Date? }
func leerIdentidad(_ z: ZonaAdmin = .real) -> Identidad? {
    guard let d = z.leer("certificado.pem"), let der = Data(base64Encoded: String(decoding: d, as: UTF8.self).split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()),
          let c = SecCertificateCreateWithData(nil, der as CFData), SecCertificateCopySubjectSummary(c) as String? == nombreCertPropio else { return nil }
    let v = SecCertificateCopyValues(c, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [String: [String: Any]]
    return Identidad(huella: huellaDeCert(c), caduca: (v?[kSecOIDX509V1ValidityNotAfter as String]?[kSecPropertyKeyValue as String] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) })
}
func huellaDeCert(_ c: SecCertificate) -> String { Insecure.SHA1.hash(data: SecCertificateCopyData(c) as Data).map { String(format: "%02X", $0) }.joined() }
/// La huella del certificado de la persona, para reconocer lo que firmó. Se relee si el archivo cambia.
private let candadoPropia = NSLock()
private var copiaPropia: (sello: String, huella: String?) = ("", nil)
func huellaPropia() -> String? {
    let s = datosDeArchivo(ZonaAdmin.real.base + "/certificado.pem").map(selloDeArchivo) ?? "-"
    candadoPropia.lock(); defer { candadoPropia.unlock() }
    if copiaPropia.sello != s { copiaPropia = (s, s == "-" ? nil : leerIdentidad()?.huella) }
    return copiaPropia.huella
}

// MARK: - Qué hay en un archivo

struct InfoCodigo { var id = "", equipo = "", certs: [String] = [], permisos: [String: Any] = [:], cdhash = "" }
func infoDeCodigo(_ ruta: String) -> InfoCodigo? {
    var c: SecStaticCode?, i: CFDictionary?
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: ruta) as CFURL, [], &c) == errSecSuccess, let c, SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &i) == errSecSuccess, let d = i as? [String: Any] else { return nil }
    return InfoCodigo(id: d[kSecCodeInfoIdentifier as String] as? String ?? "", equipo: d[kSecCodeInfoTeamIdentifier as String] as? String ?? "", certs: (d[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []).map(huellaDeCert),
                      permisos: d[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:], cdhash: (d[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined() ?? "")
}
func esMachO(_ ruta: String) -> Bool {
    let f = open(ruta, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
    guard f >= 0 else { return false }
    defer { close(f) }
    var b = [UInt8](repeating: 0, count: 8)
    guard read(f, &b, 8) == 8 else { return false }
    let m = b[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    // Un archivo de Java empieza igual que uno universal: lo distingue el número de arquitecturas.
    return [0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe].contains(m) || ([0xcafebabe, 0xcafebabf].contains(m) && b[4] == 0 && b[5] == 0 && b[6] == 0 && (1...20).contains(b[7]))
}

/// Huella de todo el contenido: archivos, enlaces y permisos. La calculan igual la app y la parte con privilegios, con las mismas herramientas.
let calcularHuella = #"huella() { { /usr/bin/find "./$1" -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/openssl dgst -sha256 -r; /usr/bin/find "./$1" -type l -exec /usr/bin/stat -f '%N -> %Y' {} + | LC_ALL=C /usr/bin/sort; /usr/bin/find "./$1" ! -type l -exec /usr/bin/stat -f '%Sp %N' {} + | LC_ALL=C /usr/bin/sort; } | /usr/bin/openssl dgst -sha256 -r | /usr/bin/cut -c1-64; }"#
func huellaDeContenido(_ ruta: String) -> String? {
    let r = ejecutar("/bin/sh", ["-c", calcularHuella + "\ncd \"$1\" && huella \"$2\"", "sh", (ruta as NSString).deletingLastPathComponent, (ruta as NSString).lastPathComponent], limite: 300)
    let t = r.salida.trimmingCharacters(in: .whitespacesAndNewlines)
    return r.codigo == 0 && t.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil ? t : nil
}

struct FichaFirma: Equatable {
    let ruta: String, esApp: Bool, firma: Firma, id: String, permisos: [String], huella: String
    var componentes: [String] = []  // rutas dentro de la app que se firman, de dentro hacia fuera; vacía es la propia app
    var conserva = 0, avisos: [String] = [], abierto: [String] = []
    var nombre: String { (ruta as NSString).lastPathComponent }
}
struct ContextoFirma {
    var rojo: (String) -> String? = { _ in nil }
    var otras: (String) -> [String] = { _ in [] }  // apps instaladas con ese identificador
    var propia = miApp, datos = Motor.carpeta.path
    var clasificar: (String, Firma) -> Veredicto = clasificarPrograma
}

/// Solo lee. Dice por qué no se puede firmar, o lo que hay que enseñar antes de hacerlo.
func revisarParaFirmar(_ elegida: String, _ x: ContextoFirma) -> Result<FichaFirma, Fallo> {
    func no(_ t: String) -> Result<FichaFirma, Fallo> { .failure(Fallo(t)) }
    guard elegida.hasPrefix("/"), let p = realpath(elegida, nil) else { return no("Ese archivo ya no está en el disco.") }
    defer { free(p) }
    var ruta = String(cString: p)
    let trozos = ruta.components(separatedBy: "/")
    if let i = trozos.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) { ruta = trozos[...i].joined(separator: "/") }
    guard citar(ruta) != nil else { return no("Su nombre tiene caracteres que no se admiten.") }
    if carpetasDelSistema.contains(where: { (ruta.lowercased() + "/").hasPrefix($0) }) { return no("Es de macOS. Lo firma Apple y no se puede cambiar.") }
    if dentroDe(ruta, x.propia) || dentroDe(x.propia, ruta) || dentroDe(ruta, x.datos) || dentroDe(ruta, ZonaAdmin.real.base) { return no("Es Argos o sus datos. Argos tiene su propio certificado.") }
    guard let s = datosDeArchivo(ruta) else { return no("macOS no deja leer ese archivo.") }
    let esApp = s.st_mode & S_IFMT == S_IFDIR && ruta.lowercased().hasSuffix(".app")
    guard esApp || s.st_mode & S_IFMT == S_IFREG else { return no("No es una app ni un programa.") }
    guard s.st_uid == getuid() else { return no("Es de otro usuario o del sistema.") }
    if !esApp {
        guard esMachO(ruta) else { return no(esScript(ruta) ? "Es un script. macOS no comprueba la firma de los scripts al ejecutarlos, así que firmarlo no serviría. Puedes sellarlo." : "No es un programa que macOS pueda ejecutar directamente, así que no se firma.") }
        if s.st_nlink > 1 { return no("Ese archivo tiene varios nombres en el disco, y al firmarlo dejarían de ser el mismo.") }
    }
    if s.st_mode & 0o6000 != 0, !esApp { return no("Se ejecuta con los permisos de otro usuario. No se firma desde aquí.") }
    let f = leerFirmaDirecta(ruta), i = infoDeCodigo(ruta)
    switch f.tipo {
    case .apple: return no("Lo firma Apple.")
    case .desarrollador: return no("Ya tiene la firma válida de \(f.autor). Cambiarla rompería esa firma, sus permisos y sus actualizaciones.")
    case .noExiste: return no("Ese archivo ya no está en el disco.")
    default: break
    }
    if FileManager.default.fileExists(atPath: ruta + "/Contents/_MASReceipt") { return no("Es de la App Store. Si no funciona, vuelve a instalarla desde allí.") }
    let mia = i?.certs.first.map { $0 == huellaPropia() } ?? false
    if let i, !i.equipo.isEmpty || (!i.certs.isEmpty && !mia) {
        return no(f.tipo == .invalida || f.tipo == .desconocida ? "Tenía la firma de un desarrollador y está rota. No la firmes encima: vuelve a instalarla desde su origen." : "Ya la firmó otra persona con su certificado. Cambiar la firma haría que dejara de reconocerse.")
    }
    var avisos: [String] = []
    if f.tipo == .invalida || f.tipo == .desconocida || (f.tipo == .local && ejecutar("/usr/bin/codesign", ["--verify", "--strict", ruta], limite: 120).codigo != 0) {
        guard esApp else { return no("Su firma está rota: el archivo cambió después de firmarse. Si lo has hecho tú, vuelve a compilarlo.") }
        avisos.append("Su contenido no coincide con su firma actual. Pasa si se compiló sin sellarla o si alguien la cambió después. Fírmala solo si sabes por qué.")
    }
    let v = x.clasificar(ruta, f)
    if v.clase == .sospechoso { return no("Está en rojo: " + v.motivo) }
    if let m = x.rojo(ruta) { return no("Está en rojo: " + m) }
    // Lo de dentro.
    var firmar: [String] = [], conserva = 0, ids = Set<String>()
    let principal: String
    if esApp {
        guard let info = NSDictionary(contentsOfFile: ruta + "/Contents/Info.plist"), let e = info["CFBundleExecutable"] as? String, !e.contains("/"), esMachO(ruta + "/Contents/MacOS/" + e) else { return no("Le falta su programa principal, o es un script. No se puede firmar como app.") }
        principal = "/Contents/MacOS/" + e
        if let b = info["CFBundleIdentifier"] as? String { ids.insert(b) }
        var cajas: [String: String] = [:], machos: [String] = [], prohibido: String?
        guard let en = FileManager.default.enumerator(atPath: ruta) else { return no("macOS no deja leer su contenido.") }
        for case let r as String in en {
            guard let t = datosDeArchivo(ruta + "/" + r) else { return no("macOS no deja leer parte de su contenido.") }
            if citar(r) == nil { return no("Uno de sus archivos tiene un nombre con caracteres que no se admiten.") }
            if t.st_uid != getuid() { return no("Contiene archivos de otro usuario o del sistema.") }
            switch t.st_mode & S_IFMT {
            case S_IFDIR: if let m = ejecutableDe(ruta + "/" + r) { cajas["/" + r] = m }
            case S_IFREG:
                if t.st_mode & 0o6000 != 0 { return no("Contiene un programa que se ejecuta con los permisos de otro usuario.") }
                if t.st_size > 4095, esMachO(ruta + "/" + r) { machos.append("/" + r) }
            case S_IFLNK:
                guard let d = realpath(ruta + "/" + r, nil) else { return no("Contiene un enlace roto: \(r).") }
                defer { free(d) }
                if !dentroDe(String(cString: d), ruta) { return no("Contiene un enlace a un archivo de fuera: \(r).") }
            default: return no("Contiene un archivo que no es normal: \(r).")
            }
        }
        let principales = Set(cajas.values.map { String($0.dropFirst(ruta.count)) } + [principal])
        var ajenas: [String] = []
        for r in (Array(cajas.keys) + machos.filter { !principales.contains($0) }).sorted(by: { ($0.filter { $0 == "/" }.count, $0) < ($1.filter { $0 == "/" }.count, $1) }) where !ajenas.contains(where: { r.hasPrefix($0 + "/") }) {
            let g = leerFirmaDirecta(ruta + r), j = infoDeCodigo(ruta + r)
            if g.tipo == .apple || g.tipo == .desarrollador { ajenas.append(r); conserva += 1; continue }
            if let j, !j.equipo.isEmpty || (!j.certs.isEmpty && j.certs.first != huellaPropia()) { prohibido = r; break }
            if let j { ids.insert(j.id) }
            firmar.append(r)
        }
        if let prohibido { return no("Un componente suyo tiene la firma de otro desarrollador y está rota: \(prohibido.dropFirst()). Vuelve a instalar la app.") }
        firmar.reverse()
    } else { principal = "" }
    let id = i.flatMap { $0.id.isEmpty ? nil : $0.id } ?? (esApp ? ids.first ?? "" : (ruta as NSString).lastPathComponent)
    ids.insert(id)
    for k in ids {
        let b = k.lowercased()
        if b == "local.monitor-seguridad" || b.hasPrefix("local.monitor-seguridad.") { return no("Usa el identificador de Argos. Cámbialo antes de firmarla.") }
        if b.hasPrefix("com.apple.") { return no("Usa un identificador de Apple (\(k)). Cámbialo antes de firmarla.") }
        for o in x.otras(k) where !dentroDe(o, ruta) && [.apple, .desarrollador].contains(leerFirma(o).tipo) { return no("Usa el mismo identificador que \((o as NSString).lastPathComponent), que es de otro desarrollador. Cámbialo antes de firmarla.") }
    }
    guard let h = huellaDeContenido(ruta) else { return no("No se pudo leer todo su contenido.") }
    let permisos = (i?.permisos ?? [:]).keys.sorted()
    if permisos.contains(where: { $0.hasPrefix("com.apple.developer.") || $0 == "keychain-access-groups" || $0 == "com.apple.security.application-groups" }) { avisos.append("Pide permisos especiales que macOS solo concede con la firma de un desarrollador de Apple. Puede que no se abra.") }
    return .success(FichaFirma(ruta: ruta, esApp: esApp, firma: f, id: id, permisos: permisos, huella: h, componentes: firmar + [""], conserva: conserva, avisos: avisos, abierto: enUso(ruta, principal)))
}
private func ejecutableDe(_ d: String) -> String? {
    guard ["app", "framework", "xpc", "appex", "bundle", "plugin", "systemextension"].contains((d as NSString).pathExtension.lowercased()) else { return nil }
    for (i, e) in [("/Contents/Info.plist", "/Contents/MacOS/"), ("/Versions/Current/Resources/Info.plist", "/Versions/Current/"), ("/Resources/Info.plist", "/"), ("/Info.plist", "/")] {
        guard let n = NSDictionary(contentsOfFile: d + i)?["CFBundleExecutable"] as? String, let p = realpath(d + e + n, nil) else { continue }
        defer { free(p) }
        let r = String(cString: p)
        return esMachO(r) ? r : nil
    }
    return nil
}
/// Procesos que lo ejecutan o lo tienen abierto.
func enUso(_ ruta: String, _ principal: String = "") -> [String] {
    var pids = [pid_t](repeating: 0, count: 256)
    let n = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, ruta + principal, UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), &pids, Int32(256 * MemoryLayout<pid_t>.size))
    let abiertos = pids.prefix(max(0, Int(n) / MemoryLayout<pid_t>.size)).filter { $0 > 0 && $0 != getpid() }.map { SelloProceso(pid: Int($0), inicio: 0, ruta: rutaDePid(Int($0)) ?? "?") }
    return Dictionary((procesosDentro(ruta) + abiertos).map { ($0.pid, "\($0.nombre) (PID \($0.pid))") }, uniquingKeysWith: { a, _ in a }).sorted { $0.key < $1.key }.map(\.value)
}

// MARK: - Scripts

private let extensionesScript: Set<String> = ["py", "sh", "bash", "zsh", "command", "js", "mjs", "cjs", "ts", "rb", "pl", "php", "lua", "applescript", "scpt", "tcl", "r"]
func esScript(_ ruta: String) -> Bool {
    if extensionesScript.contains((ruta as NSString).pathExtension.lowercased()) { return true }
    guard let f = FileHandle(forReadingAtPath: ruta) else { return false }
    defer { try? f.close() }
    return (try? f.read(upToCount: 2)) == Data("#!".utf8)
}
struct Sello: Codable, Equatable, Identifiable { var id = UUID(); let ruta: String, sha256: String; var fecha = Date(); var nombre: String { (ruta as NSString).lastPathComponent } }
enum EstadoSello: Equatable { case intacto, cambiado, falta, ilegible, sinComprobar }

func huellaDeScript(_ ruta: String) -> Result<String, Fallo> {
    let f = open(ruta, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
    guard f >= 0 else { return .failure(Fallo(errno == ENOENT ? "falta" : "macOS no deja leer ese archivo.")) }
    let h = FileHandle(fileDescriptor: f, closeOnDealloc: true)
    var s = stat()
    guard fstat(f, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return .failure(Fallo("No es un archivo normal.")) }
    guard s.st_size <= 50_000_000, let d = try? h.readToEnd() ?? Data() else { return .failure(Fallo("Es demasiado grande para ser un script, o no se pudo leer.")) }
    return .success(SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined())
}
func prepararSello(_ elegida: String) -> Result<Sello, Fallo> {
    guard elegida.hasPrefix("/"), let p = realpath(elegida, nil) else { return .failure(Fallo("Ese archivo ya no está en el disco.")) }
    defer { free(p) }
    let r = String(cString: p)
    guard citar(r) != nil else { return .failure(Fallo("Su nombre tiene caracteres que no se admiten.")) }
    if esMachO(r) || (r as NSString).pathExtension.lowercased() == "app" { return .failure(Fallo("Es un programa, no un script. Se firma, no se sella.")) }
    guard esScript(r) else { return .failure(Fallo("No parece un script.")) }
    return huellaDeScript(r).map { Sello(ruta: r, sha256: $0) }
}

// MARK: - Órdenes con privilegios

/// Un guion fijo por operación. Todo valor que entra está validado y entre comillas; todas las herramientas son de Apple y van con su ruta.
struct GuionesFirma {
    let z: ZonaAdmin
    private func q(_ s: String) -> String { citar(s) ?? "''" }
    private func guion(_ l: [String]) -> String {
        (["umask 077", "unset OPENSSL_CONF CODESIGN_ALLOCATE PERL5LIB PERL5OPT DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH ENV BASH_ENV IFS CDPATH TMPDIR", "PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH",
          "no() { echo \"$1\" >&2; exit 1; }", "B=\(q(z.base)); P=\"$B/privado\"; K=\"$P/llavero.keychain-db\"",
          "[ \"$(/usr/bin/id -u)\" = \(z.uid) ] || no 'Falta el permiso de administrador.'",
          // La carpeta tiene que ser de root desde el principio: si otro la puso ahí, no se usa.
          "if [ -e \"$B\" ] || [ -L \"$B\" ]; then { [ ! -L \"$B\" ] && [ -d \"$B\" ] && [ \"$(/usr/bin/stat -f %u \"$B\")\" = \(z.uid) ]; } || no 'La carpeta de firmas no es de fiar.'; fi",
          "/bin/mkdir -p \"$B\" \"$P/trabajo\" \"$P/copias\" \"$B/registro\" \"$B/salida\" || no 'No se pudo preparar la carpeta de firmas.'",
          "/bin/chmod 755 \"$B\" \"$B/registro\"; /bin/chmod 700 \"$P\"; /bin/chmod 711 \"$B/salida\"", "HOME=\"$P\"; export HOME"] + l + ["HECHO=1", "echo '=== hecho'"]).joined(separator: "\n")
    }
    private func olvidar(_ ids: [UUID]) -> [String] { ids.map(\.uuidString).map { "/bin/rm -rf \"$P/copias/\($0)\" \"$B/registro/\($0).json\" \"$B/registro/\($0).cdhash\"; /bin/rmdir \"$B/salida/\($0)\" 2>/dev/null" } }

    func crear() -> String {
        let cnf = ["[req]", "distinguished_name = n", "x509_extensions = x", "prompt = no", "[n]", "CN = \(nombreCertPropio)", "[x]", "basicConstraints = critical,CA:false", "keyUsage = critical,digitalSignature", "extendedKeyUsage = critical,codeSigning", "subjectKeyIdentifier = hash"]
        return guion(["[ ! -e \"$K\" ] && [ ! -e \"$B/certificado.pem\" ] || no 'Ya existe un certificado.'",
            "W=\"$P/trabajo/crear\"; /bin/rm -rf \"$W\"; /bin/mkdir \"$W\" || no 'No se pudo preparar la carpeta.'",
            "trap '/bin/rm -rf \"$W\"; [ -n \"$HECHO\" ] || /bin/rm -f \"$K\" \"$P/paso\" \"$B/certificado.pem\"' EXIT; trap 'exit 1' HUP INT TERM",
            "/usr/bin/printf '%s\\n' \(cnf.map(q).joined(separator: " ")) > \"$W/c.cnf\"",
            "/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config \"$W/c.cnf\" -keyout \"$W/k.pem\" -out \"$W/c.pem\" 2>/dev/null || no 'No se pudo crear el certificado.'",
            "/usr/bin/openssl rand -hex 32 > \"$P/paso\" || no 'No se pudo crear la clave.'", "S=$(/bin/cat \"$P/paso\")",
            "/usr/bin/openssl pkcs12 -export -in \"$W/c.pem\" -inkey \"$W/k.pem\" -name \(q(nombreCertPropio)) -passout \"file:$P/paso\" -out \"$W/k.p12\" 2>/dev/null || no 'No se pudo preparar la clave.'",
            // El llavero es un archivo que solo root puede leer. Su contraseña está al lado, igual de protegida.
            "/usr/bin/security create-keychain -p \"$S\" \"$K\" >/dev/null || no 'No se pudo crear el llavero de firmas.'", "/usr/bin/security set-keychain-settings \"$K\"",
            "/usr/bin/security import \"$W/k.p12\" -k \"$K\" -P \"$S\" -x -T /usr/bin/codesign >/dev/null || no 'No se pudo guardar la clave.'",
            "/usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k \"$S\" \"$K\" >/dev/null 2>&1 || no 'No se pudo preparar la clave.'",
            "/usr/bin/security lock-keychain \"$K\"", "/bin/cp \"$W/c.pem\" \"$B/certificado.pem\" && /bin/chmod 644 \"$B/certificado.pem\" || no 'No se pudo guardar el certificado.'"])
    }
    func borrar() -> String { guion(["/bin/rm -f \"$K\" \"$P/paso\" \"$B/certificado.pem\" || no 'No se pudo borrar.'"]) }

    /// `entrada` es la copia que prepara la app. Si su contenido no es el que la persona aprobó, no se firma.
    func firmar(entrada: String, ficha f: FichaFirma, registro: String, id: UUID, huellaCert: String, uid: UInt32, gid: UInt32, olvidar o: [UUID]) -> String? {
        guard let e = citar(entrada), let n = citar(f.nombre), let r = citar(registro), f.huella.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, huellaCert.range(of: "^[0-9A-F]{40}$", options: .regularExpression) != nil,
              let cs = Optional(f.componentes.map { $0.isEmpty ? "''" : citar($0) ?? "" }), !cs.contains(""), !f.componentes.contains(where: { $0.contains("/../") || $0.hasSuffix("/..") }), f.componentes.last == "", !f.nombre.contains("/"), !f.nombre.hasPrefix("-") else { return nil }
        let quien = z.sinCertificado ? "--sign -" : "--sign \(huellaCert) --keychain \"$K\"", regla = z.sinCertificado ? "" : " '-R=certificate leaf = H\"\(huellaCert)\"'"
        return guion([calcularHuella, "I=\(id.uuidString); N=\(n); W=\"$P/trabajo/$I\"; /bin/mkdir \"$W\" \"$P/copias/$I\" || no 'No se pudo preparar la carpeta.'",
            "trap '/usr/bin/security lock-keychain \"$K\" 2>/dev/null; /bin/rm -rf \"$W\"; [ -n \"$HECHO\" ] || /bin/rm -rf \"$P/copias/$I\" \"$B/salida/$I\" \"$B/registro/$I.json\" \"$B/registro/$I.cdhash\"' EXIT; trap 'exit 1' HUP INT TERM",
            "/bin/cp -RPp \(e)/\"$N\" \"$W/\" || no 'No se pudo copiar.'", "cd \"$W\" || no 'No se pudo copiar.'", "[ ! -L \"$N\" ] || no 'Es un enlace.'",
            "M=$(/usr/bin/find \"./$N\" \\( ! -type f ! -type d ! -type l -o -type f -perm +6000 -o -name '*[[:cntrl:]]*' \\) -print | /usr/bin/head -1); [ -z \"$M\" ] || no 'Contiene archivos que no se admiten.'",
            "[ \"$(huella \"$N\")\" = \(f.huella) ] || no 'El archivo cambió después de que lo aprobaras.'",
            "R=$(/bin/realpath \"$N\")", "M=$(/usr/bin/find \"./$N\" -type l | while IFS= read -r l; do case \"$(/bin/realpath \"$l\" 2>/dev/null)\" in (\"$R\"/*) ;; (*) echo x;; esac; done); [ -z \"$M\" ] || no 'Contiene enlaces a archivos de fuera.'",
            "/bin/cp -RPp \"$N\" \"$P/copias/$I/\" || no 'No se pudo guardar la copia de seguridad.'"]
            + (z.sinCertificado ? [] : ["[ -f \"$K\" ] || no 'Falta el certificado.'", "/usr/bin/security unlock-keychain -p \"$(/bin/cat \"$P/paso\")\" \"$K\" || no 'No se pudo abrir el llavero de firmas.'"])
            + ["for c in \(cs.joined(separator: " ")); do [ \"$(/bin/realpath \"$N$c\")\" = \"$R$c\" ] || no 'Un componente no está donde debía.'; /usr/bin/codesign --force \(quien) --timestamp=none --preserve-metadata=identifier,entitlements,flags \"$W/$N$c\" || no 'codesign no pudo firmarlo.'; done",
               "/usr/bin/codesign --verify --strict --deep\(regla) \"$W/$N\" || no 'La firma nueva no se verificó.'",
               "C=$(/usr/bin/codesign -dvvv \"$W/$N\" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p'); [ -n \"$C\" ] || no 'No se pudo leer la firma nueva.'",
               "/usr/bin/printf '%s' \(r) > \"$B/registro/$I.json\" && /usr/bin/printf '%s' \"$C\" > \"$B/registro/$I.cdhash\" && /bin/chmod 644 \"$B/registro/$I.json\" \"$B/registro/$I.cdhash\" || no 'No se pudo anotar.'",
               // Se entrega a la persona dentro de una carpeta que todavía nadie más puede abrir.
               "/bin/mkdir \"$B/salida/$I\" && /bin/mv \"$W/$N\" \"$B/salida/$I/\" && /usr/bin/find \"$B/salida/$I/$N\" -user \(z.uid) -exec /usr/sbin/chown -h \(uid):\(gid) {} + && /usr/sbin/chown \(uid):\(gid) \"$B/salida/$I\" || no 'No se pudo entregar.'"]
            + olvidar(o))
    }
    /// Deja a mano la copia de antes de firmar.
    func devolver(_ id: UUID, nombre: String, huella h: String, nueva: UUID, uid: UInt32, gid: UInt32) -> String? {
        guard let n = citar(nombre), !nombre.contains("/"), !nombre.hasPrefix("-"), h.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
        return guion([calcularHuella, "N=\(n); C=\"$P/copias/\(id.uuidString)\"; O=\"$B/salida/\(nueva.uuidString)\"", "trap '[ -n \"$HECHO\" ] || /bin/rm -rf \"$O\"' EXIT; trap 'exit 1' HUP INT TERM",
            "cd \"$C\" 2>/dev/null || no 'La copia de seguridad ya no está.'", "[ \"$(huella \"$N\")\" = \(h) ] || no 'La copia de seguridad está dañada.'",
            "/bin/mkdir \"$O\" && /bin/cp -RPp \"$N\" \"$O/\" && /usr/sbin/chown \(uid):\(gid) \"$O\" || no 'No se pudo entregar.'"])
    }
    func sello(poner: (UUID, String)?, quitar: [UUID]) -> String? {
        var l: [String] = []
        if let (id, j) = poner { guard let t = citar(j) else { return nil }; l.append("/usr/bin/printf '%s' \(t) > \"$B/registro/\(id.uuidString).sello\" && /bin/chmod 644 \"$B/registro/\(id.uuidString).sello\" || no 'No se pudo guardar el sello.'") }
        return guion(l + quitar.map { "/bin/rm -f \"$B/registro/\($0.uuidString).sello\" || no 'No se pudo quitar el sello.'" })
    }
}

// MARK: - Firmador

struct RegistroFirma: Codable, Equatable, Identifiable { let id: UUID, ruta: String, huella: String, cert: String, identificador: String; var fecha = Date(); var nombre: String { (ruta as NSString).lastPathComponent } }
enum OrdenFirma { case leer(String, script: Bool), crear(FichaFirma?), borrar, firmar(FichaFirma), deshacer(RegistroFirma), sellar(Sello, en: UUID?), quitarSello(Sello) }

final class Firmador {
    private struct Guardado: Codable { var descartadas: Set<UUID> = [], avisados: Set<String> = [] }
    private let archivo: URL, entrada: URL, z: ZonaAdmin, admin: AdminFw, candado = NSLock(), cola = DispatchQueue(label: "firmas", qos: .utility)
    private var g = Guardado(), avisos: [AvisoInv] = [], vistos: [String: String] = [:], ocupado = false
    private var contexto = ContextoFirma()
    func fijar(_ c: ContextoFirma) { con { contexto = c } }
    init(carpeta: URL, zona: ZonaAdmin = .real, admin: @escaping AdminFw = adminReal) {
        archivo = carpeta.appendingPathComponent("firmar.json"); entrada = carpeta.appendingPathComponent("Firmar"); z = zona; self.admin = admin
        if let d = try? Data(contentsOf: archivo), let x = try? JSONDecoder().decode(Guardado.self, from: d) { g = x }
    }
    private func con<T>(_ f: () -> T) -> T { candado.lock(); defer { candado.unlock() }; return f() }
    private func cambiar(_ f: (inout Guardado) -> Void) { con { f(&g); if let d = try? JSONEncoder().encode(g) { try? d.write(to: archivo, options: .atomic); chmod(archivo.path, 0o600) } } }

    var identidad: Identidad? { leerIdentidad(z) }
    private func leerTodos<T: Decodable>(_ ext: String) -> [T] { z.lista("registro").filter { $0.hasSuffix(ext) }.compactMap { z.leer("registro/" + $0).flatMap { try? JSONDecoder().decode(T.self, from: $0) } } }
    var firmadas: [RegistroFirma] { let d = con { g.descartadas }; return (leerTodos(".json") as [RegistroFirma]).filter { !d.contains($0.id) }.sorted { $0.fecha > $1.fecha } }
    var sellos: [Sello] { (leerTodos(".sello") as [Sello]).sorted { $0.nombre < $1.nombre } }
    func revisar(_ r: String) -> Result<FichaFirma, Fallo> { revisarParaFirmar(r, con { contexto }) }

    /// Todo intento se anota: hecho, cancelado o fallido.
    private func pedir(_ guion: String?, _ motivo: String) -> Resultado? {
        guard let guion else { return Resultado(ok: false, texto: "Hay un nombre que no se admite. No ha cambiado nada.") }
        let s = admin(guion, "Argos quiere " + motivo)
        if s.codigo != 0, s.salida.contains("(-128)") { return Resultado(ok: true, texto: "Cancelaste el permiso. No ha cambiado nada.") }
        if s.codigo == 0, s.salida.contains("=== hecho") { return nil }
        let t = s.salida.replacingOccurrences(of: #"^.*execution error: | \(\d+\)\s*$"#, with: "", options: .regularExpression).split(whereSeparator: \.isNewline).suffix(2).joined(separator: " ")
        return Resultado(ok: false, texto: "No ha cambiado nada. " + String(t.prefix(300)))
    }

    func crear() -> Resultado {
        if let r = pedir(GuionesFirma(z: z).crear(), "crear tu certificado «\(nombreCertPropio)».") { return r }
        return identidad == nil ? Resultado(ok: false, texto: "El certificado no aparece después de crearlo.") : Resultado(ok: true, texto: "Tu certificado «\(nombreCertPropio)» está listo. Solo se puede usar con la contraseña de un administrador.")
    }
    func borrar() -> Resultado { pedir(GuionesFirma(z: z).borrar(), "borrar tu certificado «\(nombreCertPropio)».") ?? Resultado(ok: identidad == nil, texto: "El certificado y su clave se han borrado. Lo que firmaste sigue funcionando, pero ya no saldrá como «\(firmadoPorTi)».") }

    func firmar(_ f: FichaFirma) -> (r: Resultado, id: UUID?) {
        func no(_ t: String) -> (Resultado, UUID?) { (Resultado(ok: false, texto: "\(f.nombre) no se ha firmado: \(t)"), nil) }
        guard let cert = identidad?.huella ?? (z.sinCertificado ? String(repeating: "0", count: 40) : nil) else { return no("falta tu certificado.") }
        let ahora: FichaFirma
        switch revisar(f.ruta) { case .failure(let e): return no(e.mensaje); case .success(let x): ahora = x }
        guard ahora.abierto.isEmpty else { return no("está abierto. Ciérralo y vuelve a intentarlo.") }
        guard ahora == f || { var a = f; a.abierto = []; return ahora == a }() else { return no("ha cambiado desde que lo viste.") }
        let id = UUID(), mesa = entrada.appendingPathComponent(id.uuidString), fm = FileManager.default
        defer { try? fm.removeItem(at: mesa) }
        do { try fm.createDirectory(at: mesa, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); try fm.copyItem(atPath: f.ruta, toPath: mesa.path + "/" + f.nombre) } catch { return no("no se pudo preparar una copia. \(error.localizedDescription)") }
        guard let j = try? JSONEncoder().encode(RegistroFirma(id: id, ruta: f.ruta, huella: f.huella, cert: cert, identificador: f.id)) else { return no("no se pudo anotar.") }
        let viejas = firmadas.filter { $0.ruta == f.ruta }.map(\.id), basura = con { g.descartadas }
        cambiar { $0.descartadas.insert(id) }  // no cuenta hasta que esté en su sitio
        if let r = pedir(GuionesFirma(z: z).firmar(entrada: mesa.path, ficha: f, registro: String(decoding: j, as: UTF8.self), id: id, huellaCert: cert, uid: getuid(), gid: getgid(), olvidar: Array(basura)), "firmar «\(f.nombre)» con tu certificado.") { return (r, nil) }
        let lista = z.base + "/salida/\(id.uuidString)/" + f.nombre
        defer { try? fm.removeItem(atPath: lista) }
        // Lo firmado conserva identidad y permisos, y el original sigue siendo el que se aprobó.
        guard let i = infoDeCodigo(lista), i.id == f.id, i.permisos.keys.sorted() == f.permisos, z.sinCertificado || i.certs.first == cert else { return no("la firma nueva no conserva su identificador o sus permisos.") }
        guard huellaDeContenido(f.ruta) == f.huella, enUso(f.ruta).isEmpty else { return no("cambió o se abrió mientras se firmaba.") }
        if let e = intercambiar(lista, f.ruta) { return no(e) }
        guard ejecutar("/usr/bin/codesign", ["--verify", "--strict", f.ruta], limite: 120).codigo == 0 else {
            let vuelta = intercambiar(lista, f.ruta)
            return no(vuelta == nil ? "la firma no se verificó en su sitio, y se ha dejado como estaba." : "la firma no se verificó y no se pudo dejar como estaba. " + vuelta!)
        }
        cambiar { x in x.descartadas = x.descartadas.subtracting(basura).union(viejas).subtracting([id]) }
        return (Resultado(ok: true, texto: "\(f.nombre) está firmado por ti y la firma se ha verificado. Cuenta desde la próxima vez que lo abras."), id)
    }

    func deshacer(_ r: RegistroFirma) -> Resultado {
        func no(_ t: String) -> Resultado { Resultado(ok: false, texto: "\(r.nombre) sigue como está: \(t)") }
        func intacta() -> Bool { infoDeCodigo(r.ruta)?.cdhash == z.leer("registro/\(r.id.uuidString).cdhash").map { String(decoding: $0, as: UTF8.self) } && ejecutar("/usr/bin/codesign", ["--verify", "--strict", r.ruta], limite: 120).codigo == 0 }
        guard firmadas.contains(r) else { return no("ya no está en la lista.") }
        guard intacta() else { return no("ha cambiado desde que lo firmaste, y al deshacer se perdería ese cambio.") }
        guard enUso(r.ruta).isEmpty else { return no("está abierto. Ciérralo y vuelve a intentarlo.") }
        let nueva = UUID()
        if let x = pedir(GuionesFirma(z: z).devolver(r.id, nombre: r.nombre, huella: r.huella, nueva: nueva, uid: getuid(), gid: getgid()), "deshacer la firma de «\(r.nombre)».") { return x }
        let copia = z.base + "/salida/\(nueva.uuidString)/" + r.nombre
        defer { try? FileManager.default.removeItem(atPath: copia) }
        guard intacta(), enUso(r.ruta).isEmpty else { return no("cambió o se abrió mientras tanto.") }
        if let e = intercambiar(copia, r.ruta) { return no(e) }
        guard huellaDeContenido(r.ruta) == r.huella else { return no(intercambiar(copia, r.ruta) ?? "la copia no coincidía con el original.") }
        cambiar { $0.descartadas.insert(r.id) }
        return Resultado(ok: true, texto: "\(r.nombre) vuelve a estar como antes de firmarlo.")
    }
    /// Cambia uno por otro de una vez: nunca queda a medias.
    private func intercambiar(_ a: String, _ b: String) -> String? {
        guard renamex_np(a, b, UInt32(RENAME_SWAP)) != 0 else { return nil }
        switch errno {
        case EXDEV: return "está en otro disco. Muévelo a este Mac para firmarlo."
        case EPERM, EACCES: return "macOS no deja cambiarlo. Puedes permitirlo en Ajustes del Sistema > Privacidad y seguridad > Gestión de apps."
        default: return String(cString: strerror(errno)) + "."
        }
    }

    func sellar(_ s: Sello, en viejo: UUID?) -> Resultado {
        guard case .success(let h) = huellaDeScript(s.ruta), h == s.sha256 else { return Resultado(ok: false, texto: "\(s.nombre) no se ha sellado: ha cambiado desde que lo viste.") }
        let quitar = sellos.filter { $0.ruta == s.ruta || $0.id == viejo }.map(\.id)
        guard let j = try? JSONEncoder().encode(s) else { return Resultado(ok: false, texto: "No se pudo preparar el sello.") }
        return pedir(GuionesFirma(z: z).sello(poner: (s.id, String(decoding: j, as: UTF8.self)), quitar: quitar), "\(quitar.isEmpty ? "sellar" : "volver a sellar") «\(s.nombre)».")
            ?? Resultado(ok: sellos.contains { $0.id == s.id }, texto: "\(s.nombre) está sellado. Si cambia, " + (enCarpetaProtegida(s.ruta) ? "lo verás cuando pulses Comprobar: está en una carpeta que macOS protege y no se lee por su cuenta." : "te aviso."))
    }
    func quitarSello(_ s: Sello) -> Resultado { pedir(GuionesFirma(z: z).sello(poner: nil, quitar: [s.id]), "quitar el sello de «\(s.nombre)».") ?? Resultado(ok: !sellos.contains { $0.id == s.id }, texto: "\(s.nombre) ya no está sellado. El archivo no ha cambiado.") }

    /// `aunqueProtegida` solo cuando la persona pulsa Comprobar.
    func comprobar(_ s: Sello, aunqueProtegida: Bool) -> EstadoSello {
        if !aunqueProtegida, enCarpetaProtegida(s.ruta) { return .sinComprobar }
        switch huellaDeScript(s.ruta) { case .success(let h): return h == s.sha256 ? .intacto : .cambiado; case .failure(let e): return e.mensaje == "falta" ? .falta : .ilegible }
    }

    /// Cada 5 minutos, y solo fuera de las carpetas protegidas. Lo que no ha cambiado no se vuelve a leer.
    func vigilar(ya: Bool = false) {
        guard con({ if ocupado { return false }; ocupado = true; return true }) else { return }
        let trabajo = { [self] in
            defer { con { ocupado = false } }
            func nuevo(_ k: String, _ r: String) -> Bool { let s = datosDeArchivo(r).map { selloDeArchivo($0) + ".\($0.st_ctimespec.tv_sec)" } ?? "-"; return con { defer { vistos[k] = s }; return vistos[k] != s } }
            func avisar(_ k: String, _ t: String, _ d: String) { guard !con({ g.avisados.contains(k) }) else { return }; cambiar { $0.avisados.insert(k) }; con { avisos.append(AvisoInv(fuente: "firma", clave: k, titulo: t, detalle: d, nivel: .alta)) } }
            for s in sellos where !enCarpetaProtegida(s.ruta) && nuevo(s.id.uuidString, s.ruta) {
                if comprobar(s, aunqueProtegida: false) == .cambiado { avisar("sello|" + s.id.uuidString, "Cambió un script que sellaste: \(s.nombre)", s.ruta) }
            }
            for r in firmadas where !enCarpetaProtegida(r.ruta) && datosDeArchivo(r.ruta) != nil && (z.sinCertificado || r.cert == identidad?.huella) {
                let exe = NSDictionary(contentsOfFile: r.ruta + "/Contents/Info.plist")?["CFBundleExecutable"] as? String
                guard nuevo(r.id.uuidString, exe.map { r.ruta + "/Contents/MacOS/" + $0 } ?? r.ruta) else { continue }
                let f = leerFirma(r.ruta), i = infoDeCodigo(r.ruta), hash = z.leer("registro/\(r.id.uuidString).cdhash").map { String(decoding: $0, as: UTF8.self) }
                if f.tipo == .invalida { avisar("rota|" + r.id.uuidString, "\(r.nombre) cambió después de que lo firmaras", r.ruta) }
                else if z.sinCertificado ? i?.cdhash != hash : i?.certs.first != r.cert { avisar("perdida|" + r.id.uuidString, "\(r.nombre) ya no lleva tu firma", "\(r.ruta)\nFirma actual: \(f.tipo.rawValue). Es normal si la has actualizado o vuelto a compilar.") }
            }
        }
        if ya { trabajo() } else { cola.async(execute: trabajo) }
    }
    func tomarAvisos() -> [AvisoInv] { con { defer { avisos = [] }; return avisos } }
}
