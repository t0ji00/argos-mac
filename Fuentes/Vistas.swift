import SwiftUI

/// En el SDK de macOS 27 `@State` es una macro cuyo complemento solo viene con Xcode. El alias usa el tipo de siempre,
/// que compila también con las herramientas de línea de comandos.
typealias EstadoLocal = SwiftUI.State

enum Seccion: String, CaseIterable, Identifiable {
    case resumen = "Inicio", conexiones = "Conexiones", puertos = "Puertos", procesos = "Procesos", rendimiento = "Rendimiento"
    case inicio = "Inicio automático", cookies = "Cookies", extensiones = "Extensiones", agentes = "Agentes", proteccion = "Protección", firmar = "Firmar", historial = "Historial", semana = "Resumen semanal"
    var id: String { rawValue }
    var icono: String {
        switch self {
        case .resumen: return "house"
        case .conexiones: return "arrow.left.arrow.right"
        case .puertos: return "network"
        case .procesos: return "cpu"
        case .rendimiento: return "speedometer"
        case .inicio: return "power"
        case .cookies: return "globe"
        case .extensiones: return "puzzlepiece.extension"
        case .agentes: return "sparkles"
        case .proteccion: return "shield.lefthalf.filled"
        case .firmar: return "signature"
        case .historial: return "clock"
        case .semana: return "calendar"
        }
    }
}

struct Principal: View {
    @EnvironmentObject var a: Apariencia
    @EnvironmentObject var m: Modelo
    @EstadoLocal private var busqueda = ""

    var body: some View {
        NavigationSplitView {
            List(Seccion.allCases, selection: seleccion) { s in
                Label(s.rawValue, systemImage: s.icono).badge(s == .resumen ? m.pendientes.count : 0).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if !m.estado.errores.isEmpty { avisoErrores }
                AvisoAccion()
                contenido.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Mínimos a cero: una nota larga no debe agrandar el contenido más allá de la ventana, porque la barra lateral
            // se desplazaría con él y «Inicio» quedaría fuera de la vista.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background { Fondo() }
            .navigationTitle(m.recorrido.actual.seccion.rawValue)
            .navigationSubtitle(subtitulo)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { m.recorrido.volver() } label: { Label("Atrás", systemImage: "chevron.left") }
                        .help("Volver a la sección anterior (⌘[)").disabled(!m.recorrido.puedeVolver)
                    Button { m.recorrido.ir(.resumen) } label: { Label("Inicio", systemImage: "house") }
                        .help("Ir al inicio (⇧⌘H)").disabled(m.recorrido.enInicio)
                }
                ToolbarItemGroup {
                    Button { m.motor.revisarAhora() } label: { Label("Revisar ahora", systemImage: "arrow.clockwise") }.help("Revisar ahora")
                    Button { SegundoPlano.real.pasar() } label: { Label("Pasar a segundo plano", systemImage: "menubar.arrow.up.rectangle") }.help("Pasar a segundo plano: cierra la ventana y sigue vigilando desde el escudo")
                    BotonAjustes { Label("Ajustes", systemImage: "gearshape") }.help("Tema, fondo y arranque (⌘,)")
                }
            }
        }
        .environment(\.tonos, a.tonos)
        .sheet(item: $m.peticion) { p in VistaConfirmar(p: p) { m.responder($0) } }
        .searchable(text: $busqueda, prompt: "Buscar en la tabla")
        .onChange(of: m.recorrido.actual.seccion) { _ in busqueda = "" }
        .onAppear(perform: buscarPedida)
        .onChange(of: m.busquedaPedida) { _ in buscarPedida() }
    }

    /// Después de cambiar de sección, que limpia la búsqueda.
    private func buscarPedida() {
        guard let b = m.busquedaPedida else { return }
        DispatchQueue.main.async { busqueda = b; m.busquedaPedida = nil }
    }
    private var seleccion: Binding<Seccion?> {
        Binding(get: { m.recorrido.actual.seccion }, set: { if let s = $0, s != m.recorrido.actual.seccion { m.recorrido.ir(s) } })
    }

    private var subtitulo: String {
        guard let d = m.estado.actualizado else { return "Primera revisión en curso…" }
        return "Actualizado a las " + d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: enEspanol))
    }

    private var avisoErrores: some View {
        VStack(alignment: .leading) {
            ForEach(m.estado.errores.sorted { $0.key < $1.key }, id: \.key) { e in
                Label("No se pudo revisar \(e.key): \(e.value)", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .padding(12)
    }

    @ViewBuilder private var contenido: some View {
        switch m.recorrido.actual.seccion {
        case .resumen: VistaPanel()
        case .conexiones: VistaConexiones(q: busqueda).modifier(MarcoTabla())
        case .puertos: VistaPuertos(q: busqueda).modifier(MarcoTabla())
        case .procesos: VistaProcesos(q: busqueda).modifier(MarcoTabla())
        case .rendimiento: VistaRendimiento(c: m.rend)
        case .inicio: VistaInicio(q: busqueda).modifier(MarcoTabla())
        case .cookies: VistaCookies(q: busqueda).modifier(MarcoTabla())
        case .extensiones: VistaExtensiones(q: busqueda).modifier(MarcoTabla())
        case .agentes: VistaAgentes(q: busqueda)
        case .proteccion: SeccionProteccion(q: busqueda)
        case .firmar: VistaFirmar(c: m.centroFirmar, q: busqueda)
        case .historial: VistaHistorial(q: busqueda).modifier(MarcoTabla())
        case .semana: VistaResumen(c: m.rend)
        }
    }
}

// MARK: - Piezas comunes

/// La app está en español aunque el Mac use otro idioma; se respeta la región.
let enEspanol = Locale(identifier: "es_" + (Locale.current.region?.identifier ?? "ES"))
func fechaCorta(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: enEspanol)) }

func coincide(_ q: String, _ campos: String...) -> Bool {
    q.isEmpty || campos.contains { $0.localizedCaseInsensitiveContains(q) }
}

struct Celda: View {
    let texto: String
    var sub = ""
    var color: Color = .primary
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: texto).foregroundStyle(color).lineLimit(1)
            if !sub.isEmpty { Text(verbatim: sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
        }
        .help(sub.isEmpty ? texto : texto + "\n" + sub)
    }
}

struct CeldaFirma: View {
    let f: Firma
    var body: some View {
        Celda(texto: f.autor == firmadoPorTi ? firmadoPorTi : f.tipo.rawValue, sub: f.autor == firmadoPorTi ? "" : f.autor)
    }
}

let notaMemoria = "«RSS» es memoria residente: macOS no da la huella real de los procesos del sistema ni de otros usuarios, y las dos medidas no se comparan bien."
let notaRedCompleta = "Incluye las del sistema y de otros usuarios. Las que duran menos de un minuto pueden no salir."
let notaRedParcial = "Lista parcial: ahora mismo macOS no deja que Argos vea las conexiones y los puertos de los procesos del sistema ni de otros usuarios."

struct Cabecera<C: View>: View {
    var nota = ""
    let total: Int
    @ViewBuilder var controles: C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !nota.isEmpty { Text(nota).foregroundStyle(.secondary) }
            HStack {
                controles
                Spacer()
                Text(total == 1 ? "1 resultado" : "\(total) resultados").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(12)
    }
}

// MARK: - Historial

struct VistaHistorial: View {
    @EnvironmentObject var m: Modelo
    let q: String
    var body: some View {
        let acciones = m.recorrido.actual.filtro == "Acciones"
        let filas = acciones ? [] : m.eventos.filter { coincide(q, $0.titulo, $0.detalle) }
        let hechas = acciones ? m.acciones.filter { coincide(q, $0.accion, $0.objeto, $0.ruta, $0.resultado) } : []
        VStack(spacing: 0) {
            Cabecera(nota: acciones ? "Lo que has hecho desde esta app en los últimos 30 días y cómo acabó. Desde aquí restauras o reanudas; un cierre no se puede deshacer."
                     : "Cambios detectados en los últimos 30 días. Lo que ya existía la primera vez no aparece como novedad.", total: acciones ? hechas.count : filas.count) {
                Picker("Ver", selection: m.filtro("Cambios")) { ForEach(["Cambios", "Acciones"], id: \.self) { Text($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if acciones { ListaAcciones(filas: hechas) } else {
                List(filas) { e in
                    HStack(alignment: .top, spacing: 14) {
                        Text(fechaCorta(e.fecha)).foregroundStyle(.secondary).frame(width: 180, alignment: .leading)
                        Celda(texto: e.titulo, sub: e.detalle.replacingOccurrences(of: "\n", with: "  "),
                              color: e.nivel == .alta ? .red : e.nivel == .media ? .orange : .primary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}
