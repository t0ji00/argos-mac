import Foundation

/// De más a menos grave: al combinar un programa con su puerto o destino gana el valor más bajo.
enum Clase: Int, Codable, CaseIterable, Comparable, Identifiable {
    case sospechoso = 0, conocido, gris, legitimo
    var id: Int { rawValue }
    static func < (a: Clase, b: Clase) -> Bool { a.rawValue < b.rawValue }
    static let marcables: [Clase] = [.legitimo, .conocido, .sospechoso]
    static let enOrden: [Clase] = [.legitimo, .conocido, .sospechoso, .gris]
    var texto: String { ["Sospechoso", "Conocido", "Sin clasificar", "Legítimo"][rawValue] }
    var icono: String { ["exclamationmark", "eye", "questionmark", "checkmark"][rawValue] }
    var explicacion: String {
        ["Tiene una señal de alerta. Conviene revisarlo.", "Se sabe qué es, pero conviene tenerlo presente.",
         "Falta información para decidir.", "Firma verificada y sin señales de alerta."][rawValue]
    }
}

/// Color de un elemento y su motivo. `marcado`: lo eligió la persona para este elemento.
struct Veredicto: Equatable {
    var clase = Clase.gris, motivo = "Aún no se ha comprobado.", marcado = false
}

/// Color elegido por la persona. Guarda las firmas de ese momento para no fiarse de un programa que cambió después.
struct Marca: Codable, Equatable {
    var clase: Clase, nombre: String
    var firmas: [String]?  // nil: extensiones y cookies, que no tienen firma
    var fecha = Date()

    /// Una marca de sospechoso no caduca: un cambio de firma no debe quitar una alerta.
    func aplica(_ f: Firma?) -> Bool {
        guard clase != .sospechoso, let firmas else { return true }
        return f.map { firmas.contains($0.sello) } ?? false
    }
}

struct MarcaRota: Equatable { let clave: String, nombre: String, firma: Firma }

extension Firma {
    var sello: String { tipo.rawValue + "|" + autor }
    /// Falso si aún no se sabe o no se pudo leer: eso no demuestra que la firma cambiara.
    var concluyente: Bool { ![.pendiente, .desconocida, .noExiste].contains(tipo) }
    var sinIdentidad: Bool { [.local, .sinFirma, .invalida, .noExiste].contains(tipo) }
}

protocol Clasificable: Identifiable {
    var v: Veredicto { get set }
    var claveMarca: String { get }  // identidad estable, para guardar la marca
    var nombreMarca: String { get }
    var firmaMarca: Firma? { get }
}
extension Clasificable { var ordenColor: Int { v.clase.rawValue } }

func claveDePrograma(_ ruta: String, _ nombre: String) -> String { "programa|" + identidad(ruta, nombre) }

extension Proceso: Clasificable {
    var claveMarca: String { zombi ? "terminado|\(pid)" : claveDePrograma(ruta, nombre) }
    var nombreMarca: String { nombre }
    var firmaMarca: Firma? { firma }
}
extension Puerto: Clasificable {
    var claveMarca: String { "puerto|\(identidad(ruta, programa))|\(proto)|\(puerto)" }
    var nombreMarca: String { "\(programa), puerto \(puerto)" }
    var firmaMarca: Firma? { firma }
}
extension Conexion: Clasificable {
    var claveMarca: String { "conexion|\(identidad(ruta, programa))|\(ip)|\(puerto)" }
    var nombreMarca: String { "\(programa) con \(destino):\(puerto)" }
    var firmaMarca: Firma? { firma }
}
extension ItemInicio: Clasificable {
    var claveMarca: String { "inicio|" + id }  // incluye la orden: si cambia, la marca no vale
    var nombreMarca: String { etiqueta }
    var firmaMarca: Firma? { firma }
}
extension Extension_: Clasificable {
    var claveMarca: String { "extension|" + id }
    var nombreMarca: String { nombre }
    var firmaMarca: Firma? { nil }
}
extension Cookie: Clasificable {
    var claveMarca: String { "cookie|\(sitio)|\(nombre)" }
    var nombreMarca: String { "\(nombre) de \(sitio)" }
    var firmaMarca: Firma? { nil }
}

/// Color automático de un programa. Lo usan igual procesos, puertos, conexiones e inicio automático.
func clasificarPrograma(_ ruta: String, _ f: Firma) -> Veredicto {
    if ruta.isEmpty { return Veredicto(clase: .gris, motivo: "macOS no deja ver qué programa es.") }
    if f.tipo == .invalida { return Veredicto(clase: .sospechoso, motivo: "Su firma no es válida: pudo cambiar después de firmarse.") }
    if f.sinIdentidad, enCarpetaRara(ruta) {
        return Veredicto(clase: .sospechoso, motivo: "Está en una carpeta poco habitual y no tiene un desarrollador verificado.")
    }
    if let r = controlRemoto(ruta) { return Veredicto(clase: .conocido, motivo: "\(r.nombre) permite controlar el Mac a distancia.") }
    switch f.tipo {
    case .apple: return Veredicto(clase: .legitimo, motivo: "Es de Apple y no tiene señales de alerta.")
    case .desarrollador: return Veredicto(clase: .legitimo, motivo: "Tiene un desarrollador verificado y ninguna señal de alerta.")
    case .local where f.autor == firmadoPorTi: return Veredicto(clase: .conocido, motivo: "Firmado por ti. Dice que es tuyo y que no ha cambiado, no que sea seguro.")
    case .local: return Veredicto(clase: .conocido, motivo: "Está firmado sin identidad de desarrollador. Es habitual en programas compilados en este Mac.")
    case .sinFirma: return Veredicto(clase: .conocido, motivo: "No tiene firma, así que no se sabe quién lo hizo.")
    case .noExiste: return Veredicto(clase: .conocido, motivo: "Sigue en memoria, pero su archivo ya no está en el disco. Es normal tras actualizar o borrar una app; al reiniciarla se resuelve.")
    case .pendiente: return Veredicto(clase: .gris, motivo: "Se está comprobando su firma.")
    case .desconocida: return Veredicto(clase: .gris, motivo: f == firmaProtegida ? "Está en Documentos u otra carpeta que macOS protege. No se abre, para no pedirte permiso." : "No se pudo comprobar su firma.")
    case .invalida: return Veredicto(clase: .sospechoso, motivo: "Su firma no es válida.")
    }
}

/// Señal propia del puerto o del destino, si la hay.
func señalPropia(_ p: Puerto) -> Veredicto? {
    guard p.expuesto, p.proto == "TCP", puertosDelicados.contains(p.puerto) else { return nil }
    return Veredicto(clase: .conocido, motivo: "Es un puerto delicado y está abierto a la red.")
}
func señalPropia(_ c: Conexion) -> Veredicto? {
    guard c.alcance == .internet else { return nil }
    if c.entrante { return Veredicto(clase: .sospechoso, motivo: "Alguien se conecta a este Mac desde internet, algo raro en una red doméstica.") }
    return destinosRaros[c.puerto].map { Veredicto(clase: .conocido, motivo: "Ese puerto se asocia a \($0).") }
}

private func automatico(_ i: ItemInicio) -> Veredicto {
    if i.programa.isEmpty, !i.interprete { return Veredicto(clase: .gris, motivo: "No se pudo saber qué ejecuta.") }
    var v = i.programa.isEmpty ? Veredicto(clase: .conocido, motivo: "") : clasificarPrograma(i.programa, i.firma)
    if i.firma.tipo == .noExiste, v.clase == .conocido { v.motivo = "Apunta a un programa que ya no existe. Suele ser un resto de algo desinstalado." }
    if i.interprete, v.clase >= .conocido { v = Veredicto(clase: .conocido, motivo: "Ejecuta un script u orden al iniciar. Mira si lo reconoces.") }
    return v
}
private func automatico(_ x: Extension_) -> Veredicto {
    x.todosLosSitios ? Veredicto(clase: .conocido, motivo: "Puede leer y cambiar todos los sitios que visitas.")
        : Veredicto(clase: .gris, motivo: "Tiene acceso limitado, pero la app no puede comprobar quién la hizo.")
}
private func automatico(_ c: Cookie) -> Veredicto {
    c.rastreo ? Veredicto(clase: .conocido, motivo: "Es de un rastreador publicitario o de análisis conocido.")
        : Veredicto(clase: .gris, motivo: "No es de un rastreador conocido; no hay más datos para decidir.")
}

/// Pone color a todo. Devuelve las marcas que ya no valen porque la firma cambió.
func pintar(_ e: inout Estado, _ marcas: [String: Marca]) -> [MarcaRota] {
    var rotas: [String: MarcaRota] = [:], identidades: [String: String] = [:]
    func conMarca(_ clave: String, _ firma: Firma?, _ v: Veredicto) -> Veredicto {
        guard let m = marcas[clave] else { return v }
        if m.aplica(firma) { return Veredicto(clase: m.clase, motivo: "Lo marcaste tú. En automático sería «\(v.clase.texto)»: \(v.motivo)", marcado: true) }
        if let firma, firma.concluyente { rotas[clave] = MarcaRota(clave: clave, nombre: m.nombre, firma: firma) }
        return v
    }
    func programa(_ ruta: String, _ nombre: String, _ f: Firma) -> Veredicto {
        let k = ruta + "|" + nombre, id = identidades[k] ?? claveDePrograma(ruta, nombre)
        identidades[k] = id
        return conMarca(id, f, clasificarPrograma(ruta, f))
    }
    /// El más grave entre el programa y la señal propia; la marca propia manda sobre los dos.
    func combinar<T: Clasificable>(_ x: T, _ p: Veredicto, _ propia: Veredicto?) -> Veredicto {
        var r = p
        if p.marcado { r = Veredicto(clase: p.clase, motivo: "Por tu marca en el programa.") }
        if let propia, propia.clase <= p.clase { r = propia }
        return conMarca(x.claveMarca, x.firmaMarca, r)
    }
    /// Lo declarado en un inventario pasa a «Conocido». Nunca tapa una alerta ni una marca de la persona.
    func declarado(_ v: Veredicto, _ que: String?) -> Veredicto { que == nil || v.marcado || v.clase == .sospechoso ? v : Veredicto(clase: .conocido, motivo: "Declarado en tu inventario de \(que!).") }
    for i in e.procesos.indices {
        let p = e.procesos[i]
        e.procesos[i].v = p.zombi ? Veredicto(clase: .gris, motivo: p.explicacionTerminado) : declarado(programa(p.ruta, p.nombre, p.firma), e.inventario.reconocidos[p.pid].map { "\($0.proyecto): \($0.nombre)" })
    }
    for i in e.puertos.indices { let p = e.puertos[i]; e.puertos[i].v = combinar(p, programa(p.ruta, p.programa, p.firma), señalPropia(p)) }
    for i in e.conexiones.indices { let c = e.conexiones[i]; e.conexiones[i].v = combinar(c, programa(c.ruta, c.programa, c.firma), señalPropia(c)) }
    for i in e.inicio.indices { let x = e.inicio[i]; e.inicio[i].v = declarado(conMarca(x.claveMarca, x.firma, automatico(x)), e.inventario.inicios[x.id]) }
    for i in e.extensiones.indices { let x = e.extensiones[i]; e.extensiones[i].v = conMarca(x.claveMarca, nil, automatico(x)) }
    for i in e.cookies.indices { let c = e.cookies[i]; e.cookies[i].v = conMarca(c.claveMarca, nil, automatico(c)) }
    return rotas.values.sorted { $0.clave < $1.clave }
}

/// Colores y asuntos por revisar, siempre juntos para que no se contradigan.
func recalcular(_ e: inout Estado, _ marcas: [String: Marca]) -> [MarcaRota] {
    let rotas = pintar(&e, marcas)
    e.agentes = armarAgentes(e)
    e.hallazgos = analizar(e, marcas)
    return rotas
}

/// Los procesos terminados van en gris, pero no son «sin clasificar»: no se cuentan.
func contar<T: Clasificable>(_ x: [T]) -> [Clase: Int] { Dictionary(grouping: x.filter { ($0 as? Proceso)?.zombi != true }, by: \.v.clase).mapValues(\.count) }

/// Las marcas nuevas para lo elegido. Se salta lo que aún se está comprobando: no habría firma que recordar.
func crearMarcas<T: Clasificable>(_ items: [T], _ clase: Clase?, _ e: Estado) -> [String: Marca?] {
    var r: [String: Marca?] = [:]
    for x in items {
        if (x as? Proceso)?.zombi == true { continue }
        guard let clase else { r[x.claveMarca] = .some(nil); continue }
        if x.firmaMarca?.tipo == .pendiente, clase != .sospechoso { continue }
        var sellos = x.firmaMarca.map { [$0.sello] }
        if x is Proceso {  // una app puede tener varios procesos, cada uno con su firma
            sellos = Set(e.procesos.filter { $0.claveMarca == x.claveMarca && $0.firma.tipo != .pendiente }.map(\.firma.sello)).sorted()
        }
        r[x.claveMarca] = Marca(clase: clase, nombre: x.nombreMarca, firmas: sellos)
    }
    return r
}
