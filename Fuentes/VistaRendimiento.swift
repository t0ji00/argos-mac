import SwiftUI

// MARK: - Gráfica

struct Linea { var nombre: String, tramos: [[(t: Double, v: Double)]], discontinua = false }

/// Una escala redonda por encima del máximo: 1, 2 o 5 por una potencia de diez.
func topeRedondo(_ x: Double, minimo: Double) -> Double {
    let v = max(x, minimo), p = pow(10, floor(log10(v)))
    return [1, 2, 5, 10].map { $0 * p }.first { $0 >= v * 0.999 } ?? v
}

/// Dibujada con Canvas, que gasta menos que Swift Charts al repintarse cada 2 segundos.
struct Grafica: View {
    let titulo: String, lineas: [Linea], periodo: Periodo, ahora: Double
    var tope: Double?, minimo = 1.0, marcas: [(Double, String)]?, alto: CGFloat = 90
    let texto: (Double) -> String

    var body: some View {
        let todos = lineas.flatMap { $0.tramos.flatMap { $0.map(\.v) } }, techo = tope ?? topeRedondo(todos.max() ?? 0, minimo: minimo)
        let ejes = marcas ?? [(techo, texto(techo)), (techo / 2, texto(techo / 2)), (0, texto(0))]
        VStack(alignment: .leading, spacing: 4) {
            if lineas.count > 1 {
                HStack(spacing: 14) {
                    ForEach(lineas.indices, id: \.self) { i in
                        HStack(spacing: 5) {
                            Canvas { c, s in var p = Path(); p.move(to: CGPoint(x: 0, y: s.height / 2)); p.addLine(to: CGPoint(x: s.width, y: s.height / 2)); c.stroke(p, with: .color(color(lineas[i])), style: estilo(lineas[i])) }.frame(width: 22, height: 8)
                            Text(lineas[i].nombre).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                ZStack {
                    Canvas(rendersAsynchronously: false) { c, s in dibujar(&c, s, techo, todos.isEmpty ? [0] : ejes.map(\.0)) }
                    if todos.isEmpty { Text("Todavía no hay datos").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(height: alto)
                GeometryReader { g in
                    ForEach(ejes.indices, id: \.self) { i in
                        Text(ejes[i].1).font(.caption2).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                            .frame(width: g.size.width, alignment: .leading).position(x: g.size.width / 2, y: min(g.size.height - 5, max(6, g.size.height * (1 - ejes[i].0 / techo))))
                    }
                }
                .frame(width: 62, height: alto)
            }
            HStack {
                Text(periodo == .cinco ? "Hace 5 min" : hora(ahora - periodo.segundos)); Spacer()
                Text(periodo == .cinco ? "2 min 30 s" : hora(ahora - periodo.segundos / 2)); Spacer()
                Text("Ahora")
            }
            .font(.caption2).foregroundStyle(.secondary).padding(.trailing, 68)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gráfica de \(titulo), \(periodo.rawValue)")
        .accessibilityValue(lineas.map { l in
            let v = l.tramos.flatMap { $0.map(\.v) }
            return v.isEmpty ? "\(l.nombre): sin datos" : "\(l.nombre): ahora \(texto(v.last!)), media \(texto(v.reduce(0, +) / Double(v.count))), máximo \(texto(v.max()!))"
        }.joined(separator: ". "))
    }

    private func hora(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: enEspanol)) }
    private func color(_ l: Linea) -> Color { l.discontinua ? .primary : .accentColor }
    private func estilo(_ l: Linea) -> StrokeStyle { StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: l.discontinua ? [4, 4] : []) }
    private func dibujar(_ c: inout GraphicsContext, _ s: CGSize, _ techo: Double, _ rayas: [Double]) {
        for y in rayas {
            var p = Path(); let h = min(s.height - 0.5, max(0.5, s.height * (1 - y / techo)))
            p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: s.width, y: h))
            c.stroke(p, with: .color(.primary.opacity(0.13)), lineWidth: 1)
        }
        c.clip(to: Path(CGRect(x: 0, y: -1, width: s.width, height: s.height + 2)))
        func punto(_ q: (t: Double, v: Double)) -> CGPoint { CGPoint(x: s.width * (1 - (ahora - q.t) / periodo.segundos), y: 1 + (s.height - 2) * (1 - min(1, max(0, q.v / techo)))) }
        for l in lineas { for t in l.tramos where !t.isEmpty {
            let ps = t.map(punto)
            // Un dato suelto entre dos huecos se ve como un punto.
            if ps.count == 1 { c.fill(Path(ellipseIn: CGRect(x: ps[0].x - 1.5, y: ps[0].y - 1.5, width: 3, height: 3)), with: .color(color(l))); continue }
            var p = Path(); p.addLines(ps)
            if !l.discontinua {
                var a = p; a.addLine(to: CGPoint(x: ps.last!.x, y: s.height)); a.addLine(to: CGPoint(x: ps[0].x, y: s.height)); a.closeSubpath()
                c.fill(a, with: .color(.accentColor.opacity(0.16)))
            }
            c.stroke(p, with: .color(color(l)), style: estilo(l))
        } }
    }
}

// MARK: - Recursos

enum Recurso: String, CaseIterable, Identifiable {
    case cpu = "Procesador", gpu = "Gráfica", temp = "Temperatura", ram = "Memoria", disco = "Disco", red = "Red", energia = "Energía"
    var id: String { rawValue }
    var icono: String { ["cpu", "display", "thermometer", "memorychip", "internaldrive", "network", "bolt"][Self.allCases.firstIndex(of: self)!] }

    func valor(_ m: Muestra) -> String {
        switch self {
        case .cpu: return enPorcentaje(m.cpu?.total)
        case .gpu: return enPorcentaje(m.gpu.uso)
        case .temp: return m.temp.cpu.map { "\(enGrados($0.media)), \(nombreTermico(m.termico).lowercased())" } ?? nombreTermico(m.termico)
        case .ram: return m.ram.map { "Presión \($0.textoPresion)" } ?? noDisponible
        case .disco: return m.volumenes.first { $0.ruta == "/" }.map { "\(enBytes($0.libre)) libres" } ?? noDisponible
        case .red: return m.baja == nil && m.sube == nil ? noDisponible : "↓ \(enVelocidad(m.baja))  ↑ \(enVelocidad(m.sube))"
        case .energia: return m.bateria == nil ? "Sin batería" : enVatios(m.bateria?.vatiosMac)
        }
    }
    func detalle(_ m: Muestra) -> String {
        switch self {
        case .cpu:
            guard let c = m.cpu else { return "Esperando la segunda lectura" }
            let p = mediaDe(c.nucleos, m.clases.rendimiento), e = mediaDe(c.nucleos, m.clases.eficiencia)
            return p == nil && e == nil ? "\(c.nucleos.count) núcleos" : "Rendimiento \(enPorcentaje(p)), eficiencia \(enPorcentaje(e))"
        case .gpu: return m.gpu.memoriaMB.map { "Usa \(enMB($0)) de la RAM" } ?? "Memoria: no disponible"
        case .temp:
            let x = [m.temp.gpu.map { "Gráfica \(enGrados($0.media))" }, m.temp.bateria.map { "Batería \(enGrados($0.media))" }].compactMap { $0 }
            return m.temp.cpu == nil ? "Grados del procesador: no disponible" + (x.isEmpty ? "" : ". " + x.joined(separator: ", ")) : x.isEmpty ? "Media del procesador" : x.joined(separator: ". ")
        case .ram: return m.ram.map { "\(enGB($0.usada)) de \(enGB($0.total)) en uso. Intercambio: \($0.swap.map(enMB) ?? noDisponible.lowercased())" } ?? ""
        case .disco: return m.lee == nil && m.escribe == nil ? "Lectura y escritura: no disponible" : "Lee \(enVelocidad(m.lee)), escribe \(enVelocidad(m.escribe))"
        case .red: return m.bajaEsMinimo ? "La bajada es un mínimo" : "Total de las interfaces del Mac"
        case .energia: return (m.bateria.map { "Batería \(enPorcentaje($0.carga.map(Double.init))), \(estadoBateria($0))" } ?? "Consumo: no disponible")
        }
    }
    func grafica(_ f: FotoRend, _ p: Periodo, alto: CGFloat = 90) -> Grafica {
        let t = f.muestra?.fecha.timeIntervalSince1970 ?? 0
        func l(_ n: String, _ s: Serie, _ d: Bool = false) -> Linea { Linea(nombre: n, tramos: f.historial.tramos(s, p, ahora: t), discontinua: d) }
        func pct(_ x: Double) -> String { "\(Int(x.rounded())) %" }
        switch self {
        case .cpu: return Grafica(titulo: rawValue, lineas: [l("Uso", .cpu)], periodo: p, ahora: t, tope: 100, alto: alto, texto: pct)
        case .gpu: return Grafica(titulo: rawValue, lineas: [l("Uso", .gpu)], periodo: p, ahora: t, tope: 100, alto: alto, texto: pct)
        case .temp: return m(f) == nil ? termica(f, p, alto) : Grafica(titulo: "temperatura del procesador", lineas: [l("Media del procesador", .tempCPU), l("Punto más caliente", .tempMax, true)], periodo: p, ahora: t, tope: 110, marcas: [(100, "100°"), (50, "50°"), (0, "0°")], alto: alto, texto: enGrados)
        case .ram: return Grafica(titulo: rawValue, lineas: [l("Memoria usada", .ram)], periodo: p, ahora: t, tope: 100, alto: alto, texto: pct)
        case .disco: return Grafica(titulo: rawValue, lineas: [l("Lectura", .lee), l("Escritura", .escribe, true)], periodo: p, ahora: t, minimo: 1e6, alto: alto) { enVelocidad($0) }
        case .red: return Grafica(titulo: rawValue, lineas: [l("Bajada", .baja), l("Subida", .sube, true)], periodo: p, ahora: t, minimo: 1e5, alto: alto) { enVelocidad($0) }
        case .energia:
            return Grafica(titulo: "consumo del Mac", lineas: [l("Consumo", .vatios)], periodo: p, ahora: t, minimo: 10, alto: alto) { "\(Int($0)) W" }
        }
    }
    private func m(_ f: FotoRend) -> GrupoTemp? { f.muestra?.temp.cpu }
    func termica(_ f: FotoRend, _ p: Periodo, _ alto: CGFloat) -> Grafica {
        let t = f.muestra?.fecha.timeIntervalSince1970 ?? 0
        return Grafica(titulo: "estado térmico", lineas: [Linea(nombre: "Estado térmico", tramos: f.historial.tramos(.termico, p, ahora: t))], periodo: p, ahora: t, tope: 3, marcas: [(3, "Crítico"), (2, "Caliente"), (1, "Tibio"), (0, "Normal")], alto: alto) { nombreTermico(Int($0)) }
    }
}
func nombreTermico(_ n: Int) -> String { nombresTermicos.indices.contains(n) ? nombresTermicos[n] : noDisponible }
func estadoBateria(_ b: DatosBateria) -> String { b.cargando ? "cargando" : b.enchufado ? "enchufado, sin cargar" : "sin cargador" }

private struct Dato: View {
    let nombre: String, valor: String
    var nota = ""
    init(_ n: String, _ v: String, _ nota: String = "") { nombre = n; valor = v; self.nota = nota }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) { Text(verbatim: nombre); if !nota.isEmpty { Text(nota).font(.caption).foregroundStyle(.secondary) } }
            Spacer(minLength: 12)
            Text(verbatim: valor).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
private struct Barra: View {
    let nombre: String, valor: Double?
    var body: some View {
        HStack(spacing: 8) {
            Text(nombre).font(.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    if let v = valor { Capsule().fill(Color.accentColor).frame(width: max(2, g.size.width * min(1, v / 100))) }
                }
            }.frame(height: 6)
            Text(enPorcentaje(valor)).font(.caption).monospacedDigit().frame(width: 74, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(nombre).accessibilityValue(enPorcentaje(valor))
    }
}

// MARK: - Sección

struct VistaRendimiento: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroRend
    private var recurso: Recurso? { m.recorrido.actual.filtro.flatMap(Recurso.init) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Dentro de un panel para que se lea con fondo de pantalla; si no cabe, el periodo baja a otra línea.
                ViewThatFits(in: .horizontal) {
                    HStack { recursos; Spacer(); periodos }
                    VStack(alignment: .leading, spacing: 8) { recursos; periodos }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                if let x = c.foto.muestra {
                    if let r = recurso { detalle(r, x) } else { todo(x) }
                } else { Text("Haciendo la primera lectura…").foregroundStyle(.secondary) }
            }
            .padding(18)
        }
    }

    private var recursos: some View { Picker("Recurso", selection: m.filtro("Todo")) { Text("Todo").tag("Todo"); ForEach(Recurso.allCases) { Text($0.rawValue).tag($0.rawValue) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
    private var periodos: some View { Picker("Periodo", selection: $c.periodo) { ForEach(Periodo.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize().accessibilityLabel("Periodo de las gráficas") }

    @ViewBuilder private func todo(_ x: Muestra) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
            ForEach(Recurso.allCases) { r in
                Button { m.recorrido.filtrar(r.rawValue) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: r.icono).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                            Text(r.rawValue).font(.headline); Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                        Text(r.valor(x)).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        Text(r.detalle(x)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        r.grafica(c.foto, c.periodo)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).modifier(Panel())
                }
                .buttonStyle(.plain).accessibilityHint("Ver detalle")
            }
        }
        proyectos(x)
        avisos
        Bloque("Cómo leerlo") { EmptyView() } contenido: {
            Text("Es normal que el procesador o la gráfica estén al máximo mientras trabajan. Un corte en una gráfica es un rato sin datos: el Mac dormía o la app estaba cerrada.").foregroundStyle(.secondary)
            Dato("Encendido desde hace", enDuracion(x.encendido))
        }
    }

    private func proyectos(_ x: Muestra) -> some View {
        let otros = porProyecto(m.estado, x), p = otros + [propio(m.estado, x)]
        return Bloque("Por proyecto") { Button("Ver agentes") { m.recorrido.ir(.agentes) } } contenido: {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow { ForEach(["", "Procesos", "Procesador, % del Mac", "Gráfica", "Memoria", "Lee", "Escribe"], id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) } }
                    ForEach(p) { y in
                        GridRow {
                            Text(verbatim: y.nombre).lineLimit(1)
                            Text(y.procesos == 0 && y.sinCPU ? "–" : "\(y.procesos)")
                            Text(y.sinCPU ? "–" : enDelMac(y.cpu))
                            Text(x.hayGpuPid ? enPorcentaje(y.gpu) : noDisponible)
                            Text(y.sinCPU && y.procesos == 0 ? "–" : enMB(y.mb))
                            Text(y.conDisco ? enVelocidad(y.lee) : "—"); Text(y.conDisco ? enVelocidad(y.escribe) : "—")
                        }
                        .monospacedDigit().lineLimit(1)
                    }
                }
                if otros.isEmpty { Text("Importa un inventario en Agentes para ver aquí también lo que consume cada proyecto.").foregroundStyle(.secondary) }
                Text("Suma los procesos que ha lanzado cada proyecto. En el procesador, 100 % es el Mac entero. " + ayudaPropio).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var avisos: some View {
        Bloque("Avisos de rendimiento") { BotonAjustes { Text("Configurar") } } contenido: {
            if c.foto.avisos.isEmpty { Text("Ninguno reciente. No son avisos de seguridad.").foregroundStyle(.secondary) }
            ForEach(c.foto.avisos.prefix(5)) { a in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(fechaCorta(a.fecha)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Celda(texto: a.titulo, sub: a.detalle)
                }
            }
        }
    }

    // MARK: Detalle

    @ViewBuilder private func detalle(_ r: Recurso, _ x: Muestra) -> some View {
        Bloque(r.rawValue) { EmptyView() } contenido: {
            Text(r.valor(x)).font(.title.weight(.semibold)).monospacedDigit()
            Text(r.detalle(x)).foregroundStyle(.secondary)
            r.grafica(c.foto, c.periodo, alto: 190)
        }
        let p = porPrograma(m.estado.procesos, x)
        switch r {
        case .cpu:
            Bloque("Por núcleo") { EmptyView() } contenido: {
                if let u = x.cpu {
                    let suelto = x.clases.rendimiento.isEmpty
                    ForEach([("Rendimiento", x.clases.rendimiento), ("Eficiencia", x.clases.eficiencia), ("Núcleos", suelto ? Array(u.nucleos.indices) : [])].filter { !$0.1.isEmpty }, id: \.0) { g in
                        Text("\(g.0): \(enPorcentaje(mediaDe(u.nucleos, g.1)))").fontWeight(.medium)
                        ForEach(Array(g.1.enumerated()), id: \.element) { n, i in Barra(nombre: "Núcleo \(n + 1)", valor: u.nucleos[i]) }
                    }
                    Divider()
                    Dato("Programas", enPorcentaje(u.usuario)); Dato("macOS", enPorcentaje(u.sistema))
                }
                if x.carga.count == 3 { Dato("Carga media", x.carga.map { $0.formatted(.number.precision(.fractionLength(1)).locale(enEspanol)) }.joined(separator: " / "), "Procesos que usan o esperan procesador en 1, 5 y 15 minutos. Más de \(ProcessInfo.processInfo.processorCount) es cola.") }
            }
            lista("Programas que más procesador usan (% del Mac)", p, \.cpu) { enDelMac($0.cpu) }
            nota("100 % es el Mac entero, con sus \(nucleosDelMac) núcleos, en toda la app. Entre paréntesis, cuántos procesos suma cada programa. El Monitor de Actividad cuenta por núcleo: allí el mismo programa sale \(nucleosDelMac) veces más alto.")
        case .gpu:
            Bloque("Memoria") { EmptyView() } contenido: { Dato("En uso por la gráfica", x.gpu.memoriaMB.map(enMB) ?? noDisponible, "En los Mac con Apple silicon no tiene memoria propia: usa parte de la RAM, y ya está contada en Memoria.") }
            if x.hayGpuPid { lista("Programas que más gráfica usan", p, \.gpu) { enPorcentaje($0.gpu) } } else { nota("El uso por programa no está disponible en este Mac.") }
            nota("Son datos del controlador de la gráfica. Apple no los documenta y podrían faltar en otra versión de macOS.")
        case .temp:
            Bloque("Por partes") { EmptyView() } contenido: {
                parte("Procesador", x.temp.cpu, .tempMax, x)
                parte("Gráfica", x.temp.gpu, .tempGPU, x)
                parte("Batería", x.temp.bateria, .tempBateria, x)
            }
            Bloque("Estado térmico") { EmptyView() } contenido: {
                Dato("Según macOS", nombreTermico(x.termico), "Con «Caliente» o «Crítico», macOS baja el rendimiento para enfriarse. Es lo que cuenta para el aviso de calor.")
                if x.temp.cpu != nil { r.termica(c.foto, c.periodo, 60) }
            }
            if x.temp.gpu != nil { Bloque("Gráfica y batería") { EmptyView() } contenido: {
                let t = x.fecha.timeIntervalSince1970
                Grafica(titulo: "temperatura de la gráfica y la batería", lineas: [Linea(nombre: "Gráfica", tramos: c.foto.historial.tramos(.tempGPU, c.periodo, ahora: t)), Linea(nombre: "Batería", tramos: c.foto.historial.tramos(.tempBateria, c.periodo, ahora: t), discontinua: true)], periodo: c.periodo, ahora: t, tope: 110, marcas: [(100, "100°"), (50, "50°"), (0, "0°")], alto: 90, texto: enGrados)
            } }
            lista("Programas que más procesador usan (% del Mac)", p, \.cpu) { enDelMac($0.cpu) }
            nota("Los grados vienen de sensores que Apple no documenta y pueden faltar tras una actualización; el estado térmico es oficial.")
        case .ram:
            Bloque("Presión") { EmptyView() } contenido: {
                Text("Fíjate en la presión más que en el porcentaje: macOS llena la RAM a propósito para ir más rápido, y solo hay problema cuando la presión sube.").foregroundStyle(.secondary)
                Grafica(titulo: "presión de memoria", lineas: [Linea(nombre: "Presión", tramos: c.foto.historial.tramos(.presion, c.periodo, ahora: x.fecha.timeIntervalSince1970))], periodo: c.periodo, ahora: x.fecha.timeIntervalSince1970, tope: 2,
                        marcas: [(2, "Crítica"), (1, "Alta"), (0, "Normal")], alto: 60) { ["Normal", "Alta", "Crítica"][min(2, max(0, Int($0)))] }
            }
            Bloque("Reparto") { EmptyView() } contenido: {
                if let y = x.ram {
                    Dato("Programas", enMB(y.apps)); Dato("Reservada", enMB(y.reservada), "La usa macOS y no se puede mover al disco.")
                    Dato("Comprimida", enMB(y.comprimida), "macOS encoge lo que no se está usando para hacer sitio.")
                    Dato("En caché", enMB(y.cache), "Se libera en cuanto hace falta. No cuenta como usada.")
                    Dato("Intercambio (swap)", y.swap.map { s in enMB(s) + (y.swapTotal.map { " de " + enMB($0) } ?? "") } ?? noDisponible, "Parte de la memoria que macOS ha pasado al disco.")
                }
            }
            lista("Programas que más memoria usan", p, \.mb) { enMB($0.mb) + ($0.conRSS ? " RSS" : "") }
            nota(notaMemoria)
        case .disco:
            Bloque("Espacio") { EmptyView() } contenido: {
                ForEach(x.volumenes) { v in
                    Dato(v.nombre, v.soloLectura ? "Solo lectura, \(enBytes(v.total))" : "\(enBytes(v.libre)) libres de \(enBytes(v.total))")
                    if !v.soloLectura { ProgressView(value: min(1, max(0, 1 - v.libre / max(1, v.total)))).accessibilityLabel("Espacio usado en \(v.nombre)") }
                }
                Dato("Estado del disco interno (SMART)", c.foto.smart ?? "Comprobando…")
                Text("El Finder puede decir que hay más espacio, porque suma lo que macOS puede borrar si hace falta.").font(.caption).foregroundStyle(.secondary)
            }
            lista("Programas que más leen", p.filter(\.conDisco), \.lee) { enVelocidad($0.lee) }
            lista("Programas que más escriben", p.filter(\.conDisco), \.escribe) { enVelocidad($0.escribe) }
            nota("Por programa solo salen los tuyos: macOS no da a esta app lo que leen y escriben los del sistema. No se mira ninguna carpeta.")
        case .red:
            BloqueTrafico(t: m.estado.trafico)
            lista("Programas que más reciben", p, \.baja) { enVelocidad($0.baja) }
            lista("Programas que más envían", p, \.sube) { enVelocidad($0.sube) }
            nota((x.bajaEsMinimo ? "Esta versión de macOS no da el total recibido, así que la bajada suma lo que recibe cada programa. Es un mínimo: puede faltar lo de conexiones muy breves. " : "") + "No cuenta lo que va dentro de este Mac.")
        case .energia:
            Bloque("Batería") { EmptyView() } contenido: {
                if let b = x.bateria {
                    Dato("Carga", enPorcentaje(b.carga.map(Double.init)) + ", " + estadoBateria(b))
                    if let n = b.minutos { Dato(b.cargando ? "Tiempo hasta llenarse" : "Tiempo restante", enDuracion(Double(n) * 60)) }
                    Dato("Consumo del Mac", enVatios(b.vatiosMac), "Lo mide la batería y se actualiza más o menos cada minuto.")
                    Dato((b.vatiosBateria ?? 0) < 0 ? "Sale de la batería" : "Entra en la batería", enVatios(b.vatiosBateria.map(abs)))
                    Dato("Ciclos de carga", b.ciclos.map(String.init) ?? noDisponible)
                    Dato("Condición", b.aviso.map { _ in "macOS recomienda revisarla" } ?? "Sin avisos de macOS")
                } else { Text("Este Mac no tiene batería, así que no se puede saber su consumo sin administrador.").foregroundStyle(.secondary) }
            }
        }
    }

    private func parte(_ n: String, _ g: GrupoTemp?, _ s: Serie, _ x: Muestra) -> some View {
        let alto = c.foto.historial.tramos(s, c.periodo, ahora: x.fecha.timeIntervalSince1970).flatMap { $0.map(\.v) }.max()
        return Dato(n, enGrados(g?.media), g.map { "Media de \($0.sensores) sensor\($0.sensores == 1 ? "" : "es"). El más caliente, \(enGrados($0.maximo))." + (alto.map { " \(s == .tempMax ? "Máximo" : "Media más alta") en \(c.periodo.rawValue): \(enGrados($0))." } ?? "") } ?? "Este Mac no da este dato.")
    }
    private func nota(_ t: String) -> some View { Text(t).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel()) }

    private func lista(_ titulo: String, _ p: [Consumo], _ k: KeyPath<Consumo, Double>, _ texto: @escaping (Consumo) -> String) -> some View {
        let x = p.filter { $0[keyPath: k] > 0 }.sorted { ($0[keyPath: k], $1.id) > ($1[keyPath: k], $0.id) }.prefix(8)
        return Bloque(titulo) { Button("Ver procesos") { m.recorrido.ir(.procesos) } } contenido: {
            if x.isEmpty { Text("Ninguno ahora mismo.").foregroundStyle(.secondary) }
            ForEach(x) { y in
                HStack(spacing: 8) {
                    Text(verbatim: y.conCopias).lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel(y.procesos > 1 ? "\(y.nombre), \(y.procesos) procesos" : y.nombre)
                    Spacer()
                    Text(texto(y)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Button { m.irAPid = y.pid; m.recorrido.ir(.procesos) } label: { Image(systemName: "arrow.right.circle") }.buttonStyle(.borderless)
                        .help("Ver \(y.nombre) en Procesos").accessibilityLabel("Ver \(y.nombre) en Procesos")
                }
            }
        }
    }
}

/// Lo justo para Inicio.
struct ResumenRendimiento: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroRend
    var body: some View {
        Bloque("Rendimiento") { Button("Ver rendimiento") { m.recorrido.ir(.rendimiento) } } contenido: {
            if let x = c.foto.muestra {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14, alignment: .topLeading)], alignment: .leading, spacing: 12) {
                    ForEach(Recurso.allCases) { r in
                        Button { m.recorrido.ir(.rendimiento, filtro: r.rawValue) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(r.rawValue, systemImage: r.icono).font(.caption).foregroundStyle(.secondary)
                                Text(r.valor(x)).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityHint("Ver detalle")
                    }
                }
            } else { Text("Haciendo la primera lectura…").foregroundStyle(.secondary) }
        }
    }
}

struct AjustesRendimiento: View {
    @ObservedObject var c: CentroRend
    var body: some View {
        let a = c.ajustes
        Form {
            Section {
                Toggle("Poco espacio en el disco", isOn: a.disco)
                if a.wrappedValue.disco { Picker("Avisar con menos de", selection: a.discoGB) { ForEach(opciones([5, 10, 20, 50, 100], a.wrappedValue.discoGB), id: \.self) { Text("\($0) GB").tag($0) } } }
                Toggle("Presión de memoria crítica", isOn: a.presion)
                Toggle("El Mac está caliente o en estado crítico", isOn: a.termico)
                Toggle("Batería baja sin cargador", isOn: a.bateria)
                if a.wrappedValue.bateria { Picker("Avisar con", selection: a.bateriaPct) { ForEach(opciones([10, 15, 20, 30], a.wrappedValue.bateriaPct), id: \.self) { Text("\($0) % o menos").tag($0) } } }
            } header: { Text("Avisar de") }
            Section {
                Toggle("Un programa usa mucho procesador", isOn: a.programa)
                if a.wrappedValue.programa { Picker("Por encima de", selection: a.programaPct) { ForEach(opciones([15, 20, 30, 50, 75], a.wrappedValue.programaPct), id: \.self) { Text("\($0) % del Mac").tag($0) } } }
                Toggle("Un programa usa mucha memoria", isOn: a.programaRAM)
                if a.wrappedValue.programaRAM { Picker("Por encima de", selection: a.programaRAMPct) { ForEach(opciones([20, 35, 50, 70], a.wrappedValue.programaRAMPct), id: \.self) { Text("\($0) % de la RAM").tag($0) } } }
                if a.wrappedValue.programa || a.wrappedValue.programaRAM {
                    Picker("Avisar solo si dura", selection: a.programaMin) { ForEach(opciones([5, 10, 15, 30, 60], a.wrappedValue.programaMin), id: \.self) { Text("\($0) min").tag($0) } }
                    Toggle("Contar también los programas de tus proyectos", isOn: a.incluirProyectos)
                }
            } header: { Text("Por programa") } footer: { Text("Suma todos los procesos del programa. Los de tus proyectos no cuentan al principio, porque es normal que trabajen mucho rato. Solo avisa: no cierra ni pausa nada.").foregroundStyle(.secondary) }
            Section {
                Toggle("Uso alto del procesador", isOn: a.cpu)
                Toggle("Uso alto de la tarjeta gráfica", isOn: a.gpu)
                if a.wrappedValue.cpu || a.wrappedValue.gpu { Picker("Avisar por encima de", selection: a.tope) { ForEach(opciones([80, 90, 95], a.wrappedValue.tope), id: \.self) { Text("\($0) %").tag($0) } } }
            } footer: { Text("Apagados al principio: es normal que un trabajo largo los use al máximo.").foregroundStyle(.secondary) }
            Section {
                Picker("Avisar solo si dura", selection: a.minutos) { ForEach(opciones([1, 2, 5, 10], a.wrappedValue.minutos), id: \.self) { Text("\($0) min").tag($0) } }
            } footer: { Text("Cada aviso sale una vez y no se repite hasta que se arregla, ni antes de una hora; el del calor, ni antes de tres, y solo si dura 3 minutos o más. Son de rendimiento, no de seguridad: no aparecen en «Para revisar».").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }
    private func opciones(_ x: [Int], _ actual: Int) -> [Int] { Array(Set(x + [actual])).sorted() }
}
