import Foundation
import SwiftUI

// XProtect, el antivirus de macOS. Solo se lee: ni busca actualizaciones, ni cambia ajustes, ni pide contraseña.

struct VersionXP: Equatable { var version = "", fecha: Date? }
struct FotoXP: Equatable {
    var definiciones: VersionXP?, limpiador: VersionXP?
    var alAbrir: Bool?, enSegundoPlano: Bool?
    var ajustes: [(clave: String, valor: Bool?)] = []   // nil: macOS usa su valor por defecto
    var ajustesLeidos = false
    var actividad: ActividadXP?, sinRegistro = "", leido: Date?
    static func == (a: FotoXP, b: FotoXP) -> Bool { a.leido == b.leido }
}
struct ActividadXP: Equatable { var analisis: Date?, terminado: Date?, actualizo: Date?, comportamiento = 0, menciones = 0, lineas = 0 }

private struct VersionJSON: Decodable { let xprotect_bundle_version: String?, xprotect_bundle_install_date: String? }
func interpretarVersionXP(_ t: String) -> VersionXP? {
    guard let v = try? JSONDecoder().decode(VersionJSON.self, from: Data(t.utf8)), let n = v.xprotect_bundle_version, !n.isEmpty else { return nil }
    return VersionXP(version: n, fecha: v.xprotect_bundle_install_date.flatMap { ISO8601DateFormatter().date(from: $0) })
}
func interpretarEstadoXP(_ t: String) -> (alAbrir: Bool?, fondo: Bool?) {
    let j = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any]
    return (j?["xprotect_launch_scans"] as? Bool, j?["xprotect_background_scans"] as? Bool)
}
/// Solo se usa la fecha y qué frase aparece. No se guarda ni se enseña el texto del registro.
func interpretarRegistroXP(_ t: String) -> ActividadXP {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    var a = ActividadXP()
    for l in t.split(separator: "\n") {
        guard l.count > 30, let d = f.date(from: String(l.prefix(19))) else { continue }
        a.lineas += 1
        let x = l.lowercased()
        if x.contains("starting system scan") { a.analisis = d }
        if x.contains("finished system scan") { a.terminado = d }
        if x.contains("performed update") { a.actualizo = d }
        if x.contains("forwarding detection") { a.comportamiento += 1 } else if x.contains("malware") || x.contains("remediated") || x.contains("threat") { a.menciones += 1 }
    }
    return a
}
let ajustesDeActualizacion = [("AutomaticCheckEnabled", "Buscar actualizaciones"), ("AutomaticDownload", "Descargarlas solas"), ("AutomaticallyInstallMacOSUpdates", "Instalar las de macOS"),
                              ("CriticalUpdateInstall", "Instalar las mejoras de seguridad"), ("ConfigDataInstall", "Instalar los datos de seguridad (XProtect)")]
func interpretarAjustes(_ d: [String: Any]) -> [(clave: String, valor: Bool?)] { ajustesDeActualizacion.map { k, _ in (k, (d[k] as? NSNumber)?.boolValue) } }

func leerXP(registro: Bool) -> FotoXP {
    var f = FotoXP()
    let x = "/usr/bin/xprotect"
    f.definiciones = interpretarVersionXP(ejecutar(x, ["version", "--json"], limite: 8).salida)
    if f.definiciones == nil {  // macOS anteriores no tienen esa herramienta
        for b in ["/var/protected/xprotect/XProtect.bundle", "/Library/Apple/System/Library/CoreServices/XProtect.bundle"] where f.definiciones == nil { f.definiciones = deBundle(b) }
    }
    (f.alAbrir, f.enSegundoPlano) = interpretarEstadoXP(ejecutar(x, ["status", "--json"], limite: 8).salida)
    f.limpiador = deBundle("/Library/Apple/System/Library/CoreServices/XProtect.app")
    if let d = NSDictionary(contentsOfFile: "/Library/Preferences/com.apple.SoftwareUpdate.plist") as? [String: Any] { f.ajustes = interpretarAjustes(d); f.ajustesLeidos = true }
    if registro {
        let r = ejecutar("/usr/bin/log", ["show", "--last", "24h", "--style", "compact", "--predicate",
            "subsystem BEGINSWITH[c] \"com.apple.xprotect\" AND (eventMessage CONTAINS \"system scan\" OR eventMessage CONTAINS \"Performed update\" OR eventMessage CONTAINS \"Forwarding detection\" OR eventMessage CONTAINS[c] \"malware\" OR eventMessage CONTAINS[c] \"remediated\" OR eventMessage CONTAINS[c] \"threat\")"], limite: 30)
        if r.codigo == 0 { f.actividad = interpretarRegistroXP(r.salida) } else { f.sinRegistro = r.codigo == -1 ? "La lectura tardó demasiado y se detuvo." : "Tu usuario no puede leer el registro de macOS." }
    }
    f.leido = Date()
    return f
}
private func deBundle(_ r: String) -> VersionXP? {
    guard let d = NSDictionary(contentsOfFile: r + "/Contents/Info.plist"), let v = d["CFBundleShortVersionString"] as? String else { return nil }
    return VersionXP(version: v, fecha: datosDeArchivo(r + "/Contents/Info.plist").map { Date(timeIntervalSince1970: Double($0.st_mtimespec.tv_sec)) })
}
func avisosXP(_ f: FotoXP, ahora: Date = Date()) -> [String] {
    var r: [String] = []
    for (k, v) in f.ajustes where v == false && ["AutomaticCheckEnabled", "CriticalUpdateInstall", "ConfigDataInstall"].contains(k) {
        r.append("«\(ajustesDeActualizacion.first { $0.0 == k }?.1 ?? k)» está desactivado: XProtect puede quedarse anticuado.")
    }
    if let d = f.definiciones?.fecha, ahora.timeIntervalSince(d) > 60 * 86400 { r.append("Las definiciones de XProtect no cambian desde hace más de dos meses. Conviene comprobar si hay actualizaciones.") }
    if f.alAbrir == false { r.append("El análisis al abrir apps está desactivado.") }
    if f.enSegundoPlano == false { r.append("El análisis en segundo plano está desactivado.") }
    return r
}

@MainActor final class CentroXP: ObservableObject {
    @Published var foto: FotoXP?
    @Published var leyendo = false
    func leer() {
        guard !leyendo else { return }
        leyendo = true
        DispatchQueue.global(qos: .userInitiated).async { let f = leerXP(registro: true); DispatchQueue.main.async { self.foto = f; self.leyendo = false } }
    }
}

struct VistaAntivirus: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroXP
    private let nose = "No se pudo comprobar"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Sí: macOS trae su propio antivirus, XProtect. Funciona solo: comprueba las apps al abrirlas por primera vez, cuando cambian y cuando Apple actualiza sus definiciones. También analiza en segundo plano y elimina malware conocido. No tiene un botón para analizar todo el Mac.")
                    .foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                if let f = c.foto { contenido(f) } else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Leyendo el estado de macOS…") }.padding(16) }
            }
            .padding(18)
        }
        .onAppear { if c.foto.map({ Date().timeIntervalSince($0.leido ?? .distantPast) > 60 }) ?? true { c.leer() } }
    }
    @ViewBuilder private func contenido(_ f: FotoXP) -> some View {
        let av = avisosXP(f)
        if !av.isEmpty { Bloque("Conviene revisar") { ajustesDelMac } contenido: { ForEach(av, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } } }
        Bloque("XProtect") { Button("Actualizar") { c.leer() }.disabled(c.leyendo) } contenido: {
            fila("Definiciones de malware", f.definiciones.map { "Versión \($0.version)" } ?? nose, f.definiciones?.fecha.map { "Instaladas: \(fechaCorta($0))" } ?? "")
            fila("Limpieza de malware (XProtect Remediator)", f.limpiador.map { "Versión \($0.version)" } ?? nose, f.limpiador?.fecha.map { "Su archivo es del \(fechaCorta($0))" } ?? "")
            fila("Análisis al abrir apps", si(f.alAbrir), "", f.alAbrir)
            fila("Análisis en segundo plano", si(f.enSegundoPlano), "", f.enSegundoPlano)
        }
        Bloque("Actividad de las últimas 24 horas") { if c.leyendo { ProgressView().controlSize(.small) } } contenido: {
            if let a = f.actividad {
                if a.lineas == 0 { Text("No se encontraron registros en este periodo.") } else {
                    fila("Último análisis en segundo plano", a.analisis.map { "Empezó: \(fechaCorta($0))" } ?? "Sin registro", a.terminado.map { "Terminó: \(fechaCorta($0))" } ?? "")
                    fila("Actualización de definiciones", a.actualizo.map { "Última: \(fechaCorta($0))" } ?? "Sin registro", "")
                    fila("Avisos internos de comportamiento", "\(a.comportamiento)", "macOS no dice qué eran. No significa que hubiera malware.")
                    fila("Registros que mencionan malware o una amenaza", "\(a.menciones)", a.menciones == 0 ? "" : "Puede ser solo el nombre de una comprobación.")
                }
            } else { Text("\(nose). \(f.sinRegistro)") }
            Text("Sale del registro de macOS, que es parcial y se borra con el tiempo. Que no haya registros no demuestra que no haya habido nada.").font(.caption).foregroundStyle(.secondary)
        }
        Bloque("Otras defensas de macOS") { EmptyView() } contenido: {
            fila("Gatekeeper", proteccion("gatekeeper"), "Comprueba la firma de las apps descargadas y que Apple las revisó (notarización) antes de abrirlas.", activo("gatekeeper"))
            fila("Integridad del sistema (SIP)", proteccion("sip"), "Impide que un programa modifique macOS, ni siquiera con tu contraseña.", activo("sip"))
        }
        Bloque("Actualizaciones de seguridad automáticas") { ajustesDelMac } contenido: {
            if f.ajustesLeidos { ForEach(f.ajustes, id: \.clave) { a in fila(ajustesDeActualizacion.first { $0.0 == a.clave }?.1 ?? a.clave, a.valor.map { $0 ? "Activado" : "Desactivado" } ?? "Valor por defecto de macOS", "", a.valor) } }
            else { Text("\(nose): macOS no dejó leer estos ajustes.") }
        }
        Bloque("Qué hace cada uno") { EmptyView() } contenido: {
            Text("XProtect bloquea y elimina malware conocido por Apple. Esta app no lo controla ni ve todo lo que hace.")
            Text("Esta app compara tus archivos con esas mismas reglas y con otras listas, avisa y espera a que decidas. Sus resultados están en la pestaña Protección.")
        }
    }
    private var ajustesDelMac: some View { Button("Abrir Ajustes") { m.hacer(.ajustes("x-apple.systempreferences:com.apple.Software-Update-Settings.extension")) } }
    private func si(_ b: Bool?) -> String { b.map { $0 ? "Activado" : "Desactivado" } ?? nose }
    private func activo(_ id: String) -> Bool? { m.estado.protecciones.first { $0.id == id }?.activo }
    private func proteccion(_ id: String) -> String { si(activo(id)) }
    private func fila(_ t: String, _ v: String, _ nota: String, _ b: Bool? = nil) -> some View { FilaEstado(titulo: t, valor: v, nota: nota, bien: b) }
}

struct FilaEstado: View {
    let titulo: String, valor: String
    var nota = "", bien: Bool?
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(titulo); if !nota.isEmpty { Text(nota).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            Spacer()
            if let bien { Image(systemName: bien ? "checkmark.circle" : "xmark.circle").foregroundStyle(bien ? Color.green : .red).accessibilityHidden(true) }
            Text(verbatim: valor).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
