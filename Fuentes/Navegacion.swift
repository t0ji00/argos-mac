import Foundation

/// Un sitio de la app: la sección y el filtro con que se ve.
struct Lugar: Equatable {
    var seccion: Seccion
    var filtro: String?
    var color: Clase?
}

/// Historial de secciones para el botón Atrás.
struct Recorrido {
    private(set) var actual = Lugar(seccion: .resumen)
    private(set) var anteriores: [Lugar] = []
    var puedeVolver: Bool { !anteriores.isEmpty }
    var enInicio: Bool { actual.seccion == .resumen }

    mutating func ir(_ s: Seccion, filtro: String? = nil, color: Clase? = nil) {
        let nuevo = Lugar(seccion: s, filtro: filtro, color: color)
        guard nuevo != actual else { return }
        if s != actual.seccion {
            anteriores.append(actual)
            if anteriores.count > 50 { anteriores.removeFirst() }
        }
        actual = nuevo
    }

    /// Cambiar el filtro no cuenta como un paso, pero se recuerda al volver.
    mutating func filtrar(_ f: String?) { actual.filtro = f }
    mutating func colorear(_ c: Clase?) { actual.color = c }

    mutating func volver() {
        if let l = anteriores.popLast() { actual = l }
    }
}
