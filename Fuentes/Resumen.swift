import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Resumen de los últimos 7 días, dentro de la app y en PDF. No se envía a ningún sitio.

struct ResumenSemanal {
    struct Linea { var texto: String, valor = "", detalle = "" }
    struct Parte { var titulo: String, lineas: [Linea], vacio = "" }
    var desde: Date, hasta: Date, frase: String, partes: [Parte]
}

func resumirSemana(_ e: Estado, eventos: [Evento], acciones: [RegistroAccion], rendimiento: [AvisoRend], pendientes: [Recomendacion], ahora: Date = Date()) -> ResumenSemanal {
    let desde = ahora.addingTimeInterval(-7 * 86400), ev = eventos.filter { $0.fecha >= desde && $0.fecha <= ahora }.sorted { $0.fecha > $1.fecha }
    func n(_ x: Int, _ uno: String, _ varios: String) -> String { x == 0 ? "Ninguno" : x == 1 ? "1 \(uno)" : "\(x) \(varios)" }
    let graves = ev.filter { $0.nivel == .alta }, medias = ev.filter { $0.nivel == .media }
    var p: [ResumenSemanal.Parte] = []
    p.append(.init(titulo: "Cambios de la semana", lineas: [.init(texto: "Graves", valor: "\(graves.count)"), .init(texto: "Importantes", valor: "\(medias.count)"), .init(texto: "Informativos", valor: "\(ev.count - graves.count - medias.count)")]))
    let vistos = (graves + medias).reduce(into: (r: [(Evento, Int)](), i: [String: Int]())) { a, x in
        if let k = a.i[x.titulo] { a.r[k].1 += 1 } else { a.i[x.titulo] = a.r.count; a.r.append((x, 1)) }
    }.r
    p.append(.init(titulo: "Lo más importante", lineas: vistos.prefix(12).map { .init(texto: $0.0.titulo + ($0.1 > 1 ? " (\($0.1) veces)" : ""), valor: fechaCorta($0.0.fecha), detalle: $0.0.detalle.replacingOccurrences(of: "\n", with: "  ")) }
                    + (vistos.count > 12 ? [.init(texto: "Y \(vistos.count - 12) más, en Historial")] : []), vacio: "Nada grave ni importante."))
    p.append(.init(titulo: "Pendiente de revisar ahora", lineas: pendientes.prefix(10).map { .init(texto: $0.hacer, detalle: $0.porque) } + (pendientes.count > 10 ? [.init(texto: "Y \(pendientes.count - 10) más, en Inicio")] : []), vacio: "Nada pendiente."))
    let t = e.trafico, suma = Trafico.claves(7, ahora).map(t.total).reduce(Bytes(), +)
    p.append(.init(titulo: "Internet", lineas: t.desde == nil ? [] : [.init(texto: "Total medido", valor: "↓ \(enBytes(suma.baja))  ↑ \(enBytes(suma.sube))", detalle: "Durante \(enDuracion(t.medido(.semana, ahora))). Es un mínimo.")]
                    + t.programas(.semana, ahora).prefix(6).map { .init(texto: $0.nombre, valor: "↓ \(enBytes($0.b.baja))  ↑ \(enBytes($0.b.sube))") }, vacio: "Todavía no hay datos."))
    let r = rendimiento.filter { $0.fecha >= desde }
    p.append(.init(titulo: "Rendimiento", lineas: r.prefix(8).map { .init(texto: $0.titulo, valor: fechaCorta($0.fecha), detalle: $0.detalle) }, vacio: "Sin avisos."))
    let ac = acciones.filter { $0.fecha >= desde }.sorted { $0.fecha > $1.fecha }
    p.append(.init(titulo: "Lo que hiciste desde Argos", lineas: ac.prefix(8).map { .init(texto: "\($0.accion): \($0.objeto)", valor: fechaCorta($0.fecha), detalle: $0.resultado) }, vacio: "Ninguna acción."))
    p.append(.init(titulo: "Protecciones de macOS", lineas: e.protecciones.map { .init(texto: $0.nombre, valor: $0.activo.map { $0 ? "Activada" : "Desactivada" } ?? "No se sabe") }, vacio: "Aún no se han leído."))
    let frase = graves.isEmpty ? (medias.isEmpty ? "Semana tranquila: ningún cambio grave ni importante." : "Nada grave. \(n(medias.count, "cambio importante", "cambios importantes")).")
        : "\(n(graves.count, "cambio grave", "cambios graves")) y \(medias.count == 0 ? "ninguno importante" : n(medias.count, "importante", "importantes"))."
    return ResumenSemanal(desde: desde, hasta: ahora, frase: frase, partes: p)
}

/// Quita del texto lo que identifica a la persona o su red. Las rutas y direcciones se cambian enteras, no a medias.
func ocultarDatos(_ s: String, usuario: String = NSUserName(), nombre: String = NSFullUserName(), equipo: String = Host.current().localizedName ?? "") -> String {
    var r = s
    func cambiar(_ patron: String, _ por: String) { r = r.replacingOccurrences(of: patron, with: por, options: [.regularExpression, .caseInsensitive]) }
    cambiar(#"[a-z][a-z0-9+.-]*://[^\s»"]+"#, "[dirección]")
    cambiar(#"[\w.+-]+@[\w-]+(\.[\w-]+)+"#, "[correo]")
    // Una ruta puede llevar espacios, así que se quita hasta el siguiente separador claro: mejor tapar de más que de menos.
    cambiar(#"(?<![\w])~?/[^\s/:»",;|()]+(?: [^\s/:»",;|()]+)*/[^\n:»",;|()]*"#, "[ruta]")
    cambiar(#"(?<![\w])~?/[\w.-]+"#, "[ruta]")
    cambiar(#"\b\d{1,3}(\.\d{1,3}){3}(:\d+)?(/\d+)?\b"#, "[dirección]")
    cambiar(#"(?<![\w:])(?=[0-9a-f:]*::|(?:[0-9a-f]+:){4})(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}(?:%\w+)?"#, "[dirección]")
    // Un sitio, pero no un identificador como com.empresa.programa.
    cambiar(#"(?<![\w.-])(?!(?:com|org|net|io|local|homebrew)\.)[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|io|dev|ai|es|edu|gov|co|me|info|cloud|local|lan|do|tv)(?![\w.-])"#, "[dirección]")
    // Como palabra suelta: si no, un usuario «ana» estropearía «semana».
    for x in [equipo, nombre, usuario] where x.count > 1 { cambiar(#"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: x) + #"(?![\p{L}\p{N}])"#, "[usuario]") }
    return r
}
extension ResumenSemanal {
    /// Para compartir: sin los detalles, que llevan rutas y direcciones, y con los títulos limpios.
    func oculto(_ limpiar: (String) -> String = { ocultarDatos($0) }) -> ResumenSemanal {
        var r = self
        r.partes = partes.map { p in var q = p; q.lineas = p.lineas.map { Linea(texto: limpiar($0.texto), valor: $0.valor, detalle: p.titulo == "Internet" ? $0.detalle : "") }
            // Sin el detalle, varias líneas pueden quedar iguales: se cuentan en vez de repetirse.
            var veces: [String: Int] = [:]; for l in q.lineas where l.valor.isEmpty { veces[l.texto, default: 0] += 1 }
            var puestas: Set<String> = []
            q.lineas = q.lineas.compactMap { l in
                guard l.valor.isEmpty, let n = veces[l.texto], n > 1 else { return l }
                return puestas.insert(l.texto).inserted ? Linea(texto: l.texto + " (\(n))") : nil
            }
            return q }
        return r
    }
}

// MARK: - PDF

private func atributos(_ t: CGFloat, _ peso: NSFont.Weight = .regular, _ c: NSColor = .black, antes: CGFloat = 0, valor: Bool = false, ancho: CGFloat = 0) -> [NSAttributedString.Key: Any] {
    let p = NSMutableParagraphStyle()
    p.paragraphSpacingBefore = antes; p.paragraphSpacing = 2; p.lineBreakMode = .byWordWrapping
    if valor { p.tabStops = [NSTextTab(textAlignment: .right, location: ancho)] }
    return [.font: NSFont.systemFont(ofSize: t, weight: peso), .foregroundColor: c, .paragraphStyle: p]
}
/// Texto de verdad, que se puede buscar y copiar, repartido en páginas A4.
func pdfDelResumen(_ r: ResumenSemanal, oculto: Bool) -> Data? {
    let hoja = CGRect(x: 0, y: 0, width: 595, height: 842), margen: CGFloat = 52, ancho = hoja.width - margen * 2, t = NSMutableAttributedString()
    func fecha(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: enEspanol)) }
    let gris = NSColor(white: 0.35, alpha: 1)
    t.append(NSAttributedString(string: "Argos: resumen de la semana\n", attributes: atributos(20, .bold)))
    t.append(NSAttributedString(string: "Del \(fecha(r.desde)) al \(fecha(r.hasta))\n", attributes: atributos(11, .regular, gris)))
    if oculto { t.append(NSAttributedString(string: "Sin nombre de usuario, rutas ni direcciones.\n", attributes: atributos(9, .regular, gris))) }
    t.append(NSAttributedString(string: r.frase + "\n", attributes: atributos(13, .semibold, .black, antes: 10)))
    var titulos: [NSRange] = []
    for p in r.partes {
        titulos.append(NSRange(location: t.length, length: (p.titulo as NSString).length + 1))
        t.append(NSAttributedString(string: p.titulo + "\n", attributes: atributos(13, .bold, .black, antes: 14)))
        if p.lineas.isEmpty { t.append(NSAttributedString(string: p.vacio + "\n", attributes: atributos(10.5, .regular, gris))) }
        for l in p.lineas {
            // Un título largo no cabe junto a su valor: entonces el valor va debajo.
            let cabe = (l.texto + "    " + l.valor as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5)]).width < ancho
            t.append(NSAttributedString(string: l.texto + (l.valor.isEmpty ? "" : cabe ? "\t" + l.valor : "\n" + l.valor) + "\n", attributes: atributos(10.5, .regular, .black, antes: 3, valor: true, ancho: ancho)))
            if !l.detalle.isEmpty { t.append(NSAttributedString(string: String(l.detalle.prefix(300)) + "\n", attributes: atributos(9, .regular, gris))) }
        }
    }
    let d = NSMutableData()
    var caja = hoja
    guard let salida = CGDataConsumer(data: d), let c = CGContext(consumer: salida, mediaBox: &caja, [kCGPDFContextTitle: "Argos: resumen de la semana", kCGPDFContextCreator: "Argos"] as CFDictionary) else { return nil }
    let f = CTFramesetterCreateWithAttributedString(t), dentro = CGRect(x: margen, y: margen + 16, width: ancho, height: hoja.height - margen * 2 - 16)
    var i = 0, pagina = 1
    while i < t.length, pagina <= 60 {
        c.beginPDFPage(nil)
        var m = CTFramesetterCreateFrame(f, CFRange(location: i, length: 0), CGPath(rect: dentro, transform: nil), nil), v = CTFrameGetVisibleStringRange(m)
        // Un título no se queda solo al final de la página.
        if let x = titulos.first(where: { NSMaxRange($0) == i + v.length && $0.location > i }), i + v.length < t.length {
            m = CTFramesetterCreateFrame(f, CFRange(location: i, length: x.location - i), CGPath(rect: dentro, transform: nil), nil); v = CTFrameGetVisibleStringRange(m)
        }
        CTFrameDraw(m, c)
        c.textPosition = CGPoint(x: margen, y: margen - 8)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Hecho en este Mac con Argos. Página \(pagina)", attributes: [.font: NSFont.systemFont(ofSize: 8.5), .foregroundColor: gris])), c)
        c.endPDFPage()
        guard v.length > 0 else { break }
        i += v.length; pagina += 1
    }
    c.closePDF()
    return d as Data
}

// MARK: - Vista

struct VistaResumen: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroRend
    @EstadoLocal private var aviso = ""
    var body: some View {
        let r = m.resumenSemanal
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Bloque("Últimos 7 días") { Button("Exportar PDF…") { exportar(r) } } contenido: {
                    Text(r.frase).font(.title3.weight(.semibold))
                    Text("Solo cuenta lo que Argos vio estando abierto. Se queda en este Mac.").foregroundStyle(.secondary)
                    if !aviso.isEmpty { Text(aviso).foregroundStyle(.secondary) }
                }
                ForEach(r.partes, id: \.titulo) { p in
                    Bloque(p.titulo) { EmptyView() } contenido: {
                        if p.lineas.isEmpty { Text(p.vacio).foregroundStyle(.secondary) }
                        ForEach(Array(p.lineas.enumerated()), id: \.offset) { _, l in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: l.texto)
                                    if !l.detalle.isEmpty { Text(verbatim: l.detalle).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                                }.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                Spacer(minLength: 8)
                                if !l.valor.isEmpty { Text(l.valor).foregroundStyle(.secondary).monospacedDigit().fixedSize() }
                            }
                        }
                    }
                }
            }.padding(18)
        }
    }
    /// La pregunta va en el propio panel de guardar, con ocultar puesto de inicio cada vez.
    private func exportar(_ r: ResumenSemanal) {
        let p = NSSavePanel(), casilla = NSButton(checkboxWithTitle: "Ocultar mi nombre de usuario, las rutas y las direcciones", target: nil, action: nil), caja = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 44))
        casilla.state = .on; casilla.sizeToFit(); casilla.setFrameOrigin(NSPoint(x: 20, y: 12)); caja.addSubview(casilla)
        p.accessoryView = caja; p.allowedContentTypes = [.pdf]; p.nameFieldStringValue = "Argos, semana del \(claveDia(r.hasta)).pdf"; p.message = "Elige dónde guardar el informe. No se envía a ningún sitio."
        guard p.runModal() == .OK, let u = p.url else { return }
        let ocultar = casilla.state == .on
        guard let d = pdfDelResumen(ocultar ? r.oculto() : r, oculto: ocultar) else { aviso = "No se pudo crear el PDF."; return }
        do { try d.write(to: u, options: .atomic); aviso = "Guardado: \(u.lastPathComponent)" } catch { aviso = "No se pudo guardar: \(error.localizedDescription)" }
    }
}
extension Modelo {
    var resumenSemanal: ResumenSemanal { resumirSemana(estado, eventos: eventos, acciones: acciones, rendimiento: rend.foto.avisos, pendientes: recomendaciones) }
}

/// Los lunes desde las 9, o la primera vez que Argos esté abierto después. La primera semana solo se apunta.
func tocaResumen(_ ahora: Date, ultimo: String?) -> (avisar: Bool, clave: String) {
    var c = Calendar(identifier: .iso8601); c.timeZone = .current
    let x = c.dateComponents([.yearForWeekOfYear, .weekOfYear, .weekday, .hour], from: ahora.addingTimeInterval(-9 * 3600)), k = "\(x.yearForWeekOfYear ?? 0)-\(x.weekOfYear ?? 0)"
    return (ultimo != nil && ultimo != k, k)
}
