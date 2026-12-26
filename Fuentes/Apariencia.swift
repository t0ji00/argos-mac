import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Tema: String, CaseIterable, Identifiable {
    case automatico = "Automático", claro = "Claro", oscuro = "Oscuro"
    var id: String { rawValue }
    var aspecto: NSAppearance? {
        switch self {
        case .automatico: return nil
        case .claro: return NSAppearance(named: .aqua)
        case .oscuro: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Lee una imagen ya reducida, con su orientación aplicada.
func leerImagen(_ url: URL, lado: Int) -> CGImage? {
    guard let f = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(f, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: lado] as CFDictionary)
}

func guardarImagen(_ i: CGImage, en url: URL) throws {
    let datos = NSMutableData()
    guard let d = CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil) else { throw Fallo("no se pudo convertir") }
    CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(d) else { throw Fallo("no se pudo convertir") }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try (datos as Data).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

@MainActor
final class Apariencia: ObservableObject {
    nonisolated static let ladoMaximo = 2560
    private let guarda: Bool, archivo = Motor.carpeta.appendingPathComponent("fondo.jpg")
    @Published var tema = Tema.automatico { didSet { if guarda { UserDefaults.standard.set(tema.rawValue, forKey: "tema") }; aplicar() } }
    @Published var intensidad = 0.6 { didSet { if guarda { UserDefaults.standard.set(intensidad, forKey: "intensidadFondo") } } }
    nonisolated static let tonosOriginales: [Clase: Int] = [.legitimo: 0x1F6FEB, .conocido: 0xF2B705, .sospechoso: 0xD1242F, .gris: 0x8E8E93]
    @Published var tonos = tonosOriginales {
        didSet { if guarda { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: tonos.map { (String($0.key.rawValue), $0.value) }), forKey: "tonos") } }
    }
    func tono(_ c: Clase) -> Color { Color(hex: tonos[c] ?? 0x8E8E93) }
    @Published var fondo: CGImage?
    @Published var aviso = ""

    /// `demo` no lee ni escribe preferencias: se usa para las capturas.
    init(demo: Bool = false) {
        guarda = !demo
        guard !demo else { return }
        let u = UserDefaults.standard
        tema = u.string(forKey: "tema").flatMap(Tema.init) ?? .automatico
        for (k, v) in u.dictionary(forKey: "tonos") as? [String: Int] ?? [:] {
            if let c = Int(k).flatMap(Clase.init), c != .gris { tonos[c] = v }
        }
        if let n = u.object(forKey: "intensidadFondo") as? Double { intensidad = min(1, max(0.1, n)) }
        if FileManager.default.fileExists(atPath: archivo.path) {
            fondo = leerImagen(archivo, lado: Self.ladoMaximo)
            if fondo == nil { aviso = "No se pudo leer el fondo guardado. Elige otra imagen." }
        }
    }

    func aplicar() { if guarda { NSApp?.appearance = tema.aspecto } }

    func elegir() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.message = "Elige una imagen de fondo. Se guarda una copia; la original no cambia."
        p.prompt = "Usar de fondo"
        guard p.runModal() == .OK, let u = p.url else { return }
        let destino = archivo
        Task {
            let r = await Task.detached { () -> Result<CGImage, Error> in
                Result {
                    guard let i = leerImagen(u, lado: Apariencia.ladoMaximo) else { throw Fallo("el archivo no es una imagen que macOS pueda leer") }
                    try guardarImagen(i, en: destino)
                    return i
                }
            }.value
            switch r {
            case .success(let i): fondo = i; aviso = ""
            case .failure(let e): aviso = "No se pudo usar esa imagen: \(e.localizedDescription)."
            }
        }
    }

    func quitar() {
        do {
            if FileManager.default.fileExists(atPath: archivo.path) { try FileManager.default.removeItem(at: archivo) }
            fondo = nil
            aviso = ""
        } catch { aviso = "No se pudo quitar el fondo: \(error.localizedDescription)" }
    }
}

// MARK: - Piezas

/// La foto, detrás de todo el contenido.
struct Fondo: View {
    @EnvironmentObject var a: Apariencia
    var body: some View {
        if let i = a.fondo {
            GeometryReader { g in
                Image(decorative: i, scale: 1).resizable().scaledToFill()
                    .frame(width: g.size.width, height: g.size.height).clipped().opacity(a.intensidad)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityHidden(true)
        }
    }
}

/// Capa casi opaca del color del tema: mantiene legible el texto sobre cualquier foto.
struct Panel: ViewModifier {
    @EnvironmentObject var a: Apariencia
    @Environment(\.accessibilityReduceTransparency) private var sinTransparencia
    var radio: CGFloat = 12
    func body(content: Content) -> some View {
        let forma = RoundedRectangle(cornerRadius: radio, style: .continuous)
        content
            .background(forma.fill(Color(nsColor: .controlBackgroundColor).opacity(a.fondo == nil || sinTransparencia ? 1 : 0.94)))
            .overlay(forma.strokeBorder(Color.primary.opacity(0.1)))
            .clipShape(forma)
    }
}

/// Con foto, las tablas van dentro de un panel con margen.
struct MarcoTabla: ViewModifier {
    @EnvironmentObject var a: Apariencia
    func body(content: Content) -> some View {
        if a.fondo == nil { content } else { content.scrollContentBackground(.hidden).modifier(Panel()).padding(14) }
    }
}

struct BotonAjustes<L: View>: View {
    @ViewBuilder var etiqueta: L
    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink { etiqueta }
        } else {
            Button { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) } label: { etiqueta }
        }
    }
}

struct VistaAjustes: View {
    @EnvironmentObject var a: Apariencia
    @EnvironmentObject var m: Modelo
    var body: some View {
        TabView {
            AjustesApariencia().tabItem { Label("Apariencia", systemImage: "paintpalette") }
            AjustesProteccion().tabItem { Label("Protección", systemImage: "shield.lefthalf.filled") }
            AjustesNotificaciones(c: m.avisador, tel: m.avisador.iphone).tabItem { Label("Avisos", systemImage: "bell") }
            AjustesBarraVista(c: m.barra).tabItem { Label("Barra de menús", systemImage: "menubar.rectangle") }
            AjustesRendimiento(c: m.rend).tabItem { Label("Rendimiento", systemImage: "speedometer") }
            AjustesMarcas().tabItem { Label("Marcas", systemImage: "tag") }
            VistaPermisos(tel: m.avisador.iphone).tabItem { Label("Permisos", systemImage: "hand.raised") }
        }
        .frame(width: 560, height: 640)
        .environment(\.tonos, a.tonos)
    }
}

/// Lo que la persona ha marcado, con opción de quitarlo.
struct AjustesMarcas: View {
    @EnvironmentObject var m: Modelo
    var body: some View {
        let x = m.marcas.sorted { ($0.value.nombre, $0.key) < ($1.value.nombre, $1.key) }
        VStack(alignment: .leading, spacing: 0) {
            Text("Marcar solo cambia el color y los avisos: no bloquea ni cierra nada. Si la firma de un programa cambia, las marcas de legítimo y conocido dejan de aplicarse.")
                .foregroundStyle(.secondary).padding(16)
            if x.isEmpty {
                Text("Todavía no has marcado nada. Usa el menú de cada fila en cualquier sección.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
            } else {
                List(x, id: \.key) { k, marca in
                    HStack(spacing: 10) {
                        Punto(clase: marca.clase)
                        Celda(texto: marca.nombre, sub: "\(marca.clase.texto), \(tipo(k)), \(fechaCorta(marca.fecha))")
                        Spacer()
                        Button("Quitar") { m.quitarMarca(k) }.accessibilityLabel("Quitar la marca de \(marca.nombre)")
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
    private func tipo(_ k: String) -> String {
        ["programa": "programa", "puerto": "puerto", "conexion": "conexión", "inicio": "inicio automático", "extension": "extensión", "cookie": "cookie"][
            k.split(separator: "|").first.map(String.init) ?? ""] ?? ""
    }
}

struct AjustesApariencia: View {
    @EnvironmentObject var a: Apariencia
    @EnvironmentObject var m: Modelo
    var body: some View {
        Form {
            Section("Apariencia") {
                Picker("Tema", selection: $a.tema) { ForEach(Tema.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            }
            Section {
                ForEach(Clase.marcables) { c in
                    ColorPicker(selection: Binding(get: { a.tono(c) }, set: { a.tonos[c] = $0.hex }), supportsOpacity: false) {
                        HStack(spacing: 8) { Punto(clase: c); Celda(texto: c.texto, sub: c.explicacion) }
                    }
                }
                Button("Restaurar los colores originales") { a.tonos = Apariencia.tonosOriginales }.disabled(a.tonos == Apariencia.tonosOriginales)
            } header: { Text("Colores") }
            Section {
                if let i = a.fondo {
                    Image(decorative: i, scale: 1).resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Fondo actual")
                    Slider(value: $a.intensidad, in: 0.1...1) { Text("Intensidad") } minimumValueLabel: { Text("Suave") } maximumValueLabel: { Text("Fuerte") }
                }
                HStack {
                    Button(a.fondo == nil ? "Elegir imagen…" : "Cambiar imagen…") { a.elegir() }
                    if a.fondo != nil || !a.aviso.isEmpty { Button("Quitar fondo") { a.quitar() } }
                }
                if !a.aviso.isEmpty { Text(a.aviso).foregroundStyle(.red) }
            } header: { Text("Fondo de pantalla") } footer: {
                Text("Se guarda una copia reducida en este Mac. La imagen original no cambia.").foregroundStyle(.secondary)
            }
            Section("General") { ConmutadorArranque() }
            AjustesSegundoPlano(s: .real)
        }
        .formStyle(.grouped)
    }
}

struct ConmutadorArranque: View {
    @EnvironmentObject var m: Modelo
    var body: some View {
        Toggle("Abrir al iniciar sesión", isOn: Binding(get: { m.arranque }, set: { m.ponerArranque($0) }))
        Text("Arranca sin abrir la ventana: solo el escudo.").font(.caption).foregroundStyle(.secondary)
        if !m.mensaje.isEmpty { Text(m.mensaje).foregroundStyle(.orange) }
    }
}
