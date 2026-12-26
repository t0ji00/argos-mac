import Security
import SwiftUI

// «Permisos de Argos»: qué puede pedir, para qué y si lo tiene. Mirar esta pantalla no pide ninguno.

struct PermisoArgos: Identifiable, Equatable {
    enum Estado: String { case si = "Concedido", no = "No concedido", cada = "Se pide cada vez", nose = "No se puede saber sin pedirlo", apagado = "Apagado" }
    var nombre: String, para: String, estado: Estado, enlace: String?
    var id: String { nombre }
}

/// Lo que hace falta para la lista, aparte para poder probarla.
struct HechosPermisos { let notificaciones: Bool?, recordatorios: PermisoRec, disco: Bool, arranque: Bool }

func permisosDeArgos(_ h: HechosPermisos) -> [PermisoArgos] {
    [PermisoArgos(nombre: "Notificaciones", para: "Avisarte en este Mac de lo que cambia.", estado: h.notificaciones == true ? .si : .no, enlace: PanelMac.notificaciones),
     PermisoArgos(nombre: "Recordatorios", para: "Avisarte también en el iPhone, si lo enciendes en Avisos. macOS solo sabe dar acceso a todos; Argos toca únicamente los que crea él.", estado: h.recordatorios == .concedido ? .si : .no, enlace: PanelMac.recordatorios),
     PermisoArgos(nombre: "Acceso total al disco", para: "Ver las cookies de Safari y de los navegadores que macOS protege. Es el permiso más amplio: si no te interesan, no lo des.", estado: h.disco ? .si : .no, enlace: PanelMac.disco),
     PermisoArgos(nombre: "Documentos, Escritorio y Descargas", para: "Solo si activas los señuelos o la vigilancia de Descargas, o eliges algo que esté ahí.", estado: h.disco ? .si : .nose, enlace: PanelMac.carpetas),
     PermisoArgos(nombre: "Abrir al iniciar sesión", para: "Empezar a vigilar sin que tengas que abrirlo.", estado: h.arranque ? .si : .apagado, enlace: PanelMac.inicio),
     PermisoArgos(nombre: "Contraseña de administrador", para: "Cambiar el cortafuegos, ver sus reglas activas, firmar y sellar. La escribes en el aviso de macOS: Argos no la ve ni la guarda.", estado: .cada, enlace: nil)]
}

/// macOS solo deja abrir este archivo a quien tiene Acceso total. Se abre y se cierra sin leer nada, y nunca hace salir un aviso.
func hayAccesoTotal(_ ruta: String = "/Library/Application Support/com.apple.TCC/TCC.db") -> Bool {
    let f = open(ruta, O_RDONLY | O_CLOEXEC)
    if f >= 0 { close(f) }
    return f >= 0
}

/// Con Hardened Runtime macOS no deja que otro programa meta código en Argos para aprovechar sus permisos.
func protegidoContraInyeccion() -> Bool {
    var c: SecCode?, s: SecStaticCode?, i: CFDictionary?
    guard SecCodeCopySelf([], &c) == errSecSuccess, let c, SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let s,
          SecCodeCopySigningInformation(s, [], &i) == errSecSuccess, let f = (i as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32 else { return false }
    return f & 0x10000 != 0
}

/// Deja los datos de Argos legibles solo para este usuario. No entra en la cuarentena: lo guardado allí conserva sus permisos.
func apretarPermisos(_ carpeta: URL) {
    let fm = FileManager.default
    func una(_ d: URL) {
        var s = stat()
        guard lstat(d.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid() else { return }
        if s.st_mode & 0o077 != 0 { chmod(d.path, 0o700) }
        for n in (try? fm.contentsOfDirectory(atPath: d.path)) ?? [] {
            let r = d.path + "/" + n
            if lstat(r, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_uid == getuid(), s.st_mode & 0o177 != 0 { chmod(r, 0o600) }
        }
    }
    [carpeta, carpeta.appendingPathComponent("Listas"), carpeta.appendingPathComponent("Inventarios")].forEach(una)
}

struct VistaPermisos: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var tel: AvisosIphone
    var ejemplo: HechosPermisos?
    @EstadoLocal private var disco = false
    var body: some View {
        let h = ejemplo ?? HechosPermisos(notificaciones: m.notificaciones, recordatorios: tel.permiso, disco: disco, arranque: m.arranque)
        Form {
            Section {
                ForEach(permisosDeArgos(h)) { p in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.nombre)
                            Text(p.para).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(p.estado.rawValue).foregroundStyle(p.estado == .si ? .primary : .secondary).multilineTextAlignment(.trailing)
                            if let e = p.enlace { Button("Abrir Ajustes") { m.hacer(.ajustes(e)) }.controlSize(.small).accessibilityLabel("Abrir Ajustes: \(p.nombre)") }
                        }
                        .frame(width: 150, alignment: .trailing)
                    }
                }
            } header: { Text("Permisos de Argos") } footer: {
                Text("Mirar esta lista no pide nada. Argos no usa la cámara, el micrófono, los contactos, la ubicación, la grabación de pantalla ni Accesibilidad.").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Protección contra código ajeno", value: ejemplo != nil || protegidoContraInyeccion() ? "Activada" : "No activada")
                Text("Por internet solo descarga las listas de Protección y pregunta nombres al DNS. Los avisos del iPhone los lleva iCloud.").font(.caption).foregroundStyle(.secondary)
            } header: { Text("La propia app") }
        }
        .formStyle(.grouped)
        .onAppear { mirar() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in mirar() }
    }
    private func mirar() { guard ejemplo == nil else { return }; tel.mirar(); m.mirarNotificaciones(); disco = hayAccesoTotal() }
}
