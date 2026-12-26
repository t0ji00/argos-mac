// Crea «Prueba de firma.app», una app que no hace nada, para probar la sección Firmar sin tocar ningún programa tuyo.
// Uso: swift ejemplo/crear-ejemplo.swift. Queda en salida.noindex/Prueba de firma.app.
import Foundation

let raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent(), fm = FileManager.default
let app = raiz.appendingPathComponent("salida.noindex/Prueba de firma.app"), dentro = app.appendingPathComponent("Contents")
func correr(_ ruta: String, _ args: [String]) throws {
    let p = try Process.run(URL(fileURLWithPath: ruta), arguments: args)
    p.waitUntilExit()
    if p.terminationStatus != 0 { print("Falló: \(ruta)"); exit(1) }
}
try? fm.removeItem(at: app)
try fm.createDirectory(at: dentro.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
let codigo = fm.temporaryDirectory.appendingPathComponent("prueba-de-firma-\(UUID().uuidString).swift")
try "print(\"Hola. Soy la app de prueba.\")\n".write(to: codigo, atomically: true, encoding: .utf8)
defer { try? fm.removeItem(at: codigo) }
try correr("/usr/bin/xcrun", ["swiftc", codigo.path, "-o", dentro.appendingPathComponent("MacOS/prueba").path])
let info: [String: Any] = ["CFBundleIdentifier": "local.ejemplo.prueba-de-firma", "CFBundleExecutable": "prueba", "CFBundleName": "Prueba de firma", "CFBundlePackageType": "APPL"]
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: dentro.appendingPathComponent("Info.plist"))
try correr("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", "local.ejemplo.prueba-de-firma", app.path])
print("Lista: \(app.path)")
