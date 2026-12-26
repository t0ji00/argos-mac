import Foundation

/// Adónde lleva el botón de una recomendación. La app nunca hace un cambio por su cuenta: las acciones de ⋯ piden confirmación.
enum Accion: Equatable {
    case seccion(Seccion, String?)
    case ajustesMac(String)
    case ajustesApp
}

struct Recomendacion: Identifiable, Equatable {
    let id: String, nivel: Nivel, hacer: String, porque: String
    var detalle = ""
    var accion: Accion?
    var clave = ""  // para el menú de acciones
}

enum PanelMac {
    static let inicio = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    private static let base = "x-apple.systempreferences:"
    static let filevault = base + "com.apple.settings.PrivacySecurity.extension?FileVault"
    static let seguridad = base + "com.apple.settings.PrivacySecurity.extension?Security"
    static let cortafuegos = base + "com.apple.Network-Settings.extension?Firewall"
    static let compartir = base + "com.apple.Sharing-Settings.extension"
    static let notificaciones = base + "com.apple.Notifications-Settings.extension"
    static let recordatorios = base + "com.apple.settings.PrivacySecurity.extension?Privacy_Reminders"
    static let disco = base + "com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
    static let carpetas = base + "com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders"
}

/// Cada hallazgo se convierte en una recomendación con su mismo id, así que nada sale dos veces.
private func desdeHallazgo(_ h: Hallazgo) -> Recomendacion {
    let partes = h.id.split(separator: ":", maxSplits: 1).map(String.init)
    let clase = partes[0], resto = partes.count > 1 ? partes[1] : ""
    var hacer = "Revisa este asunto", accion: Accion?
    switch clase {
    case "prot":
        hacer = ["filevault": "Activa el cifrado del disco", "firewall": "Activa el cortafuegos", "gatekeeper": "Activa el control de apps",
                 "sip": "Activa la integridad del sistema"][resto] ?? hacer
        accion = ["filevault": PanelMac.filevault, "firewall": PanelMac.cortafuegos, "gatekeeper": PanelMac.seguridad][resto].map(Accion.ajustesMac)
    case "remoto":
        hacer = "Decide si necesitas este programa de control remoto"
        accion = .seccion(.procesos, "Que no son de Apple")
    case "malware":
        hacer = "No abras este archivo y compruébalo"
        accion = .seccion(.proteccion, nil)
    case "lista":
        hacer = "Comprueba esta conexión cuanto antes"
        accion = .seccion(.conexiones, "Internet")
    case "comportamiento":
        hacer = "Revisa qué ha hecho este programa"
        accion = .seccion(.proteccion, nil)
    case "senuelo":
        hacer = "Comprueba si algo está cambiando tus archivos"
        accion = .seccion(.proteccion, nil)
    case "terminados":
        hacer = "Reinicia este programa si va mal"
        accion = .seccion(.procesos, nil)
    case "raro":
        hacer = "Averigua qué es este programa"
        accion = .seccion(.procesos, "Sin firma verificada")
    case "firma":
        hacer = h.nivel == .alta ? "Reinstala este programa desde su web oficial" : "Comprueba de dónde salió este programa"
        accion = .seccion(.procesos, "Sin firma verificada")
    case "puerto":
        hacer = "Cierra el puerto \(resto) si no lo usas"
        accion = ["22", "445", "3283", "5900"].contains(resto) ? .ajustesMac(PanelMac.compartir) : .seccion(.puertos, "Abiertos a la red")
    case "entrante":
        hacer = "Comprueba quién se conecta a tu Mac"
        accion = .seccion(.conexiones, "Entrantes")
    case "destino":
        hacer = "Revisa esta conexión"
        accion = .seccion(.conexiones, "Internet")
    case "inicio":
        hacer = h.nivel == .baja ? "Quita este resto del inicio automático" : "Comprueba este inicio automático"
        accion = .seccion(.inicio, nil)
    case "agente-puerto":
        hacer = "Comprueba si este agente debe estar abierto a la red"
        accion = .seccion(.agentes, nil)
    case "agente-rojo":
        hacer = "Revisa lo que ha lanzado este agente"
        accion = .seccion(.agentes, nil)
    case "borrado":
        hacer = "Reinicia este programa"
        accion = .seccion(.procesos, nil)
    case "marca":
        hacer = "Revisa lo que marcaste como sospechoso"
        let destino: [String: Seccion] = ["programa": .procesos, "puerto": .puertos, "conexion": .conexiones, "inicio": .inicio, "extension": .extensiones, "cookie": .cookies]
        accion = resto.split(separator: "|").first.flatMap { destino[String($0)] }.map { .seccion($0, nil) }
    default: break
    }
    return Recomendacion(id: h.id, nivel: h.nivel, hacer: hacer, porque: h.titulo + ". " + h.consejo, detalle: h.detalle, accion: accion, clave: h.clave)
}

/// Solo usa datos ya leídos. `notificaciones` es nil mientras no se sepa si están permitidas.
func recomendar(_ e: Estado, arranque: Bool, notificaciones: Bool?) -> [Recomendacion] {
    var r = e.hallazgos.map(desdeHallazgo)
    if e.redParcial {
        r.append(Recomendacion(id: "rec:compartir", nivel: .media, hacer: "Comprueba si Sesión remota y Compartir pantalla están desactivados",
                               porque: "macOS no deja que esta app vea los puertos del sistema, así que no puede avisarte si están abiertos. Míralo en General > Compartir.",
                               accion: .ajustesMac(PanelMac.compartir)))
    }
    if notificaciones == false {
        r.append(Recomendacion(id: "rec:notificaciones", nivel: .media, hacer: "Activa las notificaciones",
                               porque: "Ahora no están permitidas, así que solo verás los cambios si abres Argos. Se activan en Ajustes > Avisos.", accion: .ajustesMac(PanelMac.notificaciones)))
    }
    let amplias = e.extensiones.filter { $0.todosLosSitios && !$0.v.marcado }.count
    if amplias > 0 {
        r.append(Recomendacion(id: "rec:extensiones", nivel: .baja, hacer: "Quita las extensiones que no uses",
                               porque: "\(amplias) de \(e.extensiones.count) pueden leer todos los sitios que visitas. Se quitan desde el propio navegador.",
                               accion: .seccion(.extensiones, "Leen todos los sitios")))
    }
    let rastreo = e.cookies.filter { $0.rastreo && !$0.v.marcado }.count
    if rastreo > 0 {
        r.append(Recomendacion(id: "rec:cookies", nivel: .baja, hacer: "Borra las cookies de rastreo",
                               porque: "Hay \(rastreo) de rastreadores conocidos. En los ajustes de privacidad del navegador puedes borrar solo los datos de esos sitios, sin cerrar tus otras sesiones.",
                               accion: .seccion(.cookies, "De rastreo")))
    }
    if !arranque {
        r.append(Recomendacion(id: "rec:arranque", nivel: .baja, hacer: "Abre Argos al iniciar sesión",
                               porque: "Está desactivado: después de reiniciar, nadie vigila hasta que abras la app.", accion: .ajustesApp))
    }
    return r.enumerated().sorted { ($0.element.nivel, $0.offset) < ($1.element.nivel, $1.offset) }.map(\.element)
}

/// Frase de estado. Solo habla de lo que la app ha revisado.
func fraseEstado(_ pendientes: [Hallazgo], revisado: Bool) -> String {
    guard revisado else { return "Haciendo la primera revisión…" }
    if pendientes.isEmpty { return "No hay asuntos pendientes en lo que la app ha podido revisar." }
    let niveles = [(Nivel.alta, "de nivel alto"), (.media, "de nivel medio"), (.baja, "de nivel bajo")].compactMap { n, t -> String? in
        let c = pendientes.filter { $0.nivel == n }.count
        return c == 0 ? nil : "\(c) \(t)"
    }
    return (pendientes.count == 1 ? "1 asunto por revisar: " : "\(pendientes.count) asuntos por revisar: ") + niveles.joined(separator: ", ") + "."
}
