import AppKit
import SwiftUI

struct SeccionProteccion: View {
    @EnvironmentObject var m: Modelo
    let q: String
    var body: some View {
        VStack(spacing: 0) {
            Picker("Ver", selection: m.filtro("Protección")) { ForEach(["Protección", "Cortafuegos", "Antivirus de macOS"], id: \.self) { Text($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 14)
            switch m.recorrido.actual.filtro {
            case "Cortafuegos": VistaCortafuegos(c: m.centroFw, q: q)
            case "Antivirus de macOS": VistaAntivirus(c: m.centroXP)
            default: VistaProteccion(q: q)
            }
        }
    }
}

/// Sección Protección: cada función con su estado y su interruptor.
struct VistaProteccion: View {
    @EnvironmentObject var m: Modelo
    let q: String
    var body: some View {
        let f = m.estado.guardia
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Complementa a un antivirus, no lo sustituye. Analiza lo que ya está en el Mac: no puede impedir que un programa se abra. Todo se compara aquí y no se envía ninguna dirección, huella, nombre ni archivo. Nunca actúa sola.")
                    .foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                analisis(f)
                if !f.coincidencias.isEmpty { coincidencias(f) }
                conexiones(f)
                comportamiento(f)
                ForEach(f.incidentes.filter { coincide(q, $0.programa, $0.ruta) }) { TarjetaIncidente(i: $0, abierta: $0.clave == m.lineaPedida) }
                señuelos(f)
                Bloque("Listas y reglas") {
                    Button("Actualizar ahora") { m.motor.guardia.actualizarYa() }.disabled(!f.actualizando.isEmpty)
                } contenido: {
                    Text("Se descargan enteras por HTTPS, como mucho una vez al día. Si una falla o llega dañada, se sigue usando la última buena.").foregroundStyle(.secondary)
                    ForEach(Lista.allCases) { l in FilaLista(l: l, f: f); if l != Lista.allCases.last { Divider() } }
                }
            }
            .padding(18)
        }
    }

    private func interruptor(_ t: String, _ nota: String, _ k: WritableKeyPath<AjustesGuardia, Bool>) -> some View {
        Toggle(isOn: Binding(get: { m.estado.guardia.ajustes[keyPath: k] }, set: { m.ajustarGuardia(k, $0) })) {
            VStack(alignment: .leading, spacing: 2) { Text(t); Text(nota).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }

    private func analisis(_ f: FotoGuardia) -> some View {
        Bloque("Análisis de archivos") {
            if f.tarea.isEmpty { Button("Analizar un archivo o carpeta…") { m.elegirAnalisis() } } else { Button("Detener") { m.motor.guardia.detener() } }
        } contenido: {
            if !f.tarea.isEmpty { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(f.tarea) } }
            else if !f.resumen.isEmpty { Text(verbatim: f.resumen) }
            interruptor("Programas en marcha e inicio automático", "Analiza sus archivos cuando aparecen o cambian, con reglas y huellas de malware conocido.", \.analisis)
            interruptor("Vigilar Descargas", "Analiza cada minuto lo nuevo de tu carpeta Descargas. Al activarlo, macOS puede pedirte permiso para leerla.", \.descargas)
            if !f.avisoDescargas.isEmpty { Text(f.avisoDescargas).foregroundStyle(.orange) }
            if !f.pausa.isEmpty { Text(f.pausa).foregroundStyle(.orange) }
            Text("Archivos comprobados: \(f.analizados). Reglas de macOS (XProtect): \(f.reglasMac.cargadas) en uso y \(f.reglasMac.descartadas) que esta app no sabe interpretar. No analiza los archivos de macOS, el interior de los comprimidos ni los que solo están en iCloud, y de los de más de 64 MB solo compara la huella.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func coincidencias(_ f: FotoGuardia) -> some View {
        Bloque("Coinciden con malware conocido") { Text("\(f.coincidencias.count)").foregroundStyle(.secondary) } contenido: {
            Text("Puede haber falsas alarmas. No abras estos archivos hasta comprobarlos.").foregroundStyle(.secondary)
            ForEach(f.coincidencias.filter { coincide(q, $0.ruta) }) { c in
                HStack(alignment: .top, spacing: 10) {
                    Punto(clase: .sospechoso)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: c.nombre).fontWeight(.medium)
                        Text(verbatim: c.ruta).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(c.ruta)
                        ForEach(c.motivos, id: \.self) { Text(verbatim: $0).font(.caption) }
                    }
                    Spacer()
                    BotonAcciones(entradas: { entradasDeArchivo(c.ruta, m.estado) })
                }
            }
        }
    }

    private func conexiones(_ f: FotoGuardia) -> some View {
        let n = f.malas.count
        return Bloque("Reputación de conexiones") { Button("Ver conexiones") { m.recorrido.ir(.conexiones) } } contenido: {
            HStack(spacing: 8) {
                Punto(clase: n > 0 ? .sospechoso : .legitimo)
                Text(n == 0 ? "Ninguna conexión actual está en las listas disponibles." : n == 1 ? "1 conexión está en una lista de amenazas." : "\(n) conexiones están en una lista de amenazas.")
            }
            interruptor("Comparar con Spamhaus DROP", "No necesita clave.", \.spamhaus)
            interruptor("Comparar con ThreatFox", f.hayClave ? "Usa tu clave de abuse.ch." : "Falta la clave gratuita de abuse.ch. Se pone en Ajustes > Protección.", \.threatfox)
        }
    }

    private func comportamiento(_ f: FotoGuardia) -> some View {
        let n = f.incidentes.filter { !$0.pedido }.count
        return Bloque("Comportamiento") { EmptyView() } contenido: {
            interruptor("Relacionar señales de un mismo programa", "Avisa solo cuando coinciden varias: por ejemplo, un programa recién descargado que además arranca solo y se conecta.", \.comportamiento)
            Text(n == 0 ? "Sin alertas." : n == 1 ? "1 alerta, con su línea de tiempo debajo." : "\(n) alertas, con su línea de tiempo debajo.")
            Text("Para ver la línea de tiempo de cualquier programa, usa ⋯ > Ver línea de tiempo en Procesos.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func señuelos(_ f: FotoGuardia) -> some View {
        let hay = f.señuelos.contains { $0.como == .bien }
        return Bloque("Archivos señuelo contra ransomware") {
            Button(hay ? "Quitar…" : "Activar…") { m.pedirSeñuelos(!hay) }.disabled(m.enCurso != nil)
        } contenido: {
            Text(hay ? "Activado. Si algo cambia uno de estos archivos, te avisa y te enseña qué programas estaban en marcha." : f.señuelos.isEmpty ? "Desactivado. Crea tres archivos de mentira en tus carpetas y te avisa si un programa los cambia, como haría uno que cifra tus archivos."
                 : "Desactivado, pero hay señuelos que cambiaron.").foregroundStyle(.secondary)
            ForEach(f.señuelos) { s in
                HStack(spacing: 10) {
                    Punto(clase: s.como == .bien ? .legitimo : .sospechoso)
                    Celda(texto: (s.ruta as NSString).lastPathComponent, sub: s.ruta)
                    Spacer()
                    Text(s.como == .bien ? "Intacto" : s.como == .falta ? "Ya no está" : "Cambió").foregroundStyle(.secondary)
                    if s.como != .bien { Button("Dejar de seguir") { m.motor.guardia.olvidarSeñuelo(s.ruta) } }
                }
            }
            Text("Es un aviso tardío: para entonces otros archivos ya pueden estar dañados. Lo que de verdad te protege es una copia de seguridad.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct FilaLista: View {
    let l: Lista, f: FotoGuardia
    var body: some View {
        let x = f.listas[l] ?? FichaLista(), falta = l.necesitaClave && !f.hayClave
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(l.nombre).fontWeight(.medium)
                Text(l.sirve).foregroundStyle(.secondary)
                Text(l.credito).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if f.actualizando.contains(l) { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Descargando…") } }
                else if !f.ajustes.activa(l) { Text("Desactivada").foregroundStyle(.secondary) }
                else if falta { Text("Falta la clave").foregroundStyle(.orange) }
                else if let d = x.fecha { Text("\(x.entradas.formatted(.number.locale(enEspanol))) entradas\(x.descartadas > 0 ? ", \(x.descartadas) descartadas" : "")"); Text(fechaCorta(d)).font(.caption).foregroundStyle(.secondary) }
                else { Text(x.error.isEmpty ? "Pendiente de descargar" : "Sin descargar").foregroundStyle(.secondary) }
                if !x.error.isEmpty, !falta { Text("No se pudo actualizar: \(x.error)").font(.caption).foregroundStyle(.orange).multilineTextAlignment(.trailing) }
                Link("Ver su web", destination: URL(string: l.web)!).font(.caption)
            }
            .frame(maxWidth: 280, alignment: .trailing)
        }
    }
}

struct TarjetaIncidente: View {
    @EnvironmentObject var m: Modelo
    let i: Incidente
    @EstadoLocal private var abierta: Bool
    init(i: Incidente, abierta: Bool = false) { self.i = i; _abierta = EstadoLocal(initialValue: abierta || !i.pedido) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Punto(clase: i.pedido ? .gris : i.nivel == .alta ? .sospechoso : .conocido)
                Text(verbatim: i.programa).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                Text(i.pedido ? "Línea de tiempo pedida por ti" : fechaCorta(i.fecha)).foregroundStyle(.secondary)
                Spacer()
                BotonAcciones(entradas: { entradasDeIncidente(i, m.estado) })
            }
            Text(verbatim: i.ruta).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(i.ruta)
            ForEach(i.señales, id: \.self) { Text(verbatim: "• " + $0).fixedSize(horizontal: false, vertical: true) }
            if i.señales.isEmpty { Text("Sin señales de alerta.") }
            DisclosureGroup("Línea de tiempo (\(i.sucesos.count))", isExpanded: $abierta) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(i.sucesos.enumerated()), id: \.offset) { n, s in fila(s, ultimo: n == i.sucesos.count - 1) }
                    Text("Se reconstruye cada pocos segundos con lo que macOS deja ver. No recoge programas muy breves ni qué archivos se leyeron. «Posible relación» solo quiere decir que ocurrió casi a la vez.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                }
                .padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }
    private func fila(_ s: Suceso, ultimo: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(s.fecha.formatted(.dateTime.day().month(.abbreviated).hour().minute().second().locale(enEspanol))).foregroundStyle(.secondary).monospacedDigit().frame(width: 150, alignment: .leading)
            VStack(spacing: 2) {
                Image(systemName: ["programa": "cpu", "inicio": "power", "conexion": "arrow.left.arrow.right", "archivo": "doc", "accion": "hand.tap", "lista": "exclamationmark.triangle"][s.tipo.rawValue]!)
                    .foregroundStyle(s.tipo == .lista ? Color.red : s.posible ? .secondary : .accentColor).frame(width: 18, height: 16).accessibilityHidden(true)
                if !ultimo { Rectangle().fill(.secondary.opacity(0.35)).frame(width: 1).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: s.texto).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if s.posible { Text("Posible relación").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.bottom, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Acciones

func entradasDeArchivo(_ ruta: String, _ e: Estado) -> [OpcionMenu] {
    let firma = leerFirma(ruta)
    return [cuarentena(ruta, firma, e), .separador, OpcionMenu(titulo: "Mostrar en Finder", icono: "folder", gesto: .finder(ruta)),
            OpcionMenu(titulo: "Copiar detalles", icono: "doc.on.doc", gesto: .copiar((["Archivo: \(ruta)", "Firma: \(firma.tipo.rawValue) \(firma.autor)"] + (e.guardia.coincidencias.first { $0.ruta == ruta }?.motivos ?? [])).joined(separator: "\n")))]
}
func entradasDeIncidente(_ i: Incidente, _ e: Estado) -> [OpcionMenu] {
    // El PID se comprueba con la ruta: pudo pasar a otro programa. En los señuelos son varios, y ninguno es seguro.
    let ps = i.sospechosos.compactMap { pid in e.procesos.first { $0.pid == pid } }.filter { i.clave.hasPrefix("senuelo|") || $0.ruta == i.ruta }
    let suyas = ps.count == 1 ? ps[0].acciones(e) : ps.map { OpcionMenu(titulo: "\($0.nombre) (PID \($0.pid)), posible", icono: "cpu", hijos: $0.acciones(e)) }
    let resto = ps.isEmpty && !i.clave.hasPrefix("senuelo|") && FileManager.default.fileExists(atPath: i.ruta) ? entradasDeArchivo(i.ruta, e) : []
    return suyas + resto + [.separador, OpcionMenu(titulo: "Quitar de la lista", icono: "xmark", gesto: .quitarIncidente(i.clave))]
}

extension Modelo {
    func ajustarGuardia(_ k: WritableKeyPath<AjustesGuardia, Bool>, _ v: Bool) {
        estado.guardia.ajustes[keyPath: k] = v
        motor.guardia.ajustar(estado.guardia.ajustes)
    }
    func elegirAnalisis() {
        let p = NSOpenPanel()
        p.message = "Elige un archivo, una app o una carpeta. Solo se lee: no se cambia nada."
        p.prompt = "Analizar"
        p.canChooseDirectories = true
        guard p.runModal() == .OK, let u = p.url else { return }
        motor.guardia.analizarElegido(u)
    }
    func pedirSeñuelos(_ si: Bool) {
        let casa = NSHomeDirectory(), rutas = si ? Señuelos.planeados() : estado.guardia.señuelos.filter { $0.como == .bien }.map(\.ruta)
        let lista = rutas.map { $0.replacingOccurrences(of: casa, with: "~") }
        peticion = si
            ? Peticion(titulo: "¿Crear \(rutas.count) archivos señuelo?", nombre: "", ruta: "", pasara: ["Se crean estos archivos:"] + lista + ["No se sobrescribe nada. Si ya hay un archivo con ese nombre, ese señuelo no se crea.",
                "macOS puede pedirte permiso para Documentos y Escritorio. Si los tienes en iCloud, los señuelos también se subirán.", "Se quitan todos al desactivarlo, menos los que hayan cambiado."],
                       boton: "Crear", peligro: false, accion: "Crear señuelos", orden: .señuelos(true))
            : Peticion(titulo: "¿Quitar los archivos señuelo?", nombre: "", ruta: "", pasara: ["Se borran estos archivos, creados por Argos:"] + lista + ["Si alguno ha cambiado, no se toca y te lo enseña."], boton: "Quitar", peligro: false, accion: "Quitar señuelos", orden: .señuelos(false))
    }
}

struct AjustesProteccion: View {
    @EnvironmentObject var m: Modelo
    @EstadoLocal private var clave = ""
    @EstadoLocal private var aviso = ""
    var body: some View {
        let f = m.estado.guardia
        Form {
            Section {
                if f.hayClave {
                    HStack { Label("Clave guardada en el Llavero", systemImage: "key"); Spacer(); Button("Quitar") { _ = m.motor.guardia.ponerClave(""); aviso = "" } }
                } else {
                    SecureField("Clave (Auth-Key)", text: $clave)
                    HStack {
                        Button("Guardar") {
                            aviso = m.motor.guardia.ponerClave(clave.trimmingCharacters(in: .whitespacesAndNewlines)) ? "" : "Esa clave no tiene el formato esperado o el Llavero no la aceptó."
                            clave = ""
                        }.disabled(clave.isEmpty)
                        Link("Conseguir una clave gratis", destination: URL(string: "https://auth.abuse.ch/")!)
                    }
                }
                if !aviso.isEmpty { Text(aviso).foregroundStyle(.red) }
            } header: { Text("Clave de abuse.ch") } footer: {
                Text("Activa MalwareBazaar y ThreatFox. Es gratis para uso no comercial; para una empresa pueden pedir una suscripción. Se guarda solo en el Llavero y solo se envía a abuse.ch para descargar las listas. Tras actualizar esta app, macOS puede preguntar si la deja leerla.")
                    .foregroundStyle(.secondary)
            }
            Section("Con qué se comparan los archivos") {
                Toggle("Reglas de macOS (XProtect)", isOn: ajuste(\.reglasMac))
                Toggle("Reglas de Elastic", isOn: ajuste(\.reglasElastic))
                Toggle("Huellas de MalwareBazaar", isOn: ajuste(\.bazaar))
            }
        }
        .formStyle(.grouped)
    }
    private func ajuste(_ k: WritableKeyPath<AjustesGuardia, Bool>) -> Binding<Bool> { Binding(get: { m.estado.guardia.ajustes[keyPath: k] }, set: { m.ajustarGuardia(k, $0) }) }
}
