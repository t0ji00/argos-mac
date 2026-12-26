// Crea una sola vez la identidad con la que se firma el Monitor, en el llavero de inicio de sesión.
// La clave se genera en memoria: no pasa por el disco, no se puede exportar y ningún programa la usa sin que macOS pregunte.
// No cambia la confianza del Mac. Con la interacción desactivada, falla antes que hacer salir un aviso. Uso: swift crear-firma.swift
import Foundation
import Security
import CryptoKit

let nombre = "Monitor de Seguridad (local)", raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
func parar(_ t: String) -> Never { print(t); exit(1) }
func bien(_ s: OSStatus, _ que: String) { if s != errSecSuccess { parar("\(que): \(SecCopyErrorMessageString(s, nil) as String? ?? "\(s)")") } }
bien(SecKeychainSetUserInteractionAllowed(false), "No se pudieron desactivar los avisos")
var llavero: SecKeychain?, estado: SecKeychainStatus = 0
bien(SecKeychainCopyDefault(&llavero), "No hay llavero")
bien(SecKeychainGetStatus(llavero, &estado), "No se pudo mirar el llavero")
guard estado & 1 != 0 else { parar("El llavero está bloqueado: hay que esperar a que la persona lo abra.") }
var largo: UInt32 = 1024, ruta = [CChar](repeating: 0, count: 1024)
bien(SecKeychainGetPath(llavero, &largo, &ruta), "No se pudo mirar el llavero")
guard String(cString: ruta).hasSuffix("/login.keychain-db") else { parar("El llavero por defecto no es el de inicio de sesión.") }

func certificados() -> [SecCertificate] {
    var r: CFTypeRef?
    let s = SecItemCopyMatching([kSecClass: kSecClassCertificate, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true, kSecMatchSearchList: [llavero!]] as CFDictionary, &r)
    return s == errSecSuccess ? (r as? [SecCertificate] ?? []).filter { SecCertificateCopySubjectSummary($0) as String? == nombre } : []
}
guard certificados().isEmpty else { parar("Ya existe un certificado «\(nombre)». No se crea otro.") }

/// La contraseña del paquete es de un solo uso y vive en memoria.
func openssl(_ args: [String], _ entrada: Data, _ entorno: [String: String] = [:]) -> Data {
    let p = Process(), e = Pipe(), s = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl"); p.arguments = args; p.environment = entorno
    p.standardInput = e; p.standardOutput = s; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { parar("No se pudo usar openssl.") }
    e.fileHandleForWriting.write(entrada); try? e.fileHandleForWriting.close()
    let d = s.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    if p.terminationStatus != 0 || d.isEmpty { parar("openssl falló en «\(args[0])».") }
    return d
}
let ajustes = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-firma-\(UUID().uuidString).cnf")  // sin nada secreto
FileManager.default.createFile(atPath: ajustes.path, contents: Data("""
[req]
distinguished_name = n
x509_extensions = x
prompt = no
utf8 = yes
[n]
CN = \(nombre)
[x]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
""".utf8), attributes: [.posixPermissions: 0o600])
let clave = openssl(["genrsa", "2048"], Data())
let cert = openssl(["req", "-x509", "-new", "-sha256", "-days", "7300", "-config", ajustes.path, "-key", "/dev/stdin"], clave)
try? FileManager.default.removeItem(at: ajustes)
let paso = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }).base64EncodedString()
let publico = ajustes.deletingPathExtension().appendingPathExtension("pem")  // el certificado es público; la clave entra por la tubería
FileManager.default.createFile(atPath: publico.path, contents: cert, attributes: [.posixPermissions: 0o600])
let paquete = openssl(["pkcs12", "-export", "-in", publico.path, "-inkey", "/dev/stdin", "-name", nombre, "-passout", "env:PASO"], clave, ["PASO": paso])
try? FileManager.default.removeItem(at: publico)

var acceso: SecAccess?
bien(SecAccessCreate(nombre as CFString, [] as CFArray, &acceso), "No se pudo preparar el acceso")  // lista vacía: siempre pregunta
var formato = SecExternalFormat.formatPKCS12, tipo = SecExternalItemType.itemTypeAggregate, items: CFArray?
var ps = SecItemImportExportKeyParameters()
ps.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
ps.passphrase = Unmanaged.passRetained(paso as CFString)
ps.accessRef = Unmanaged.passUnretained(acceso!)
ps.keyAttributes = Unmanaged.passRetained([kSecAttrIsPermanent, kSecAttrIsSensitive] as CFArray)  // sin «extractable»
bien(SecItemImport(paquete as CFData, "f.p12" as CFString, &formato, &tipo, [], &ps, llavero, &items), "No se pudo guardar la identidad")

guard let c = certificados().first else { parar("No aparece el certificado después de guardarlo.") }
let huella = Insecure.SHA1.hash(data: SecCertificateCopyData(c) as Data).map { String(format: "%02X", $0) }.joined()
try (huella + "\n").write(to: raiz.appendingPathComponent("firma-local.txt"), atomically: true, encoding: .utf8)
print("Identidad creada: \(huella)")

// Comprobación, solo leyendo: que la clave no se pueda exportar y que ningún programa esté autorizado.
var id: SecIdentity?, k: SecKey?
bien(SecIdentityCreateWithCertificate(llavero, c, &id), "Falta la clave")
bien(SecIdentityCopyPrivateKey(id!, &k), "Falta la clave")
var a: SecAccess?, acls: CFArray?
bien(SecKeychainItemCopyAccess(unsafeBitCast(k!, to: SecKeychainItem.self), &a), "No se pudo leer el acceso")
bien(SecAccessCopyACLList(a!, &acls), "No se pudo leer el acceso")
for x in acls as! [SecACL] {
    var apps: CFArray?, d: CFString?, sel = SecKeychainPromptSelector()
    SecACLCopyContents(x, &apps, &d, &sel)
    print("acceso:", (SecACLCopyAuthorizations(x) as! [String]).map { $0.replacingOccurrences(of: "ACLAuthorization", with: "") }.joined(separator: ","), "→", apps.map { "\(CFArrayGetCount($0)) programas autorizados" } ?? "cualquiera")
}
var salida: CFData?
let ex = SecItemExport(k!, .formatWrappedPKCS8, [], nil, &salida)
print("exportar la clave:", ex == errSecSuccess ? "SE PUEDE (mal)" : "no se puede (\(SecCopyErrorMessageString(ex, nil) as String? ?? "\(ex)"))")
