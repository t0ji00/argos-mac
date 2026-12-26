import AppKit
import SwiftUI

/// El grupo de un proyecto dentro de Agentes: lo que dice su inventario y lo que se ve ahora.
struct VistaGrupo: View {
    @EnvironmentObject var m: Modelo
    let g: GrupoInv
    @EstadoLocal private var verAgentes: Bool
    @EstadoLocal private var verResto: Bool
    init(g: GrupoInv, abierto: Bool = false) { self.g = g; _verAgentes = EstadoLocal(initialValue: true); _verResto = EstadoLocal(initialValue: abierto) }

    var body: some View {
        let i = g.inv, v = g.vivo, vivos = i.procesos.filter { !(g.procesos[$0.id] ?? []).isEmpty }.count
        Bloque(i.proyecto) {
            Menu { Button("Quitar este inventario") { m.quitarInventario(i.proyecto) } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Opciones del inventario de \(i.proyecto)")
        } contenido: {
            Text("\(i.agentes.count) agentes. " + (i.procesos.isEmpty ? "" : "\(vivos) de \(i.procesos.count) procesos en marcha. ") + (i.carpeta as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary)
            if let v {
                if !v.acceso.isEmpty { Text("Estado en vivo: " + v.acceso).foregroundStyle(.orange) }
                if v.salud != nil || v.trabajando {
                    HStack(spacing: 8) {
                        Punto(clase: v.salud == false ? .conocido : .legitimo)
                        Text(verbatim: v.pausado ? "En pausa" : v.trabajando ? "Trabajando: \(v.paso.isEmpty ? "sin detalle" : v.paso), \(v.avance) %" + (v.desde.map { ". Empezó: " + fechaCorta($0) } ?? "") : "En espera")
                    }
                }
                if v.programados > 0 { Text("Tareas programadas: \(v.programados)" + (v.proximo.map { ". La próxima: " + fechaCorta($0) } ?? "")).foregroundStyle(.secondary) }
            }
            ForEach(g.avisos) { a in
                HStack(alignment: .top, spacing: 8) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true); VStack(alignment: .leading, spacing: 1) { Text(verbatim: a.titulo); Text(verbatim: a.detalle).font(.caption).foregroundStyle(.secondary) } }
            }
            DisclosureGroup("Agentes (\(i.agentes.count))", isExpanded: $verAgentes) { agentes(i, v).padding(.top, 6) }
            if !i.procesos.isEmpty { Divider(); ForEach(i.procesos, id: \.id) { fila($0) } }
            if !i.inicios.isEmpty || !i.herramientas.isEmpty || !i.servicios.isEmpty {
                DisclosureGroup("Inicios, herramientas y servicios", isExpanded: $verResto) { resto(i).padding(.top, 6) }
            }
        }
    }

    private func agentes(_ i: Inventario, _ v: EnVivo?) -> some View {
        let porScript = i.agentes.contains { !$0.scripts.isEmpty }, equipos = Dictionary(grouping: i.agentes, by: { $0.equipo ?? "" })
        return VStack(alignment: .leading, spacing: 8) {
            if porScript {
                Text(g.agentes.values.contains { !$0.isEmpty } ? "En marcha los que tienen su propio proceso." : g.enMarcha ? "Trabajan dentro de un mismo programa, así que no se puede saber qué agente está activo." : "No están en marcha.").foregroundStyle(.secondary)
            } else { Text("Son papeles, no programas: la última actividad es la que publica \(i.proyecto).").font(.caption).foregroundStyle(.secondary) }
            ForEach(equipos.keys.sorted(), id: \.self) { e in
                if !e.isEmpty { Text(verbatim: e).font(.subheadline.weight(.semibold)).padding(.top, 2) }
                ForEach(equipos[e]!, id: \.id) { a in agente(a, v) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func agente(_ a: AgenteInv, _ v: EnVivo?) -> some View {
        let r = v?.roles[a.id], u = v?.usos[a.id], pids = g.agentes[a.id] ?? [], modelo = r?.modelo ?? a.modelo ?? ""
        let respaldo = a.respaldo?.modelo.map { "respaldo " + $0 }, linea = [modelo, (r?.esfuerzo ?? a.esfuerzo).map { "esfuerzo " + $0 }, respaldo].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        let activo = !pids.isEmpty || (v?.trabajando == true && v?.clavePaso == a.id)
        return HStack(alignment: .top, spacing: 10) {
            Circle().fill(activo ? Color.green : .secondary.opacity(0.35)).frame(width: 8, height: 8).padding(.top, 5).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: a.titulo).fontWeight(.medium)
                if let q = a.que_hace { Text(verbatim: q).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if !linea.isEmpty { Text(verbatim: linea).font(.caption).foregroundStyle(.secondary) }
                if !a.scripts.isEmpty { Text(verbatim: a.scripts.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(activo ? "En marcha" : v?.roles.isEmpty == false && r == nil ? "Ya no está en \(g.inv.proyecto)" : a.scripts.isEmpty ? "En espera" : g.enMarcha ? "No se sabe" : "Parado").foregroundStyle(activo ? .primary : .secondary)
                if let u { Text("Última vez: " + fechaCorta(u.ultima) + (u.bien ? "" : ", con error")).font(.caption).foregroundStyle(u.bien ? Color.secondary : .orange); if u.hoy > 0 { Text("Hoy: \(u.hoy) \(u.hoy == 1 ? "vez" : "veces")").font(.caption).foregroundStyle(.secondary) } }
            }
        }
    }
    @ViewBuilder private func fila(_ q: ProcesoInv) -> some View {
        let v = g.procesos[q.id] ?? [], ps = v.compactMap { x in m.estado.procesos.first { $0.pid == x.pid } }, seguro = v.contains(where: \.seguro)
        HStack(spacing: 10) {
            Punto(clase: ps.first?.v.clase ?? .gris)
            Celda(texto: q.titulo, sub: [q.puerto.map { "Puerto \($0)" }, q.siempre_activo == true ? "siempre en marcha" : nil, ps.isEmpty ? nil : ps.prefix(4).map { "PID \($0.pid)" }.joined(separator: ", ")].compactMap { $0 }.joined(separator: ", "))
            Spacer()
            Text(!v.isEmpty ? (seguro ? "En marcha" : "Probable: coincide la orden, no la carpeta") : g.enOtro[q.id].map { "Está en \($0)" } ?? "No está en marcha").foregroundStyle(.secondary)
            if let p = ps.first { BotonAcciones { entradas(p, m.estado) } marcar: { MenuMarcar.color([p], m) } }
        }
    }
    private func resto(_ i: Inventario) -> some View {
        let usos = m.estado.api.filas.filter { $0.de == i.proyecto }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(i.inicios, id: \.id) { x in dato(x.id, x.que_hace ?? "", m.estado.inicio.contains { $0.etiqueta == x.id } ? "Instalado" : "No está") }
            ForEach(i.herramientas, id: \.id) { x in dato(x.id, x.uso ?? "", g.herramientas[x.id].map { "En uso (\($0))" } ?? "") }
            ForEach(i.servicios, id: \.id) { x in
                let nombres = Set(hostsPorServicio([i]).filter { s in !Set(s.hosts).isDisjoint(with: x.hosts) }.map(\.nombre))
                dato(x.host ?? x.id, x.uso ?? "", usos.contains { nombres.contains($0.servicio) } ? "Visto, probable" : x.estado?.components(separatedBy: " (").first ?? "")
            }
        }
    }
    private func dato(_ t: String, _ s: String, _ v: String) -> some View { HStack(spacing: 10) { Celda(texto: t, sub: s); Spacer(); Text(verbatim: v).foregroundStyle(.secondary) } }
}

private func diaYHora(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(enEspanol)) }

struct VistaAPI: View {
    @EnvironmentObject var m: Modelo
    let q: String
    @EstadoLocal private var orden = [KeyPathComparator(\UsoAPI.de)]
    private func enBytes(_ b: Double) -> String { b <= 0 ? "—" : ByteCountFormatStyle(style: .file, locale: enEspanol).format(Int64(b)) }
    var body: some View {
        let f = m.estado.api, filas = f.filas.filter { coincide(q, $0.de, $0.programa, $0.servicio) }.sorted(using: orden), hoy = f.filas.map { $0.hoy() }
        let n = hoy.reduce(0) { $0 + $1.conexiones }, b = hoy.reduce(0) { $0 + $1.entra + $1.sale }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hoy: \(n) \(n == 1 ? "conexión" : "conexiones")" + (f.conBytes ? ", \(enBytes(b)) en total" : "") + ". Abiertas ahora: \(f.filas.reduce(0) { $0 + $1.abiertas }).").fontWeight(.medium)
                Text("Son conexiones, no peticiones: una puede llevar muchas. El contenido va cifrado y no se ve. El servicio se deduce de la dirección, así que nunca es seguro. Las conexiones muy breves pueden escaparse entre revisiones.")
                if let d = f.aprendiendoHasta { Text("Aprendiendo lo habitual hasta \(fechaCorta(d)); después avisará cuando un agente use un servicio nuevo.") }
            }
            .font(.callout).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.background)
            Table(filas, sortOrder: $orden) {
                TableColumn("De quién", value: \.de).width(min: 110, ideal: 150)
                TableColumn("Programa", value: \.programa).width(min: 70, ideal: 90)
                TableColumn("Servicio", value: \.servicio) { Celda(texto: $0.servicio, sub: $0.certeza == .sin ? "" : $0.certeza.rawValue) }.width(min: 130, ideal: 190)
                TableColumn("Estado", value: \.abiertas) { Text($0.estado) }.width(min: 100, ideal: 130)
                TableColumn("Conexiones", value: \.nConexiones) { Text("\($0.nConexiones)").monospacedDigit() }.width(80)
                TableColumn("Datos", value: \.bytes) { Celda(texto: enBytes($0.bytes), sub: $0.bytes > 0 ? "↓ \(enBytes($0.total.entra))  ↑ \(enBytes($0.total.sale))" : "") }.width(min: 90, ideal: 150)
                TableColumn("Primera vez", value: \.primera) { Text(diaYHora($0.primera)) }
                TableColumn("Última vez", value: \.ultima) { Text(diaYHora($0.ultima)) }
            }
        }
    }
}

struct BloqueInventarios: View {
    @EnvironmentObject var m: Modelo
    @AppStorage("leerArchivosInventario") private var archivos = false
    var body: some View {
        Bloque("Inventarios de proyectos") { Button("Importar inventario…") { m.elegirInventario() } } contenido: {
            Text("Un archivo JSON con los agentes, procesos y servicios que esperas de un proyecto. Se guarda una copia y se te avisa de lo que no coincida.").foregroundStyle(.secondary)
            if !m.avisoInventario.isEmpty { Text(verbatim: m.avisoInventario).foregroundStyle(.orange) }
            Toggle("Leer también el archivo de agentes del proyecto si su servidor está parado", isOn: $archivos)
            Text("Apagado al principio: macOS puede pedir permiso para esa carpeta. Solo se lee.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension Modelo {
    func elegirInventario() {
        let p = NSOpenPanel()
        p.message = "Elige el inventario del proyecto (archivo JSON)."; p.prompt = "Importar"; p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        do { let i = try motor.inventarios.importar(u); avisoInventario = ""; motor.revisarAhora(); mensajeInventario(i) } catch { avisoInventario = error.localizedDescription }
    }
    private func mensajeInventario(_ i: Inventario) { ultimo = Resultado(ok: true, texto: "Inventario de \(i.proyecto) importado: \(i.agentes.count) agentes y \(i.procesos.count) procesos.") }
    func quitarInventario(_ p: String) { motor.inventarios.quitar(p); motor.revisarAhora() }
}

/// Uso: monitor --inventario <archivo>
func importarDesdeOrden(_ r: String, en carpeta: URL = Motor.carpeta) -> Bool {
    do { let i = try Inventarios(carpeta: carpeta).importar(URL(fileURLWithPath: r)); print("\(i.proyecto): \(i.agentes.count) agentes, \(i.procesos.count) procesos"); return true } catch { print(error.localizedDescription); return false }
}
