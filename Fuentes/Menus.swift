import AppKit
import SwiftUI

// Qué se puede hacer con cada cosa, la confirmación y el botón ⋯.

enum Orden {
    case pausar([SelloProceso]), reanudar([SelloProceso]), cerrar([SelloProceso], forzar: Bool)
    case cuarentena(Objetivo, forzar: Bool), desactivar(ItemInicio), restaurar(Retirado), señuelos(Bool), cortafuegos(CambioFw), firma(OrdenFirma)
}

/// Lo que se enseña antes de actuar. Sin `orden` es solo una explicación.
struct Peticion: Identifiable {
    let id = UUID()
    var titulo: String, nombre: String, ruta: String
    var firma: Firma?
    var pasara: [String]
    var boton = "", peligro = true, accion = "", orden: Orden?
    var etiqueta = "Programa", exacta: [String] = [], tituloExacta = "Regla exacta", siguiente: [Peticion] = []  // siguiente: hay que confirmar dos veces
}

enum Gesto { case irAProceso(Int), linea(Proceso), quitarIncidente(String), pedir(Peticion), finder(String), copiar(String), navegador(String, String), ajustes(String), seguir(Proceso), dejarDeSeguir(String, String), cortafuegos(CambioFw), firmar(String), sellarDe(Int), sellar(String) }

struct OpcionMenu: Identifiable {
    let id = UUID()
    var titulo = "", icono = "", gesto: Gesto?, hijos: [OpcionMenu] = []
    var esSeparador: Bool { titulo.isEmpty }
    static let separador = OpcionMenu()
}

// MARK: - Entradas por tipo

private let avisoTrabajo = "Puedes perder el trabajo que no hayas guardado en ese programa."
private let avisoRed = "La app no puede cortar una sola conexión de un programa. Al cerrarlo se cortan todas las suyas. También puedes bloquear la dirección: afecta a todos los programas y pide tu contraseña."

private func finder(_ ruta: String) -> [OpcionMenu] {
    ruta.hasPrefix("/") ? [OpcionMenu(titulo: "Mostrar en Finder", icono: "folder", gesto: .finder(ruta))] : []
}
private func copiar(_ lineas: [String]) -> OpcionMenu {
    OpcionMenu(titulo: "Copiar detalles", icono: "doc.on.doc", gesto: .copiar(lineas.filter { !$0.hasSuffix(": ") }.joined(separator: "\n")))
}
private func describirFirma(_ f: Firma) -> String { f.tipo.rawValue + (f.autor.isEmpty ? "" : ", " + f.autor) }

/// El agente al que pertenece un proceso, para avisar de que se corta su tarea.
private func agenteDe(_ pid: Int, _ e: Estado) -> Agente? { e.agentes.first { a in a.procesos.contains { $0.pid == pid } } }

/// `extra` se añade a la confirmación: lo usan puertos y conexiones.
func accionesDeProceso(_ p: Proceso, _ e: Estado, familia: [Proceso] = [], agente: Agente? = nil, extra: [String] = []) -> [OpcionMenu] {
    if let m = motivoBloqueo(pid: p.pid, ruta: p.ruta, uid: p.uid) {
        return [OpcionMenu(titulo: "Por qué no se puede cerrar…", icono: "lock", gesto: .pedir(Peticion(titulo: "No se puede actuar sobre \(p.nombre)", nombre: p.nombre, ruta: p.ruta, firma: p.firma, pasara: [m] + extra)))]
    }
    let sellos = ([p] + familia).map { SelloProceso(pid: $0.pid, inicio: $0.inicio, ruta: $0.ruta) }, nombre = agente?.producto ?? p.nombre
    let suyos = familia.isEmpty ? "" : familia.count == 1 ? " y el proceso que ha lanzado" : " y los \(familia.count) procesos que ha lanzado"
    var corta: [String] = []
    if let a = agente ?? agenteDe(p.pid, e) {
        corta.append(a.raiz.pid == p.pid ? "\(a.producto) es un agente de IA: la tarea que esté haciendo se corta." : "Lo lanzó \(a.producto): la tarea que esté haciendo puede fallar.")
        if a.raiz.pid == p.pid, !a.otros.isEmpty { corta.append("También se pueden cortar los agentes que lanzó: \(Set(a.otros).sorted().joined(separator: ", ")).") }
    }
    func pedir(_ t: String, _ boton: String, _ pasara: [String], _ o: Orden, peligro: Bool = true) -> Gesto {
        .pedir(Peticion(titulo: "¿\(t) \(nombre)\(suyos)?", nombre: "\(p.nombre) (PID \(p.pid))", ruta: p.ruta, firma: p.firma, pasara: pasara + corta + extra, boton: boton, peligro: peligro, accion: boton, orden: o))
    }
    var r: [OpcionMenu] = []
    if p.parado {
        r.append(OpcionMenu(titulo: "Reanudar…", icono: "play", gesto: .pedir(Peticion(titulo: "¿Reanudar \(nombre)?", nombre: "\(p.nombre) (PID \(p.pid))", ruta: p.ruta, firma: p.firma,
                                                                                   pasara: ["Sigue desde donde se quedó."], boton: "Reanudar", peligro: false, accion: "Reanudar", orden: .reanudar(sellos)))))
    } else {
        r.append(OpcionMenu(titulo: "Pausar…", icono: "pause", gesto: pedir("Pausar", "Pausar", ["Deja de responder hasta que lo reanudes. No se cierra y no pierde nada, aunque sus conexiones pueden caducar."], .pausar(sellos), peligro: false)))
    }
    r.append(OpcionMenu(titulo: "Cerrar…", icono: "xmark.circle", gesto: pedir("Cerrar", "Cerrar", ["Recibe la orden de cerrarse. Si no lo hace, podrás forzarlo.", avisoTrabajo], .cerrar(sellos, forzar: false))))
    return r
}

func cuarentena(_ ruta: String, _ f: Firma, _ e: Estado) -> OpcionMenu {
    switch objetivoDeCuarentena(ruta, f) {
    case .failure(let x):
        return OpcionMenu(titulo: "Por qué no va a cuarentena…", icono: "lock", gesto: .pedir(Peticion(titulo: "No se puede poner en cuarentena", nombre: (ruta as NSString).lastPathComponent, ruta: ruta, firma: f, pasara: [x.mensaje])))
    case .success(let o):
        let dentro = e.procesos.filter { dentroDe($0.ruta, o.ruta) }
        var pasara = [dentro.isEmpty ? "No tiene procesos en marcha." : "Se cierra lo que tenga en marcha: \(dentro.count == 1 ? "1 proceso" : "\(dentro.count) procesos"). " + avisoTrabajo,
                      "Se mueve a la carpeta de cuarentena de Argos, donde no se puede abrir. No se borra nada.",
                      "Lo devuelves a su sitio con «Restaurar», en Historial > Acciones."]
        if o.ruta.contains("/homebrew/") || o.ruta.hasPrefix("/usr/local/") { pasara.append("Está en una carpeta de herramientas compartidas: otros programas que lo usen dejarán de funcionar.") }
        for a in Set(e.agentes.filter { dentroDe($0.raiz.ruta, o.ruta) }.map(\.producto)).sorted() { pasara.append("\(a) es un agente de IA: la tarea que esté haciendo se corta.") }
        return OpcionMenu(titulo: "Poner en cuarentena…", icono: "archivebox", gesto: .pedir(Peticion(titulo: "¿Poner \(o.nombre) en cuarentena?", nombre: o.nombre, ruta: o.ruta, firma: f, pasara: pasara,
                                                                                                 boton: "Poner en cuarentena", accion: "Cuarentena", orden: .cuarentena(o, forzar: false))))
    }
}

protocol Accionable: Clasificable { func acciones(_ e: Estado) -> [OpcionMenu] }
func entradas<T: Accionable>(_ x: T, _ e: Estado) -> [OpcionMenu] { x.acciones(e) }

extension Proceso: Accionable {
    var sello: SelloProceso { SelloProceso(pid: pid, inicio: inicio, ruta: ruta) }
    func acciones(_ e: Estado) -> [OpcionMenu] {
        // Un proceso terminado no se puede pausar ni cerrar: ya no existe, solo queda su número.
        if zombi {
            return (padre.isEmpty ? [] : [OpcionMenu(titulo: "Ir al programa que lo abrió", icono: "arrow.up.forward", gesto: .irAProceso(ppid))])
                + [copiar(["Proceso terminado", "PID: \(pid)", "Lo abrió: \(padre)", "PID de quien lo abrió: \(ppid)", explicacionTerminado])]
        }
        return accionesDeProceso(self, e) + [cuarentena(ruta, firma, e)] + firmarOSellar(self) + [.separador] + finder(ruta)
            + [OpcionMenu(titulo: "Ver línea de tiempo", icono: "clock.arrow.circlepath", gesto: .linea(self))]
            + (mio && e.fichas[pid]?.producto == nil ? [OpcionMenu(titulo: "Seguir como agente", icono: "sparkles", gesto: .seguir(self))] : [])
            + [copiar(["Programa: \(nombre)", "Ruta: \(ruta)", "PID: \(pid)", "Usuario: \(usuario)", "Firma: \(describirFirma(firma))", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}

/// Los scripts no se firman: se sellan. Lo de Apple y lo del sistema no tiene entrada.
private func firmarOSellar(_ p: Proceso) -> [OpcionMenu] {
    guard p.mio, p.ruta.hasPrefix("/") else { return [] }
    if esInterprete(p.ruta) { return [OpcionMenu(titulo: "Sellar su script…", icono: "seal", gesto: .sellarDe(p.pid))] }
    return p.firma.tipo == .apple ? [] : [OpcionMenu(titulo: "Firmar…", icono: "signature", gesto: .firmar(p.ruta))]
}

/// El programa que hay detrás de un puerto o una conexión.
private func responsable(_ pid: Int, _ programa: String, _ ruta: String, _ f: Firma, _ e: Estado, _ extra: String) -> [OpcionMenu] {
    if let p = e.procesos.first(where: { $0.pid == pid }) { return accionesDeProceso(p, e, extra: [extra]) + [cuarentena(p.ruta, p.firma, e)] }
    return [OpcionMenu(titulo: "Por qué no se puede cerrar…", icono: "lock", gesto: .pedir(Peticion(titulo: "No se puede actuar sobre \(programa)", nombre: programa, ruta: ruta, firma: f,
                                                                                               pasara: ["macOS no deja ver qué proceso es, o ya ha terminado.", extra])))]
}
private let porQueNoCortar = OpcionMenu(titulo: "Por qué no se corta solo la conexión…", icono: "questionmark.circle",
                                     gesto: .pedir(Peticion(titulo: "Cortar una sola conexión", nombre: "", ruta: "", pasara: [avisoRed])))

extension Puerto: Accionable {
    private var bloquear: [OpcionMenu] {
        guard expuesto, (1...65535).contains(puerto) else { return [] }
        return [OpcionMenu(titulo: "Bloquear entrada…", icono: "nosign", gesto: .cortafuegos(.agregar(ReglaPf(sentido: .entra, proto: proto.uppercased().hasPrefix("UDP") ? .udp : .tcp, puerto: String(puerto)))))]
    }
    func acciones(_ e: Estado) -> [OpcionMenu] {
        responsable(pid, programa, ruta, firma, e, "Se cierra el programa entero, con todos sus puertos. La app no puede cerrar un solo puerto, pero sí bloquear lo que entra por él.") + bloquear + [.separador] + finder(ruta)
            + [copiar(["Puerto: \(puerto) \(proto)", "Servicio: \(servicio)", "Quién puede entrar: \(acceso)", "Programa: \(programa)", "Ruta: \(ruta)", "PID: \(pid)", "Firma: \(describirFirma(firma))", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}
extension Conexion: Accionable {
    private var bloquear: [OpcionMenu] {
        guard alcance == .internet || alcance == .red, let r = RangoIP(ip.components(separatedBy: "%")[0]) else { return [] }
        return [OpcionMenu(titulo: "Bloquear esta dirección…", icono: "nosign", gesto: .cortafuegos(.agregar(ReglaPf(direccion: r.texto))))]
    }
    func acciones(_ e: Estado) -> [OpcionMenu] {
        responsable(pid, programa, ruta, firma, e, avisoRed) + bloquear + [porQueNoCortar, .separador] + finder(ruta)
            + [copiar(["Programa: \(programa)", "Ruta: \(ruta)", "PID: \(pid)", "Dirección: \(direccion)", "Con: \(pareja)", "Destino u origen: \(destino)", "IP: \(ip)", "Puerto: \(puerto) \(proto)",
                       "Alcance: \(textoAlcance)", "Firma: \(describirFirma(firma))", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}
extension ItemInicio: Accionable {
    var esMio: Bool { (archivo as NSString).deletingLastPathComponent == carpetaInicioUsuario }
    func acciones(_ e: Estado) -> [OpcionMenu] {
        var r: [OpcionMenu] = []
        if esMio {
            r.append(OpcionMenu(titulo: "Desactivar…", icono: "power", gesto: .pedir(Peticion(titulo: "¿Desactivar el inicio de \(etiqueta)?", nombre: etiqueta, ruta: archivo, firma: firma, pasara: [
                "Deja de arrancar solo. Si ahora está en marcha, se detiene.", "Su archivo se mueve a la carpeta de Argos; el programa no se toca y no se borra nada.",
                "Lo vuelves a activar en Historial > Acciones."], boton: "Desactivar", accion: "Desactivar inicio", orden: .desactivar(self)))))
        } else {
            let texto = archivo == "crontab"
                ? ["Es una tarea programada con cron. Para quitarla, abre Terminal, escribe «crontab -e» y borra su línea."]
                : deApp || esExtension ? ["Forma parte de una app. Se apaga en Ajustes del Sistema > General > Ítems de inicio y extensiones, o en los ajustes de la propia app.", "No borres su archivo: la app dejaría de tener una firma válida."]
                : ["Es para todo el Mac, y cambiarlo requiere un administrador. Esta app no pide esa contraseña.",
                   "Lo más seguro es desinstalar la app a la que pertenece, o desactivarla en Ajustes del Sistema > General > Ítems de inicio.",
                   "Si no queda otra, muestra el archivo en Finder y muévelo a otra carpeta: Finder te pedirá la contraseña. Reinicia después."]
            r.append(OpcionMenu(titulo: "Cómo desactivarlo…", icono: "questionmark.circle", gesto: .pedir(Peticion(titulo: "Desactivar \(etiqueta)", nombre: etiqueta, ruta: archivo, firma: firma, pasara: texto))))
        }
        // Mover o refirmar una pieza suelta estropearía la app a la que pertenece.
        let suelto = !deApp && !esExtension
        if suelto, !interprete, programa.hasPrefix("/") { r.append(cuarentena(programa, firma, e)); if firma.tipo != .apple { r.append(OpcionMenu(titulo: "Firmar…", icono: "signature", gesto: .firmar(programa))) } }
        else if suelto, let s = orden.split(separator: " ").map(String.init).first(where: { $0.hasPrefix("/") && !($0 as NSString).pathExtension.isEmpty }) { r.append(OpcionMenu(titulo: "Sellar su script…", icono: "seal", gesto: .sellar(s))) }
        return r + [.separador] + finder(archivo)
            + [copiar(["Inicio automático: \(etiqueta)", "Archivo: \(archivo)", "Alcance: \(tipo)", "Ejecuta: \(ordenVisible)", "Firma: \(describirFirma(firma))", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}

/// Las páginas internas de cada navegador. La app no modifica sus datos.
private let navegadores: [String: (id: String, esquema: String)] = [
    "Chrome": ("com.google.Chrome", "chrome"), "Edge": ("com.microsoft.edgemac", "edge"), "Brave": ("com.brave.Browser", "brave"), "Vivaldi": ("com.vivaldi.Vivaldi", "vivaldi"),
    "Arc": ("company.thebrowser.Browser", "chrome"), "Opera": ("com.operasoftware.Opera", "opera"), "Chromium": ("org.chromium.Chromium", "chrome"),
    "Firefox": ("org.mozilla.firefox", ""), "Safari": ("com.apple.Safari", "")]
func idDeNavegador(_ n: String) -> String { navegadores[n]?.id ?? "" }
func paginaDeExtension(_ n: String, _ clave: String) -> String { (navegadores[n]?.esquema ?? "chrome") + "://extensions/?id=" + clave }
func paginaDeCookies(_ n: String) -> String {
    let e = navegadores[n]?.esquema ?? ""
    return e.isEmpty ? "" : e == "edge" ? "edge://settings/privacy" : e + "://settings/content/all"
}

extension Extension_: Accionable {
    func acciones(_ e: Estado) -> [OpcionMenu] {
        [OpcionMenu(titulo: "Quitar en \(navegador)…", icono: "arrow.up.forward.app", gesto: .navegador(navegador, paginaDeExtension(navegador, clave))), .separador,
         copiar(["Extensión: \(nombre)", "Identificador: \(clave)", "Versión: \(version)", "Navegador: \(navegador), \(perfil)", "Acceso: \(acceso)", "Permisos: \(permisos)", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}
extension Cookie: Accionable {
    func acciones(_ e: Estado) -> [OpcionMenu] {
        [OpcionMenu(titulo: "Borrar en \(navegador)…", icono: "arrow.up.forward.app", gesto: .navegador(navegador, paginaDeCookies(navegador))), .separador,
         copiar(["Cookie: \(nombre)", "Sitio: \(sitio)", "Navegador: \(navegador), \(perfil)", "Color: \(v.clase.texto). \(v.motivo)"])]
    }
}

func entradas(_ a: Agente, _ e: Estado) -> [OpcionMenu] {
    let familia = a.procesos.filter { $0.pid != a.raiz.pid }
    return accionesDeProceso(a.raiz, e, familia: familia, agente: a) + firmarOSellar(a.raiz) + [.separador] + finder(a.raiz.ruta)
        + [OpcionMenu(titulo: "Quitar de Agentes", icono: "eye.slash", gesto: .dejarDeSeguir(a.claveIA, a.producto))]
        + [copiar(["Agente: \(a.producto)", "Ruta: \(a.raiz.ruta)", "PID: \(a.raiz.pid)", "Carpeta de trabajo: \(a.carpeta)", "Procesos: \(a.procesos.count)", "Firma: \(describirFirma(a.raiz.firma))"])]
}

/// Acciones de un asunto de «Para revisar»: las del elemento que lo causó.
func entradasDeAsunto(_ clave: String, _ e: Estado) -> [OpcionMenu] {
    guard !clave.isEmpty else { return [] }
    if clave.hasPrefix("archivo|") { return entradasDeArchivo(String(clave.dropFirst(8)), e) }
    if clave.hasPrefix("incidente|") { return e.guardia.incidentes.first { $0.clave == clave.dropFirst(10) }.map { entradasDeIncidente($0, e) } ?? [] }
    let ps = e.procesos.filter { $0.claveMarca == clave }
    if ps.count > 1 {
        return ps.prefix(12).map { OpcionMenu(titulo: "\($0.nombre) (PID \($0.pid))", icono: "cpu", hijos: $0.acciones(e)) }
    }
    if let p = ps.first { return p.acciones(e) }
    return e.puertos.first { $0.claveMarca == clave }?.acciones(e) ?? e.conexiones.first { $0.claveMarca == clave }?.acciones(e) ?? e.inicio.first { $0.claveMarca == clave }?.acciones(e)
        ?? e.extensiones.first { $0.claveMarca == clave }?.acciones(e) ?? e.cookies.first { $0.claveMarca == clave }?.acciones(e) ?? [OpcionMenu(titulo: "Ya no está: no hay nada que hacer", icono: "checkmark.circle")]
}

// MARK: - Botón ⋯ y menú contextual

/// Menú que se crea al pulsar, para no mantener un control completo en cada una de los cientos de filas.
@MainActor final class MenuMarcar: NSObject {
    private var hechos: [() -> Void] = []
    @objc private func elegir(_ i: NSMenuItem) { hechos[i.tag]() }

    private func item(_ t: String, _ icono: String, _ f: @escaping () -> Void) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: #selector(elegir), keyEquivalent: "")
        i.target = self
        i.tag = hechos.count
        i.image = NSImage(systemSymbolName: icono, accessibilityDescription: nil)
        hechos.append(f)
        return i
    }
    private func poner(_ x: [OpcionMenu], en menu: NSMenu, _ m: Modelo) {
        menu.autoenablesItems = false
        for e in x {
            if e.esSeparador { menu.addItem(.separator()); continue }
            let i = item(e.titulo, e.icono) { if let g = e.gesto { m.hacer(g) } }
            if !e.hijos.isEmpty { let s = NSMenu(); poner(e.hijos, en: s, m); i.action = nil; i.submenu = s }
            menu.addItem(i)
        }
    }

    typealias Marcador = (MenuMarcar, NSMenu) -> Void
    static func color<T: Clasificable>(_ items: [T], _ m: Modelo) -> Marcador {
        { yo, menu in
            let titulo = NSMenuItem(title: "Marcar solo cambia el color", action: nil, keyEquivalent: "")
            titulo.isEnabled = false
            menu.addItem(titulo)
            for c in Clase.marcables {
                let i = yo.item(c.texto, c.icono) { m.marcar(items, c) }
                if items.count == 1, items[0].v.marcado, items[0].v.clase == c { i.state = .on }
                menu.addItem(i)
            }
            menu.addItem(yo.item("Automático", "arrow.uturn.backward") { m.marcar(items, nil) })
        }
    }

    static func mostrar(_ x: [OpcionMenu], _ m: Modelo, marcar: Marcador? = nil) {
        let yo = MenuMarcar(), menu = NSMenu()
        yo.poner(x, en: menu, m)
        if let marcar { if !x.isEmpty { menu.addItem(.separator()) }; marcar(yo, menu) }
        withExtendedLifetime(yo) { _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    }
}

struct BotonAcciones: View {
    @EnvironmentObject var m: Modelo
    let entradas: () -> [OpcionMenu]
    var marcar: (() -> MenuMarcar.Marcador)?
    var body: some View {
        Button { MenuMarcar.mostrar(entradas(), m, marcar: marcar?()) } label: { Image(systemName: "ellipsis.circle") }
            .buttonStyle(.borderless).accessibilityLabel("Acciones").help("Acciones")
    }
}

struct BotonesEntradas: View {
    let x: [OpcionMenu], m: Modelo
    var body: some View {
        ForEach(x) { e in
            if e.esSeparador { Divider() } else { Button { if let g = e.gesto { m.hacer(g) } } label: { Label(e.titulo, systemImage: e.icono) } }
        }
    }
}

// MARK: - Confirmación

/// Cancelar es el botón por defecto: Intro y Escape no hacen nada.
struct VistaConfirmar: View {
    let p: Peticion, cerrar: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: p.orden == nil && p.siguiente.isEmpty ? "info.circle" : p.peligro ? "exclamationmark.triangle" : "questionmark.circle").font(.system(size: 28))
                    .foregroundStyle((p.orden != nil || !p.siguiente.isEmpty) && p.peligro ? Color.orange : .accentColor).accessibilityHidden(true)
                Text(verbatim: p.titulo).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }
            if !p.nombre.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    fila(p.etiqueta, p.nombre)
                    if !p.ruta.isEmpty { fila("Ruta", p.ruta) }
                    if let f = p.firma { fila("Firma", f.tipo.rawValue + (f.autor.isEmpty ? "" : ", " + f.autor)) }
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                if p.orden != nil { Text("Qué va a pasar").font(.headline) }
                ForEach(p.pasara, id: \.self) { Text(verbatim: (p.pasara.count > 1 ? "• " : "") + $0).fixedSize(horizontal: false, vertical: true) }
            }
            if !p.exacta.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.tituloExacta).font(.headline)
                    ForEach(p.exacta, id: \.self) { Text(verbatim: $0).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
            }
            HStack {
                Spacer()
                if p.orden == nil, p.siguiente.isEmpty {
                    Button("Entendido") { cerrar(false) }.keyboardShortcut(.defaultAction)
                } else {
                    Button(p.boton, role: p.peligro ? .destructive : nil) { cerrar(true) }
                    Button("Cancelar") { cerrar(false) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 520)
        .onExitCommand { cerrar(false) }
    }
    private func fila(_ t: String, _ v: String) -> some View {
        GridRow { Text(t).foregroundStyle(.secondary); Text(verbatim: v).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}

/// Resultado de la última acción, arriba de cualquier sección.
struct AvisoAccion: View {
    @EnvironmentObject var m: Modelo
    var body: some View {
        if let t = m.enCurso {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(t); Spacer() }.padding(12).modifier(Panel()).padding([.horizontal, .top], 14)
        } else if let r = m.ultimo {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: r.ok ? "checkmark.circle" : "exclamationmark.triangle").foregroundStyle(r.ok ? Color.green : .orange).accessibilityHidden(true)
                Text(verbatim: r.texto).textSelection(.enabled)
                Spacer()
                Button("Ver acciones") { m.ultimo = nil; m.recorrido.ir(.historial, filtro: "Acciones") }
                Button { m.ultimo = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Ocultar")
            }
            .padding(12).modifier(Panel()).padding([.horizontal, .top], 14)
        }
    }
}

// MARK: - Hacer

extension Modelo {
    func hacer(_ g: Gesto) {
        switch g {
        case .pedir(let p): peticion = p
        case .irAProceso(let pid): recorrido.ir(.procesos); irAPid = pid
        case .seguir(let p): let k = claveIA(p); seguirAgente(k.clave, k.nombre, true); ultimo = Resultado(ok: true, texto: "\(k.nombre) saldrá en Agentes.")
        case .dejarDeSeguir(let k, let n): seguirAgente(k, n, false)
        case .linea(let p):
            motor.guardia.pedirLinea(p) { k in DispatchQueue.main.async { self.lineaPedida = k; self.recorrido.ir(.proteccion) } }
        case .cortafuegos(let c): pedirFw(c)
        case .firmar(let r): recorrido.ir(.firmar); elegirFirma(r, script: false)
        case .sellar(let r): recorrido.ir(.firmar); elegirFirma(r, script: true)
        case .sellarDe(let pid):
            recorrido.ir(.firmar)
            if let r = scriptDe(argumentosDe(pid), carpeta: { carpetaDeTrabajo(pid) }), r.hasPrefix("/") { elegirFirma(r, script: true) } else { ultimo = Resultado(ok: false, texto: "No se pudo saber qué script ejecuta. Elígelo con «Sellar un script…».") }
        case .quitarIncidente(let k): motor.guardia.quitarIncidente(k)
        case .finder(let r):
            if FileManager.default.fileExists(atPath: r) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r)]) } else { ultimo = Resultado(ok: false, texto: "Ese archivo ya no está en el disco.") }
        case .copiar(let t):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t, forType: .string)
        case .ajustes(let u): if let u = URL(string: u) { NSWorkspace.shared.open(u) }
        case .navegador(let n, let pagina):
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: idDeNavegador(n)) else { ultimo = Resultado(ok: false, texto: "No encuentro \(n) en este Mac."); return }
            let donde = n == "Safari" ? "Ve a Safari > Ajustes > Privacidad > Gestionar datos de sitios web." : n == "Firefox" ? "Ve a Ajustes > Privacidad y seguridad > Cookies y datos del sitio."
                : "Si no ves la página, escribe \(pagina) en su barra de direcciones. Comprueba que estás en el perfil correcto."
            let c = NSWorkspace.OpenConfiguration(), alTerminar: @Sendable (NSRunningApplication?, Error?) -> Void = { _, e in
                DispatchQueue.main.async { self.ultimo = Resultado(ok: e == nil, texto: e == nil ? "\(n) está abierto. \(donde)" : "No se pudo abrir \(n). \(donde)") }
            }
            if let u = URL(string: pagina), !pagina.isEmpty { NSWorkspace.shared.open([u], withApplicationAt: app, configuration: c, completionHandler: alTerminar) }
            else { NSWorkspace.shared.openApplication(at: app, configuration: c, completionHandler: alTerminar) }
        }
    }

    /// Lo único que ejecuta acciones. Se llama desde la confirmación.
    func responder(_ si: Bool) {
        guard let p = peticion else { return }
        peticion = nil
        if si, let s = p.siguiente.first { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if self.peticion == nil { self.peticion = s } }; return }
        guard si, let o = p.orden, enCurso == nil else { return }
        if case .cortafuegos(let c) = o { hacerFw(p, c); return }
        if case .firma(let f) = o { hacerFirma(p, f); return }
        enCurso = p.nombre.isEmpty ? "\(p.accion)…" : "\(p.accion): \(p.nombre)…"
        ultimo = nil
        Self.colaAcciones.async {
            let r: Resultado
            if case .señuelos(let si) = o { r = self.motor.guardia.ponerSeñuelos(si) } else { r = ejecutarOrden(o) }
            DispatchQueue.main.async { self.terminar(p, o, r) }
        }
    }

    private func hacerFw(_ p: Peticion, _ c: CambioFw) {
        enCurso = "Cortafuegos: esperando tu contraseña en el aviso de macOS…"
        ultimo = nil
        Self.colaAcciones.async {
            let x = self.motor.cortafuegos.aplicar(c)
            DispatchQueue.main.async {
                self.enCurso = nil; self.ultimo = x.r
                if x.anotar { var reg = RegistroAccion(accion: "Cortafuegos", objeto: p.titulo.trimmingCharacters(in: CharacterSet(charactersIn: "¿?")), ruta: p.ruta, resultado: x.r.texto + (p.nombre.isEmpty || !p.ruta.isEmpty ? "" : " " + p.nombre), ok: x.r.ok); reg.cortafuegos = x.deshacer; self.motor.registrar(reg) }
                self.centroFw.tomar(); self.centroFw.leer(); self.motor.revisarAhora()
            }
        }
    }

    private func terminar(_ p: Peticion, _ o: Orden, _ r: Resultado) {
        enCurso = nil
        ultimo = r
        var reg = RegistroAccion(accion: p.accion, objeto: p.nombre.isEmpty ? "tus carpetas" : p.nombre, ruta: p.ruta, resultado: r.texto, ok: r.ok, retirado: r.retirado?.id, pausados: r.pausados)
        if case .reanudar = o { reg.pausados = [] }
        motor.registrar(reg)
        // Segunda confirmación, solo si no se cerró por las buenas.
        guard !r.siguen.isEmpty else { return }
        let forzada: Orden
        switch o {
        case .cerrar(_, forzar: false): forzada = .cerrar(r.siguen, forzar: true)
        case .cuarentena(let x, forzar: false): forzada = .cuarentena(x, forzar: true)
        default: return
        }
        let q = Peticion(titulo: "\(p.nombre) no se ha cerrado. ¿Forzar el cierre?", nombre: p.nombre, ruta: p.ruta, firma: p.firma,
                         pasara: ["Se corta en seco, sin darle ocasión de guardar nada.", "Hazlo solo si no responde: puede dejar archivos a medias."] + (r.siguen.count > 1 ? ["Afecta a \(r.siguen.count) procesos."] : []),
                         boton: "Forzar cierre", accion: "Forzar cierre", orden: forzada)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.peticion == nil { self.peticion = q } }
    }

    static let colaAcciones = DispatchQueue(label: "acciones", qos: .userInitiated)

    /// Deshacer pasa por la misma confirmación que lo demás.
    func deshacer(_ r: RegistroAccion) {
        if let c = r.cortafuegos { pedirFw(c); return }
        if let id = r.firma { if let x = motor.firmador.firmadas.first(where: { $0.id == id }) { pedirFirma(.deshacer(x)) }; return }
        if let x = retirados.first(where: { $0.id == r.retirado }) { restaurar(x) } else if !r.pausados.isEmpty {
            peticion = Peticion(titulo: "¿Reanudar \(r.objeto)?", nombre: r.objeto, ruta: r.ruta, pasara: ["Sigue desde donde se quedó."], boton: "Reanudar", peligro: false, accion: "Reanudar", orden: .reanudar(r.pausados))
        }
    }
    func restaurar(_ x: Retirado) {
        let inicio = x.tipo == .inicio
        peticion = Peticion(titulo: inicio ? "¿Activar de nuevo el inicio de \(x.nombre)?" : "¿Sacar \(x.nombre) de la cuarentena?", nombre: x.nombre, ruta: x.origen,
                            pasara: [inicio ? "Vuelve a arrancar solo" + (x.cargado ? ", empezando ahora." : " desde el próximo inicio de sesión.") : "Vuelve a su sitio original y se podrá abrir otra vez. No se abre solo.",
                                     "Si en su sitio hay otro archivo, no se sobrescribe."], boton: "Restaurar", peligro: !inicio, accion: "Restaurar", orden: .restaurar(x))
    }
    func sePuedeDeshacer(_ r: RegistroAccion) -> Bool {
        if let c = r.cortafuegos { return sirve(c, motor.cortafuegos.guardado) }
        if let id = r.firma { return centroFirmar.firmadas.contains { $0.id == id } }
        if let id = r.retirado { return retirados.contains { $0.id == id } }
        return r.pausados.contains { s in estado.procesos.contains { $0.pid == s.pid && $0.inicio == s.inicio && $0.parado } }
    }
}

/// Un cambio se puede deshacer mientras las reglas sigan como quedaron tras hacerlo.
func sirve(_ c: CambioFw, _ g: GuardadoFw) -> Bool {
    switch c {
    case .quitar(let r): return !r.isEmpty && r.allSatisfy { x in g.reglas.contains(x) }
    case .poner(let r): return !r.isEmpty && !r.contains { x in g.reglas.contains { $0.id == x.id } }
    case .cambiar(let v, _): return g.reglas.contains(v)
    case .mantener(let si): return g.mantener != si && !g.reglas.isEmpty
    case .app(let ruta, let a): return g.apps.contains { $0.ruta == ruta && $0.antes == a }
    default: return false
    }
}

func ejecutarOrden(_ o: Orden) -> Resultado {
    switch o {
    case .pausar(let s): return pausar(s)
    case .reanudar(let s): return reanudar(s)
    case .cerrar(let s, let f): return cerrar(s, forzar: f)
    case .cuarentena(let x, let f): return ponerEnCuarentena(x, forzar: f)
    case .desactivar(let i): return desactivarInicio(i)
    case .restaurar(let r): return restaurar(r)
    case .cortafuegos: return Resultado(ok: false, texto: "Esto lo hace la sección Cortafuegos.")
    case .firma: return Resultado(ok: false, texto: "Esto lo hace la sección Firmar.")
    case .señuelos: return Resultado(ok: false, texto: "Esto lo hace la sección Protección.")
    }
}

// MARK: - Historial > Acciones

struct ListaAcciones: View {
    @EnvironmentObject var m: Modelo
    let filas: [RegistroAccion]
    var body: some View {
        // Lo que está retirado pero no tiene registro, por ejemplo si se perdió el historial.
        let sueltos = m.retirados.filter { r in !m.acciones.contains { $0.retirado == r.id } }
        List {
            ForEach(sueltos) { r in
                HStack(spacing: 14) {
                    Text(fechaCorta(r.fecha)).foregroundStyle(.secondary).frame(width: 180, alignment: .leading)
                    Celda(texto: (r.tipo == .inicio ? "Inicio desactivado: " : "En cuarentena: ") + r.nombre, sub: r.origen)
                    Spacer()
                    Button("Restaurar…") { m.restaurar(r) }.disabled(m.enCurso != nil)
                }
                .padding(.vertical, 3)
            }
            ForEach(filas) { r in
                HStack(alignment: .top, spacing: 14) {
                    Text(fechaCorta(r.fecha)).foregroundStyle(.secondary).frame(width: 180, alignment: .leading)
                    Image(systemName: r.ok ? "checkmark.circle" : "exclamationmark.triangle").foregroundStyle(r.ok ? Color.green : .orange).accessibilityLabel(r.ok ? "Hecho" : "No se completó")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(r.accion): \(r.objeto)").fontWeight(.medium)
                        Text(verbatim: r.resultado).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if !r.ruta.isEmpty { Text(verbatim: r.ruta).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(r.ruta) }
                    }
                    Spacer()
                    if m.sePuedeDeshacer(r) { Button(r.cortafuegos != nil || r.firma != nil ? "Deshacer…" : r.retirado == nil ? "Reanudar…" : "Restaurar…") { m.deshacer(r) }.disabled(m.enCurso != nil) }
                }
                .padding(.vertical, 3)
            }
        }
    }
}
