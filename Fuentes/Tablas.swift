import SwiftUI

// MARK: - Piezas de color

extension Color {
    init(hex: Int) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    var hex: Int {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return 0x8E8E93 }
        func n(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return n(c.redComponent) << 16 | n(c.greenComponent) << 8 | n(c.blueComponent)
    }
    /// Blanco o negro, lo que más contraste sobre este color.
    var encima: Color {
        let h = hex
        func l(_ v: Int) -> Double { let x = Double(v & 255) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * l(h >> 16) + 0.7152 * l(h >> 8) + 0.0722 * l(h)
        return y > 0.179 ? .black : .white
    }
}

/// Los tonos van por el entorno con un valor de reserva: al cerrarse una tabla, sus celdas pueden dibujarse una última vez
/// sin los objetos compartidos, y con @EnvironmentObject la app se cerraría.
private struct ClaveTonos: EnvironmentKey { static let defaultValue = Apariencia.tonosOriginales }
extension EnvironmentValues { var tonos: [Clase: Int] { get { self[ClaveTonos.self] } set { self[ClaveTonos.self] = newValue } } }

/// Punto de color con su icono. Siempre va con texto al lado, para no depender del color.
struct Punto: View {
    @Environment(\.tonos) private var tonos
    let clase: Clase
    var body: some View {
        let c = Color(hex: tonos[clase] ?? 0x8E8E93)
        Image(systemName: clase.icono).font(.system(size: 9, weight: .black)).foregroundStyle(c.encima)
            .frame(width: 17, height: 17).background(Circle().fill(c)).overlay(Circle().strokeBorder(Color.primary.opacity(0.25)))
            .accessibilityHidden(true)
    }
}

struct Etiqueta: View {
    let v: Veredicto
    var body: some View {
        HStack(spacing: 6) {
            Punto(clase: v.clase)
            Text(v.clase.texto).lineLimit(1).fixedSize()
            if v.marcado { Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.secondary).accessibilityLabel("Marcado por ti").help("Marcado por ti") }
        }
    }
}

struct BotonesMarcar<T: Clasificable>: View {
    let items: [T], m: Modelo
    var body: some View {
        Section("Marcar solo cambia el color") {
            ForEach(Clase.marcables) { c in Button { m.marcar(items, c) } label: { Label(c.texto, systemImage: c.icono) } }
            Button { m.marcar(items, nil) } label: { Label("Automático", systemImage: "arrow.uturn.backward") }
        }
    }
}

struct CeldaColor<T: Accionable>: View {
    let x: T, m: Modelo
    var body: some View {
        let terminado = (x as? Proceso)?.zombi == true
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                if terminado { HStack(spacing: 5) { Punto(clase: .gris); Text("Terminado") } } else { Etiqueta(v: x.v) }
                Text(x.v.motivo).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { MenuMarcar.mostrar(x.acciones(m.estado), m, marcar: terminado ? nil : MenuMarcar.color([x], m)) } label: { Image(systemName: "ellipsis.circle") }
                .buttonStyle(.borderless).accessibilityLabel("Acciones y color").help("Acciones y color")
        }
        .help(x.v.motivo)
    }
}

/// Cabecera con filtro de color y, si hay filas elegidas, el menú para marcarlas juntas.
struct CabeceraColor<T: Clasificable, C: View>: View {
    @EnvironmentObject var m: Modelo
    var nota = ""
    let total: Int, elegidos: [T]
    @ViewBuilder var controles: C
    var body: some View {
        Cabecera(nota: nota, total: total) {
            controles
            Picker("Color", selection: Binding(get: { m.recorrido.actual.color }, set: { m.recorrido.colorear($0) })) {
                Text("Todos los colores").tag(Clase?.none)
                ForEach(Clase.enOrden) { Text($0.texto).tag(Clase?.some($0)) }
            }
            .labelsHidden().fixedSize()
            if !elegidos.isEmpty { Menu("Marcar \(elegidos.count)…") { BotonesMarcar(items: elegidos, m: m) }.fixedSize() }
        }
    }
}

extension View {
    /// Menú contextual para las filas elegidas.
    func menuDeColor<T: Accionable>(_ filas: [T], _ m: Modelo) -> some View {
        contextMenu(forSelectionType: T.ID.self) { ids in
            let x = filas.filter { ids.contains($0.id) }
            // Las acciones van de una en una, para que la confirmación nombre siempre un solo programa.
            if x.count == 1 { BotonesEntradas(x: x[0].acciones(m.estado), m: m); Divider() }
            if !x.isEmpty { BotonesMarcar(items: x, m: m) }
        }
    }
}

// MARK: - Tablas

struct VistaConexiones: View {
    @EnvironmentObject var m: Modelo
    let q: String
    private var filtro: String { m.recorrido.actual.filtro ?? "Todas" }
    @EstadoLocal private var orden = [KeyPathComparator(\Conexion.programa)]
    @EstadoLocal private var ordenHist = [KeyPathComparator(\Destino.ultima, order: .reverse)]
    @EstadoLocal private var sel = Set<Conexion.ID>()

    private var filas: [Conexion] {
        m.estado.conexiones.filter { c in
            let pasa = filtro == "Entrantes" ? c.entrante : filtro == "Salientes" ? !c.entrante : filtro == "Internet" ? c.alcance == .internet
                : filtro == "Local" ? c.alcance == .local || c.alcance == .red : filtro == "Local: este Mac" ? c.alcance == .local : filtro == "Local: tu red" ? c.alcance == .red : true
            return pasa && (filtro != "Agentes" || m.estado.api.dueños[c.id] != nil) && m.pasaColor(c) && coincide(q, c.programa, c.pareja, c.ruta, c.ip, c.host, String(c.puerto), c.servicio, c.firma.autor)
        }.sorted(using: orden)
    }
    private func subDestino(_ c: Conexion) -> String {
        guard let i = m.estado.api.identificadas[c.id], let de = m.estado.api.dueños[c.id] else { return c.host.isEmpty ? "" : c.ip }
        return de + ": " + i.texto + (i.certeza == .sin ? "" : ", " + i.certeza.rawValue.lowercased())
    }
    private var historicas: [Destino] {
        m.destinos.filter { coincide(q, $0.programa, $0.ip, $0.host, String($0.puerto)) }.sorted(using: ordenHist)
    }
    private var local: Bool { filtro.hasPrefix("Local") }
    private var ver: some View {
        Picker("Ver", selection: Binding(get: { local ? "Local" : filtro }, set: { m.recorrido.filtrar($0) })) {
            ForEach(["Todas", "Entrantes", "Salientes", "Internet", "Agentes", "Local", "30 días"], id: \.self) { Text($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    var body: some View {
        let hist = filtro == "30 días", vivas = hist ? [] : filas, viejas = hist ? historicas : []
        VStack(spacing: 0) {
            if hist {
                Cabecera(nota: "Destinos vistos en los últimos 30 días. Este registro no lleva color.", total: viejas.count) { ver }
                Table(viejas, sortOrder: $ordenHist) {
                    TableColumn("Programa", value: \.programa)
                    TableColumn("Dirección", value: \.direccion).width(80)
                    TableColumn("Destino u origen", value: \.nombre) { Celda(texto: $0.nombre, sub: $0.host.isEmpty ? "" : $0.ip) }
                    TableColumn("Puerto", value: \.puerto) { Text(verbatim: String($0.puerto)) }.width(60)
                    TableColumn("Primera vez", value: \.primera) { Text(fechaCorta($0.primera)) }
                    TableColumn("Última vez", value: \.ultima) { Text(fechaCorta($0.ultima)) }
                }
            } else if local {
                CabeceraColor(nota: "Conexiones que no salen a internet: entre programas de este Mac, donde cada extremo tiene su fila, y con otros equipos de tu red."
                              + "\n" + (m.estado.redParcial ? notaRedParcial : notaRedCompleta), total: vivas.count, elegidos: vivas.filter { sel.contains($0.id) }) {
                    ver
                    Picker("Dónde", selection: Binding(get: { filtro }, set: { m.recorrido.filtrar($0) })) {
                        Text("Este Mac y tu red").tag("Local")
                        Text("Dentro de este Mac").tag("Local: este Mac")
                        Text("Tu red local").tag("Local: tu red")
                    }
                    .labelsHidden().fixedSize()
                }
                Table(vivas, selection: $sel, sortOrder: $orden) {
                    TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 200)
                    TableColumn("Programa", value: \.programa) { Celda(texto: $0.programa, sub: $0.ruta) }
                    TableColumn("Conectado con", value: \.textoPareja) { Celda(texto: $0.textoPareja, sub: $0.ip) }
                    TableColumn("Dónde", value: \.textoAlcance) { Label($0.alcance == .local ? "Este Mac" : "Red local", systemImage: $0.alcance == .local ? "laptopcomputer" : "network") }.width(110)
                    TableColumn("Dirección", value: \.direccion).width(70)
                    TableColumn("Puerto", value: \.puerto) { Celda(texto: String($0.puerto), sub: $0.servicio) }.width(min: 60, ideal: 90)
                    TableColumn("Protocolo", value: \.proto) { Celda(texto: $0.proto, sub: $0.estado) }.width(85)
                    TableColumn("Firma", value: \.textoFirma) { CeldaFirma(f: $0.firma) }
                }
                .menuDeColor(vivas, m)
            } else {
                CabeceraColor(nota: m.estado.redParcial ? notaRedParcial : notaRedCompleta, total: vivas.count, elegidos: vivas.filter { sel.contains($0.id) }) { ver }
                Table(vivas, selection: $sel, sortOrder: $orden) {
                    TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                    TableColumn("Programa", value: \.programa) { Celda(texto: $0.programa, sub: $0.ruta) }
                    TableColumn("Dirección", value: \.direccion).width(70)
                    TableColumn("Destino u origen", value: \.destino) { c in Celda(texto: c.destino, sub: subDestino(c)) }
                    TableColumn("Puerto", value: \.puerto) { Celda(texto: String($0.puerto), sub: $0.servicio) }.width(min: 60, ideal: 90)
                    TableColumn("Alcance", value: \.textoAlcance).width(70)
                    TableColumn("Protocolo", value: \.proto) { Celda(texto: $0.proto, sub: $0.estado) }.width(85)
                    TableColumn("Firma", value: \.textoFirma) { CeldaFirma(f: $0.firma) }
                }
                .menuDeColor(vivas, m)
            }
        }
    }
}

struct VistaPuertos: View {
    @EnvironmentObject var m: Modelo
    let q: String
    private var soloRed: Bool { m.recorrido.actual.filtro == "Abiertos a la red" }
    @EstadoLocal private var orden = [KeyPathComparator(\Puerto.puerto)]
    @EstadoLocal private var sel = Set<Puerto.ID>()
    var body: some View {
        let filas = m.estado.puertos.filter { (!soloRed || $0.expuesto) && m.pasaColor($0) && coincide(q, String($0.puerto), $0.programa, $0.ruta, $0.servicio) }.sorted(using: orden)
        VStack(spacing: 0) {
            CabeceraColor(nota: "Puertos en los que tu Mac acepta conexiones. «Toda la red» significa que otros equipos pueden intentar entrar; el cortafuegos aún puede impedirlo."
                          + "\n" + (m.estado.redParcial ? notaRedParcial : notaRedCompleta), total: filas.count, elegidos: filas.filter { sel.contains($0.id) }) {
                Toggle("Solo abiertos a la red", isOn: Binding(get: { soloRed }, set: { m.recorrido.filtrar($0 ? "Abiertos a la red" : nil) }))
            }
            Table(filas, selection: $sel, sortOrder: $orden) {
                TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                TableColumn("Puerto", value: \.puerto) { Celda(texto: String($0.puerto), sub: $0.servicio) }
                TableColumn("Programa", value: \.programa) { Celda(texto: $0.programa, sub: $0.ruta) }
                TableColumn("Quién puede entrar", value: \.acceso)
                TableColumn("Protocolo", value: \.proto).width(70)
                TableColumn("Usuario", value: \.usuario).width(90)
                TableColumn("Firma", value: \.textoFirma) { CeldaFirma(f: $0.firma) }
            }
            .menuDeColor(filas, m)
        }
    }
}

private extension Array where Element == Proceso {
    func conPrimero(_ pid: Int?) -> [Proceso] {
        guard let pid, let i = firstIndex(where: { $0.pid == pid }) else { return self }
        var r = self; r.insert(r.remove(at: i), at: 0); return r
    }
}

struct VistaProcesos: View {
    @EnvironmentObject var m: Modelo
    let q: String
    private var filtro: String { m.recorrido.actual.filtro ?? "Todos" }
    @EstadoLocal private var orden = [KeyPathComparator(\Proceso.mb, order: .reverse)]
    @EstadoLocal private var sel = Set<Proceso.ID>()
    @EstadoLocal private var primero: Int?
    private var filas: [Proceso] {
        m.estado.procesos.filter { p in
            let dudoso = ![.apple, .desarrollador, .pendiente].contains(p.firma.tipo)
            let pasa = filtro == "Sin firma verificada" ? dudoso : filtro == "Que no son de Apple" ? p.firma.tipo != .apple : true
            return pasa && m.pasaColor(p) && coincide(q, p.nombre, p.ruta, p.usuario, String(p.pid), p.firma.autor)
        }.sorted(using: orden).conPrimero(primero)
    }
    var body: some View {
        let filas = self.filas
        VStack(spacing: 0) {
            CabeceraColor(nota: (m.estado.memoria.map { "Memoria del Mac: " + $0.frase + "\n" } ?? "") + notaMemoria,
                          total: filas.count, elegidos: filas.filter { sel.contains($0.id) }) {
                Picker("Ver", selection: m.filtro("Todos")) { ForEach(["Todos", "Que no son de Apple", "Sin firma verificada"], id: \.self) { Text($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Table(filas, selection: $sel, sortOrder: $orden) {
                TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                TableColumn("Programa", value: \.nombre) { Celda(texto: $0.nombre + ($0.parado ? " (en pausa)" : ""), sub: $0.zombi ? "Lo abrió " + ($0.padre.isEmpty ? "un programa que no se ve" : $0.padre) : $0.ruta) }.width(min: 150, ideal: 220)
                TableColumn("Memoria", value: \.mb) { Text($0.zombi ? "Ninguna" : $0.textoMemoria).monospacedDigit() }.width(100)
                TableColumn("CPU, % del Mac", value: \.cpu) { Text($0.zombi ? "—" : enDelMac($0.cpu)).monospacedDigit() }.width(105)
                TableColumn("Firma", value: \.textoFirma) { if $0.zombi { Text("—") } else { CeldaFirma(f: $0.firma) } }
                TableColumn("Usuario", value: \.usuario).width(80)
                TableColumn("Activo desde hace", value: \.tiempo).width(105)
                TableColumn("PID", value: \.pid) { Text(verbatim: String($0.pid)) }.width(50)
            }
            .menuDeColor(filas, m)
            .onAppear(perform: buscarPid).onChange(of: m.irAPid) { _ in buscarPid() }
        }
    }
    /// Selecciona la fila pedida y la pone la primera, porque la tabla no se puede desplazar hasta ella en macOS 13.
    private func buscarPid() {
        guard let pid = m.irAPid else { return }
        sel = [pid]
        m.irAPid = nil
        if let p = m.estado.procesos.first(where: { $0.pid == pid }) { primero = p.pid }
    }
}

struct VistaInicio: View {
    @EnvironmentObject var m: Modelo
    let q: String
    @EstadoLocal private var orden = [KeyPathComparator(\ItemInicio.etiqueta)]
    @EstadoLocal private var sel = Set<ItemInicio.ID>()
    var body: some View {
        let filas = m.estado.inicio.filter { m.pasaColor($0) && coincide(q, $0.etiqueta, $0.archivo, $0.orden) }.sorted(using: orden)
        VStack(spacing: 0) {
            CabeceraColor(nota: "Lo que puede arrancar solo: LaunchAgents, LaunchDaemons, cron, ayudantes que llevan dentro las apps y extensiones del sistema. macOS no deja ver sin contraseña las apps que se abren al iniciar sesión: míralas en Ajustes del Sistema > General. No se listan los propios de macOS, que están en un volumen sellado.",
                          total: filas.count, elegidos: filas.filter { sel.contains($0.id) }) {
                Button("Ver las del inicio de sesión") { m.hacer(.ajustes(PanelMac.inicio)) }
            }
            Table(filas, selection: $sel, sortOrder: $orden) {
                TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                TableColumn("Nombre", value: \.etiqueta) { Celda(texto: $0.etiqueta, sub: $0.archivo) }
                TableColumn("Tipo", value: \.tipo) { Celda(texto: $0.tipo, sub: $0.estado) }.width(min: 110, ideal: 170)
                TableColumn("Desde", value: \.ordenDesde) { Text($0.desde?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: enEspanol)) ?? "–") }.width(min: 70, ideal: 90)
                TableColumn("Qué ejecuta", value: \.orden) { Celda(texto: $0.programa.isEmpty ? "Orden" : ($0.programa as NSString).lastPathComponent, sub: $0.ordenVisible) }
                TableColumn("Firma", value: \.textoFirma) { CeldaFirma(f: $0.firma) }
            }
            .menuDeColor(filas, m)
        }
    }
}

struct VistaCookies: View {
    @EnvironmentObject var m: Modelo
    let q: String
    private var filtro: String { m.recorrido.actual.filtro ?? "Todas" }
    @EstadoLocal private var orden = [KeyPathComparator(\Cookie.sitio)]
    @EstadoLocal private var sel = Set<Cookie.ID>()
    private var filas: [Cookie] {
        m.estado.cookies.filter { c in
            let pasa = filtro == "De rastreo" ? c.rastreo : filtro == "Sin HTTPS obligatorio" ? !c.soloHTTPS : true
            return pasa && m.pasaColor(c) && coincide(q, c.sitio, c.nombre, c.navegador)
        }.sorted(using: orden)
    }
    var body: some View {
        let filas = self.filas
        VStack(spacing: 0) {
            CabeceraColor(nota: "Solo datos descriptivos: el valor de las cookies, que da acceso a tus cuentas, no se muestra ni se guarda.",
                          total: filas.count, elegidos: filas.filter { sel.contains($0.id) }) {
                Picker("Ver", selection: m.filtro("Todas")) { ForEach(["Todas", "De rastreo", "Sin HTTPS obligatorio"], id: \.self) { Text($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                Toggle("Incluir Safari", isOn: $m.safari).help("macOS pedirá que des a esta app Acceso total al disco.")
            }
            AvisosNavegadores(avisos: (m.estado.navegadoresSinLeer.isEmpty ? [] : [notaSinLeer(m.estado.navegadoresSinLeer)]) + m.estado.avisosCookies)
            Table(filas, selection: $sel, sortOrder: $orden) {
                TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                TableColumn("Sitio", value: \.sitio)
                TableColumn("Cookie", value: \.nombre)
                TableColumn("Navegador", value: \.navegador) { Celda(texto: $0.navegador, sub: $0.perfil) }.width(90)
                TableColumn("Caduca", value: \.ordenCaduca) { Text($0.caduca?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: enEspanol)) ?? "Al cerrar") }.width(110)
                TableColumn("Solo HTTPS", value: \.textoHTTPS).width(75)
                TableColumn("Oculta a scripts", value: \.textoOculta).width(100)
            }
            .menuDeColor(filas, m)
        }
    }
}

struct AvisosNavegadores: View {
    let avisos: [String]
    var body: some View {
        ForEach(avisos, id: \.self) { a in
            HStack {
                Text(a).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if a.contains("Acceso total"), let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    Link("Abrir Ajustes", destination: u)
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }
}

struct VistaExtensiones: View {
    @EnvironmentObject var m: Modelo
    let q: String
    @EstadoLocal private var orden = [KeyPathComparator(\Extension_.nombre)]
    @EstadoLocal private var sel = Set<Extension_.ID>()
    private var amplias: Bool { m.recorrido.actual.filtro == "Leen todos los sitios" }
    var body: some View {
        let filas = m.estado.extensiones.filter { (!amplias || $0.todosLosSitios) && m.pasaColor($0) && coincide(q, $0.nombre, $0.clave, $0.navegador, $0.permisos) }.sorted(using: orden)
        VStack(spacing: 0) {
            CabeceraColor(nota: "Extensiones de Chrome, Edge, Brave y otros navegadores basados en Chromium.", total: filas.count, elegidos: filas.filter { sel.contains($0.id) }) {
                Picker("Ver", selection: m.filtro("Todas")) { ForEach(["Todas", "Leen todos los sitios"], id: \.self) { Text($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            AvisosNavegadores(avisos: m.estado.navegadoresSinLeer.isEmpty ? [] : [notaSinLeer(m.estado.navegadoresSinLeer)])
            Table(filas, selection: $sel, sortOrder: $orden) {
                TableColumn("Color", value: \.ordenColor) { CeldaColor(x: $0, m: m) }.width(min: 160, ideal: 210)
                TableColumn("Extensión", value: \.nombre) { Celda(texto: $0.nombre, sub: $0.clave) }
                TableColumn("Navegador", value: \.navegador) { Celda(texto: $0.navegador, sub: $0.perfil) }.width(90)
                TableColumn("Acceso", value: \.acceso).width(130)
                TableColumn("Permisos", value: \.permisos) { Celda(texto: $0.permisos) }
                TableColumn("Versión", value: \.version).width(80)
            }
            .menuDeColor(filas, m)
        }
    }
}
