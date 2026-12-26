import CryptoKit
import Foundation

// Motor propio para una parte del lenguaje YARA. Una regla que no se entiende entera se descarta y se cuenta: nunca se interpreta a medias.

// MARK: - Piezas

indirect enum Pieza: Equatable {
    case byte(UInt8, UInt8)  // valor y máscara
    case salto(Int, Int)
    case opciones([[Pieza]])
}

struct Patron {
    var piezas: [Pieza]
    var palabra = false, ancho = false
    /// Valores y máscaras cuando no hay saltos variables ni opciones: el caso de casi todos los textos.
    private(set) var valores: [UInt8] = [], mascaras: [UInt8] = []
    init(_ p: [Pieza], palabra: Bool = false, ancho: Bool = false) {
        piezas = p; self.palabra = palabra; self.ancho = ancho
        var v: [UInt8] = [], m: [UInt8] = []
        for x in p {
            switch x {
            case .byte(let a, let b): v.append(a & b); m.append(b)
            case .salto(let a, let b) where a == b: v += [UInt8](repeating: 0, count: a); m += [UInt8](repeating: 0, count: a)
            default: return
            }
        }
        valores = v; mascaras = m
    }

    /// ¿Empieza este patrón en `i`?
    func casa(_ d: UnsafeBufferPointer<UInt8>, _ n: Int, _ i: Int) -> Bool {
        if !valores.isEmpty {
            guard i >= 0, i + valores.count <= n else { return false }
            for k in 0..<valores.count where d[i + k] & mascaras[k] != valores[k] { return false }
            return !palabra || suelta(d, n, i, i + valores.count)
        }
        return !fines(d, n, piezas, [i]).isEmpty
    }

    private func suelta(_ d: UnsafeBufferPointer<UInt8>, _ n: Int, _ a: Int, _ b: Int) -> Bool {
        func letra(_ c: UInt8) -> Bool { (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) }
        if ancho { return !(a >= 2 && d[a - 1] == 0 && letra(d[a - 2])) && !(b + 1 < n && d[b + 1] == 0 && letra(d[b])) }
        return !(a >= 1 && letra(d[a - 1])) && !(b < n && letra(d[b]))
    }

    private func fines(_ d: UnsafeBufferPointer<UInt8>, _ n: Int, _ p: [Pieza], _ desde: [Int]) -> [Int] {
        var pos = desde
        for x in p {
            switch x {
            case .byte(let v, let m): pos = pos.compactMap { $0 >= 0 && $0 < n && d[$0] & m == v & m ? $0 + 1 : nil }
            case .salto(let a, let b): pos = Array(Set(pos.flatMap { q in (a...b).lazy.map { q + $0 }.filter { $0 <= n } }))
            case .opciones(let o): pos = Array(Set(o.flatMap { fines(d, n, $0, pos) }))
            }
            if pos.isEmpty { return [] }
        }
        return pos
    }

    /// Los bytes que están a distancia fija del principio.
    private func region() -> ([UInt8], [UInt8]) {
        var v = valores, m = mascaras
        if v.isEmpty {
            bucle: for x in piezas {
                switch x {
                case .byte(let a, let b): v.append(a & b); m.append(b)
                case .salto(let a, let b):
                    v += [UInt8](repeating: 0, count: a); m += [UInt8](repeating: 0, count: a)
                    if a != b { break bucle }
                case .opciones(let o):
                    guard let l = o.first.flatMap(largoFijo), o.allSatisfy({ largoFijo($0) == l }) else { break bucle }
                    v += [UInt8](repeating: 0, count: l); m += [UInt8](repeating: 0, count: l)
                }
            }
        }
        return (v, m)
    }

    /// Para patrones sin cuatro bytes seguidos que buscar: dos bytes separados tres posiciones, como en las instrucciones ARM, o los dos primeros.
    /// Devuelve la separación, la posición y las parejas posibles.
    func pareja() -> (separacion: Int, offset: Int, pares: [Int]) {
        let (v, m) = region()
        func deja(_ i: Int) -> [Int] { (0...255).filter { i >= v.count || UInt8($0) & m[i] == v[i] } }
        if v.count >= 4 {
            let i = (0...(v.count - 4)).min { a, b in m[a].nonzeroBitCount + m[a + 3].nonzeroBitCount > m[b].nonzeroBitCount + m[b + 3].nonzeroBitCount }!
            if m[i].nonzeroBitCount + m[i + 3].nonzeroBitCount >= 8 { return (3, i, deja(i).flatMap { x in deja(i + 3).map { x << 8 | $0 } }) }
        }
        // Empieza por opciones de distinto largo: valen los primeros bytes de cualquiera de ellas.
        if v.isEmpty, case .opciones(let o)? = piezas.first {
            return (1, 0, Array(Set(o.flatMap { rama -> [Int] in let x = Patron(rama).pareja(); return x.separacion == 1 ? x.pares : (0..<65536).filter { $0 >> 8 & Int(Patron(rama).primero.1) == Int(Patron(rama).primero.0) } })))
        }
        return (1, 0, deja(0).flatMap { x in deja(1).map { x << 8 | $0 } })
    }
    private var primero: (UInt8, UInt8) { if case .byte(let a, let b)? = piezas.first { return (a & b, b) }; return (0, 0) }

    /// Cuatro bytes poco comunes y a distancia fija del principio, con todas sus variantes. nil: no los tiene.
    func ancla() -> (offset: Int, variantes: [UInt32])? {
        var (v, m) = region()
        while v.count < 4 { v.append(0); m.append(0) }  // el búfer lleva ceros de sobra al final
        var mejor: (Int, Int)?
        for i in 0...(v.count - 4) {
            var variantes = 1, nota = 0
            for k in i..<(i + 4) {
                variantes *= 1 << (8 - m[k].nonzeroBitCount)
                if m[k] == 0xFF, ![0, 0xFF, 0x20, 0x90, 0xCC].contains(v[k]) { nota += 8 }
            }
            nota += Set(v[i..<(i + 4)]).count * 2
            guard variantes <= 4096 else { continue }
            let total = nota - variantes.trailingZeroBitCount * 3
            if mejor == nil || total > mejor!.1 { mejor = (i, total) }
        }
        guard let (i, _) = mejor else { return nil }
        var r: [UInt32] = [0]
        for k in 0..<4 {
            let libres = (0..<8).filter { m[i + k] & (1 << UInt8($0)) == 0 }
            let bytes = (0..<(1 << libres.count)).map { c in libres.enumerated().reduce(v[i + k]) { c >> $1.offset & 1 == 1 ? $0 | 1 << UInt8($1.element) : $0 } }
            r = r.flatMap { x in bytes.map { x | UInt32($0) << UInt32(8 * k) } }
        }
        return (i, r)
    }
}

private func largoFijo(_ p: [Pieza]) -> Int? {
    var t = 0
    for x in p {
        switch x {
        case .byte: t += 1
        case .salto(let a, let b): if a != b { return nil }; t += a
        case .opciones(let o): guard let l = o.first.flatMap(largoFijo), o.allSatisfy({ largoFijo($0) == l }) else { return nil }; t += l
        }
    }
    return t
}

indirect enum Numero {
    case n(Int), tam, cuenta(Int), entero(bytes: Int, signo: Bool, grande: Bool, Numero), mas(Numero, Numero), menos(Numero, Numero)
}
enum Cuantos { case todos, ninguno, alMenos(Int) }
indirect enum Condicion {
    case y(Condicion, Condicion), o(Condicion, Condicion), no(Condicion), fijo(Bool), regla(Int)
    case hay(Int), en(Int, Numero), entre(Int, Numero, Numero), de(Cuantos, [Int]), compara(Numero, String, Numero), huella(sha256: Bool, String)
}

struct Regla {
    let nombre: String, fuente: String, privada: Bool
    let textos: Range<Int>  // dentro de los textos del juego
    let condicion: Condicion
}

// MARK: - Lectura

/// Lo leído de un archivo de reglas, antes de prepararlo para buscar.
struct JuegoLeido {
    var reglas: [Regla] = [], textos: [[Patron]] = [], descartadas: [(nombre: String, motivo: String)] = []
}

private struct NoEntendida: Error { let motivo: String }

/// Lanza `Fallo` si el archivo está dañado y no se puede separar en reglas.
func leerReglas(_ datos: Data, fuente: String) throws -> JuegoLeido {
    var l = Lector(datos)
    return try l.archivo(fuente)
}

private enum Ficha: Equatable { case id(String), texto([UInt8]), num(Int), dolar(String), almohadilla(String), signo(String) }

private struct Lector {
    let b: [UInt8]
    var i = 0
    init(_ d: Data) { b = [UInt8](d) }

    func c(_ k: Int = 0) -> UInt8 { i + k < b.count ? b[i + k] : 0 }
    static func esId(_ x: UInt8) -> Bool { (48...57).contains(x) || (65...90).contains(x) || (97...122).contains(x) || x == 95 }

    mutating func espacios() throws {
        while i < b.count {
            if [32, 9, 10, 13].contains(b[i]) { i += 1 }
            else if c() == 47, c(1) == 47 { while i < b.count, b[i] != 10 { i += 1 } }
            else if c() == 47, c(1) == 42 {
                i += 2
                while !(c() == 42 && c(1) == 47) { if i >= b.count { throw Fallo("comentario sin cerrar") }; i += 1 }
                i += 2
            } else { return }
        }
    }
    mutating func palabra() throws -> String {
        try espacios()
        let a = i
        while Self.esId(c()) { i += 1 }
        return String(decoding: b[a..<i], as: UTF8.self)
    }
    mutating func exigir(_ x: Character) throws {
        try espacios()
        guard c() == x.asciiValue! else { throw Fallo("se esperaba «\(x)» en el byte \(i)") }
        i += 1
    }
    mutating func texto() throws -> [UInt8] {
        try exigir("\"")
        var r: [UInt8] = []
        while true {
            guard i < b.count, b[i] != 10 else { throw Fallo("texto sin cerrar") }
            let x = b[i]; i += 1
            if x == 34 { return r }
            guard x == 92 else { r.append(x); continue }
            let e = c(); i += 1
            switch e {
            case 34, 92: r.append(e)
            case 116: r.append(9)
            case 110: r.append(10)
            case 114: r.append(13)
            case 120:
                guard let v = UInt8(String(decoding: b[min(i, b.count)..<min(i + 2, b.count)], as: UTF8.self), radix: 16) else { throw Fallo("texto con un código no válido") }
                r.append(v); i += 2
            default: throw Fallo("texto con un código no válido")
            }
        }
    }
    mutating func saltarRegex() throws {
        i += 1
        while c() != 47 { if i >= b.count || c() == 10 { throw Fallo("expresión sin cerrar") }; i += c() == 92 ? 2 : 1 }
        i += 1
        while Self.esId(c()) { i += 1 }
    }

    // MARK: Archivo

    mutating func archivo(_ fuente: String) throws -> JuegoLeido {
        var j = JuegoLeido(), indices: [String: Int] = [:], hayGlobal = false
        while true {
            try espacios()
            if i >= b.count { break }
            var p = try palabra(), privada = false
            if p == "import" || p == "include" { _ = try texto(); continue }
            while p == "private" || p == "global" { if p == "private" { privada = true } else { hayGlobal = true }; p = try palabra() }
            guard p == "rule" else { throw Fallo("no es un archivo de reglas (byte \(i))") }
            let nombre = try palabra()
            guard !nombre.isEmpty else { throw Fallo("regla sin nombre") }
            try espacios()
            if c() == 58 { i += 1; while c() != 123 { if i >= b.count { throw Fallo("regla sin abrir") }; i += 1 } }
            try exigir("{")
            do {
                let (textos, nombres, fichas, motivo) = try cuerpo()
                if let motivo { throw NoEntendida(motivo: motivo) }
                let base = j.textos.count
                var a = Analizador(f: fichas, nombres: nombres, base: base, reglas: indices)
                let cond = try a.todo()
                j.textos += textos
                indices[nombre] = j.reglas.count
                j.reglas.append(Regla(nombre: nombre, fuente: fuente, privada: privada, textos: base..<(base + textos.count), condicion: cond))
            } catch let e as NoEntendida { j.descartadas.append((nombre, e.motivo)) }
        }
        // Una regla global condiciona a todas las demás del archivo.
        if hayGlobal { return JuegoLeido(descartadas: j.descartadas + j.reglas.map { ($0.nombre, "el archivo usa reglas globales") }) }
        return j
    }

    /// Devuelve siempre después de la llave de cierre, para que una regla descartada no estropee las siguientes.
    mutating func cuerpo() throws -> ([[Patron]], [String], [Ficha], String?) {
        var textos: [[Patron]] = [], nombres: [String] = [], motivo: String?
        while true {
            let p = try palabra()
            try espacios()
            if p == "condition" { try exigir(":"); break }
            if p == "strings" {
                try exigir(":")
                try espacios()
                while c() == 36 {
                    i += 1
                    nombres.append(try palabra())
                    try exigir("=")
                    try espacios()
                    do { textos.append(try patron()) } catch let e as NoEntendida { motivo = motivo ?? e.motivo; textos.append([]) }
                    try espacios()
                }
                continue
            }
            if p == "meta" { try exigir(":"); continue }
            // clave = valor, de «meta».
            guard !p.isEmpty else { throw Fallo("regla con una parte que no se reconoce (byte \(i))") }
            try exigir("=")
            try espacios()
            if c() == 34 { _ = try texto() } else { if c() == 45 { i += 1 }; _ = try palabra() }
        }
        var f: [Ficha] = []
        while true {
            try espacios()
            guard i < b.count else { throw Fallo("regla sin cerrar") }
            let x = c()
            if x == 125 { i += 1; break }
            if x == 34 { f.append(.texto(try texto())) }
            else if x == 36 || x == 35 {
                i += 1
                var n = try nombreCorto()
                if x == 36, c() == 42 { n += "*"; i += 1 }
                f.append(x == 36 ? .dolar(n) : .almohadilla(n))
            } else if (48...57).contains(x) {
                let a = i
                while Self.esId(c()) { i += 1 }
                if let v = Self.numero(String(decoding: b[a..<i], as: UTF8.self)) { f.append(.num(v)) } else { motivo = motivo ?? "número no reconocido"; f.append(.num(0)) }
            } else if Self.esId(x) {
                let a = i
                while Self.esId(c()) || (c() == 46 && c(1) != 46) { i += 1 }
                let n = String(decoding: b[a..<i], as: UTF8.self)
                f.append(.id(n))
                if n == "matches" { try espacios(); if c() == 47 { try saltarRegex() }; motivo = motivo ?? "expresiones regulares" }
            } else {
                let dos = String(decoding: b[i..<min(i + 2, b.count)], as: UTF8.self)
                if ["==", "!=", "<=", ">=", ".."].contains(dos) { f.append(.signo(dos)); i += 2 } else { f.append(.signo(String(UnicodeScalar(x)))); i += 1 }
            }
        }
        return (textos, nombres, f, motivo)
    }
    private mutating func nombreCorto() throws -> String {
        let a = i
        while Self.esId(c()) { i += 1 }
        return String(decoding: b[a..<i], as: UTF8.self)
    }
    static func numero(_ s: String) -> Int? {
        if s.hasPrefix("0x") { return UInt64(s.dropFirst(2), radix: 16).flatMap { Int(exactly: $0) } }
        for (u, k) in [("KB", 1024), ("MB", 1024 * 1024)] where s.hasSuffix(u) { return Int(s.dropLast(2)).flatMap { let r = $0.multipliedReportingOverflow(by: k); return r.overflow ? nil : r.partialValue } }
        return Int(s)
    }

    // MARK: Textos

    mutating func patron() throws -> [Patron] {
        let x = c()
        var bytes: [UInt8]?, hexa: [Pieza]?, motivo: String?
        if x == 34 { bytes = try texto() }
        else if x == 123 {
            i += 1
            do { hexa = try hex(cierre: 125) } catch let e as NoEntendida {
                motivo = e.motivo
                while c() != 125 { if i >= b.count { throw Fallo("bytes sin cerrar") }; i += 1 }
                i += 1
            }
        } else if x == 47 { try saltarRegex(); motivo = "expresiones regulares" }
        else { throw Fallo("texto que no se reconoce (byte \(i))") }
        var mods: Set<String> = []
        while true {
            let antes = i
            let p = try palabra()
            try espacios()
            if p.isEmpty || (p == "condition" && c() == 58) { i = antes; break }
            mods.insert(p)
            if c() == 40 { while c() != 41 { if i >= b.count { throw Fallo("modificador sin cerrar") }; i += 1 }; i += 1 }
        }
        if let raro = mods.subtracting(["ascii", "wide", "nocase", "fullword", "private"]).sorted().first { throw NoEntendida(motivo: motivo ?? "modificador «\(raro)»") }
        if let motivo { throw NoEntendida(motivo: motivo) }
        if let hexa {
            guard mods.subtracting(["private"]).isEmpty else { throw NoEntendida(motivo: "bytes con modificadores") }
            return [Patron(hexa)]
        }
        guard let bytes, !bytes.isEmpty else { throw NoEntendida(motivo: "texto vacío") }
        func p(_ ancho: Bool) -> Patron {
            Patron(bytes.flatMap { x -> [Pieza] in
                let letra = (65...90).contains(x) || (97...122).contains(x)
                let u = Pieza.byte(mods.contains("nocase") && letra ? x & 0xDF : x, mods.contains("nocase") && letra ? 0xDF : 0xFF)
                return ancho ? [u, .byte(0, 0xFF)] : [u]
            }, palabra: mods.contains("fullword"), ancho: ancho)
        }
        return (mods.contains("wide") ? [p(true)] : []) + (!mods.contains("wide") || mods.contains("ascii") ? [p(false)] : [])
    }

    mutating func hex(cierre: UInt8) throws -> [Pieza] {
        var ramas: [[Pieza]] = [[]]
        func medio(_ x: UInt8) -> (UInt8, UInt8)? {
            switch x {
            case 48...57: return (x - 48, 0xF)
            case 65...70: return (x - 55, 0xF)
            case 97...102: return (x - 87, 0xF)
            case 63: return (0, 0)
            default: return nil
            }
        }
        while true {
            try espacios()
            guard i < b.count else { throw Fallo("bytes sin cerrar") }
            let x = c()
            if x == cierre {
                i += 1
                guard ramas.allSatisfy({ !$0.isEmpty }) else { throw NoEntendida(motivo: "bytes vacíos") }
                if cierre == 125 {
                    if case .salto? = ramas[0].first { throw NoEntendida(motivo: "bytes que empiezan por un salto") }
                    if case .salto? = ramas[0].last { throw NoEntendida(motivo: "bytes que acaban en un salto") }
                    return ramas[0]
                }
                return [.opciones(ramas)]
            }
            if x == 124, cierre == 41 { i += 1; ramas.append([]); continue }
            if x == 40 { i += 1; ramas[ramas.count - 1] += try hex(cierre: 41); continue }
            if x == 91 {
                i += 1
                let a = i
                while c() != 93 { if i >= b.count { throw Fallo("salto sin cerrar") }; i += 1 }
                let t = String(decoding: b[a..<i], as: UTF8.self).components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespaces) }
                i += 1
                guard t.count <= 2, let m = Int(t[0]), let n = Int(t.last!), m >= 0, m <= n, n <= 4096 else { throw NoEntendida(motivo: "salto sin límite o demasiado largo") }
                ramas[ramas.count - 1].append(.salto(m, n))
                continue
            }
            guard let alto = medio(x), let bajo = medio(c(1)) else { throw NoEntendida(motivo: "bytes con «\(String(UnicodeScalar(x)))»") }
            ramas[ramas.count - 1].append(.byte(alto.0 << 4 | bajo.0, alto.1 << 4 | bajo.1))
            i += 2
        }
    }
}

private struct Analizador {
    let f: [Ficha], nombres: [String], base: Int, reglas: [String: Int]
    var i = 0
    init(f: [Ficha], nombres: [String], base: Int, reglas: [String: Int]) { self.f = f; self.nombres = nombres; self.base = base; self.reglas = reglas }
    var ahora: Ficha? { i < f.count ? f[i] : nil }
    func no(_ t: String) -> NoEntendida { NoEntendida(motivo: t) }
    mutating func toma(_ x: Ficha) -> Bool { if ahora == x { i += 1; return true }; return false }
    mutating func exige(_ x: String) throws { if !toma(.signo(x)) { throw no("condición con una forma no admitida") } }

    mutating func todo() throws -> Condicion {
        let c = try disyuncion()
        guard i == f.count else { throw no("condición con una forma no admitida") }
        return c
    }
    mutating func disyuncion() throws -> Condicion {
        var c = try conjuncion()
        while toma(.id("or")) { c = .o(c, try conjuncion()) }
        return c
    }
    mutating func conjuncion() throws -> Condicion {
        var c = try unidad()
        while toma(.id("and")) { c = .y(c, try unidad()) }
        return c
    }
    mutating func unidad() throws -> Condicion {
        if toma(.id("not")) { return .no(try unidad()) }
        if toma(.id("true")) { return .fijo(true) }
        if toma(.id("false")) { return .fijo(false) }
        if ahora == .signo("(") {
            // Puede ser un grupo de condiciones o el principio de una cuenta.
            let antes = i
            i += 1
            if let c = try? disyuncion(), toma(.signo(")")), !esOperador(ahora) { return c }
            i = antes
            return try comparacion()
        }
        if case .dolar(let n)? = ahora {
            guard !n.hasSuffix("*") else { throw no("condición con una forma no admitida") }
            i += 1
            let k = try indice(n)
            if toma(.id("at")) { return .en(k, try numero()) }
            if toma(.id("in")) { try exige("("); let a = try numero(); try exige(".."); let b = try numero(); try exige(")"); return .entre(k, a, b) }
            return .hay(k)
        }
        if case .id(let n)? = ahora {
            if ["all", "any", "none"].contains(n) { i += 1; return try de(n == "all" ? .todos : n == "none" ? .ninguno : .alMenos(1)) }
            if n == "hash.sha256" || n == "hash.sha1" {
                i += 1
                try exige("(")
                guard toma(.num(0)), toma(.signo(",")), toma(.id("filesize")), toma(.signo(")")), toma(.signo("==")), case .texto(let t)? = ahora else { throw no("huella de una parte del archivo") }
                i += 1
                return .huella(sha256: n == "hash.sha256", String(decoding: t, as: UTF8.self).lowercased())
            }
            if n != "filesize", Self.enteros[n] == nil {
                guard let r = reglas[n] else { throw no(n == "for" ? "bucles «for»" : n.contains(".") ? "módulo «\(n.components(separatedBy: ".")[0])»" : "depende de algo que no se entiende") }
                i += 1
                return .regla(r)
            }
        }
        if case .num(let n)? = ahora, i + 1 < f.count, f[i + 1] == .id("of") {
            i += 1
            guard n > 0 else { throw no("«0 of»") }
            return try de(.alMenos(n))
        }
        return try comparacion()
    }
    func esOperador(_ x: Ficha?) -> Bool { if case .signo(let s)? = x { return s != ")" }; return false }

    mutating func de(_ q: Cuantos) throws -> Condicion {
        guard toma(.id("of")) else { throw no("condición con una forma no admitida") }
        var k: [Int] = []
        if toma(.id("them")) { k = nombres.indices.map { base + $0 } } else {
            try exige("(")
            repeat {
                guard case .dolar(let n)? = ahora else { throw no("conjunto de reglas") }
                i += 1
                if n.hasSuffix("*") {
                    let x = nombres.indices.filter { nombres[$0].hasPrefix(n.dropLast()) }
                    guard !x.isEmpty else { throw no("nombra un texto que no existe") }
                    k += x.map { base + $0 }
                } else { k.append(try indice(n)) }
            } while toma(.signo(","))
            try exige(")")
        }
        if [.id("in"), .id("at")].contains(ahora) { throw no("conjuntos en una posición") }
        k = Array(Set(k)).sorted()
        guard !k.isEmpty else { throw no("nombra un texto que no existe") }
        if case .alMenos(let n) = q, n > k.count { throw no("pide más textos de los que tiene") }
        return .de(q, k)
    }
    func indice(_ n: String) throws -> Int {
        let x = nombres.indices.filter { nombres[$0] == n }
        guard !n.isEmpty, x.count == 1 else { throw no("nombra un texto que no existe") }
        return base + x[0]
    }
    mutating func comparacion() throws -> Condicion {
        let a = try numero()
        guard case .signo(let o)? = ahora, ["==", "!=", "<", ">", "<=", ">="].contains(o) else { throw no("condición con una forma no admitida") }
        i += 1
        return .compara(a, o, try numero())
    }
    mutating func numero() throws -> Numero {
        var a = try simple()
        while true {
            if toma(.signo("+")) { a = .mas(a, try simple()) } else if toma(.signo("-")) { a = .menos(a, try simple()) } else { return a }
        }
    }
    static let enteros: [String: (Int, Bool, Bool)] = ["uint8": (1, false, false), "uint16": (2, false, false), "uint32": (4, false, false), "int8": (1, true, false), "int16": (2, true, false), "int32": (4, true, false),
                                                       "uint8be": (1, false, true), "uint16be": (2, false, true), "uint32be": (4, false, true), "int8be": (1, true, true), "int16be": (2, true, true), "int32be": (4, true, true)]
    mutating func simple() throws -> Numero {
        defer { i += 1 }
        switch ahora {
        case .num(let n)?: return .n(n)
        case .id("filesize")?: return .tam
        case .almohadilla(let n)?: return .cuenta(try indice(n))
        case .signo("(")?:
            i += 1
            let x = try numero()
            guard ahora == .signo(")") else { throw no("condición con una forma no admitida") }
            return x
        case .id(let n)?:
            guard let e = Self.enteros[n] else { throw no("condición con una forma no admitida") }
            i += 1
            try exige("(")
            let x = try numero()
            guard ahora == .signo(")") else { throw no("condición con una forma no admitida") }
            return .entero(bytes: e.0, signo: e.1, grande: e.2, x)
        default: throw no("condición con una forma no admitida")
        }
    }
}

// MARK: - Búsqueda

/// Lista fija en memoria plana: en el bucle que recorre cada byte, las listas normales de Swift lo hacen diez veces más lento.
private final class Plana<T> {
    let p: UnsafeMutablePointer<T>
    init(_ x: [T]) { p = .allocate(capacity: max(x.count, 1)); p.initialize(from: x, count: x.count) }
    deinit { p.deallocate() }  // solo guarda números
}

/// Todas las reglas juntas y listas para buscar de una sola pasada.
final class Buscador {
    let reglas: [Regla], descartadas: [(nombre: String, motivo: String)]
    private let patrones: [Patron], deTexto: [Int], textos: Int, contados: Set<Int>
    var visibles: Int { reglas.filter { !$0.privada }.count }

    // Cada patrón: sus bytes fijos del principio, y si hay que comprobar algo más después.
    private let bytes: Plana<UInt8>, mascaras: Plana<UInt8>, donde: Plana<Int32>, largo: Plana<Int32>, falta: Plana<Bool>
    // Anclas de cuatro bytes: filtro de bits, y tabla con hueco siguiente si el primero está ocupado.
    private let filtro: Plana<UInt64>, claves: Plana<UInt32>, desde: Plana<Int32>, cuantas: Plana<Int32>, casos: Plana<Int32>
    private static let casillas = 1 << 18
    // Patrones demasiado cortos o abiertos: por dos bytes, juntos o separados tres posiciones.
    private let cortosDesde: Plana<Int32>, cortos: Plana<Int32>, hayCortos: Bool

    init(_ juegos: [JuegoLeido]) {
        var rs: [Regla] = [], ps: [Patron] = [], de: [Int] = [], base = 0, contar: Set<Int> = []
        for j in juegos {
            let r0 = rs.count, b = base
            for r in j.reglas {
                let c = r.condicion.mover(textos: b, reglas: r0)
                c.contados(&contar)
                rs.append(Regla(nombre: r.nombre, fuente: r.fuente, privada: r.privada, textos: (r.textos.lowerBound + b)..<(r.textos.upperBound + b), condicion: c))
            }
            for (k, t) in j.textos.enumerated() { for p in t { ps.append(p); de.append(b + k) } }
            base += j.textos.count
        }
        reglas = rs; patrones = ps; deTexto = de; textos = base; contados = contar
        descartadas = juegos.flatMap(\.descartadas)

        var b: [UInt8] = [], m: [UInt8] = [], d: [Int32] = [], l: [Int32] = [], f: [Bool] = []
        var anclas: [UInt32: [(Int32, Int32)]] = [:], cc: [[Int32]] = []
        for (k, p) in ps.enumerated() {
            var pv = p.valores, pm = p.mascaras
            if pv.isEmpty { for case .byte(let x, let y) in p.piezas.prefix(while: { if case .byte = $0 { return true }; return false }) { pv.append(x & y); pm.append(y) } }
            d.append(Int32(b.count)); l.append(Int32(pv.count)); f.append(p.valores.isEmpty || p.palabra)
            b += pv; m += pm
            if let a = p.ancla() {
                for v in a.variantes { anclas[v, default: []].append((Int32(k), Int32(a.offset))) }
            } else {
                if cc.isEmpty { cc = [[Int32]](repeating: [], count: 65536 * 2) }
                let q = p.pareja()
                for x in q.pares { cc[(q.separacion == 3 ? 65536 : 0) + x] += [Int32(k), Int32(q.offset)] }
            }
        }
        bytes = Plana(b); mascaras = Plana(m); donde = Plana(d); largo = Plana(l); falta = Plana(f)
        let n = Self.casillas
        var bits = [UInt64](repeating: 0, count: 1 << 15), kk = [UInt32](repeating: 0, count: n), ds = [Int32](repeating: 0, count: n), cu = [Int32](repeating: 0, count: n), cs: [Int32] = []
        // Más anclas de las que caben no pasa con listas reales; si pasara, las sobrantes harían un bucle sin fin.
        precondition(anclas.count < n / 2, "demasiadas reglas")
        for (v, x) in anclas {
            let h = Int((v &* 0x9E37_79B1) >> 11)
            bits[h >> 6] |= 1 << UInt64(h & 63)
            var c = h & (n - 1)
            while cu[c] != 0 { c = (c + 1) & (n - 1) }
            kk[c] = v; ds[c] = Int32(cs.count); cu[c] = Int32(x.count)
            for (k, o) in x { cs.append(k); cs.append(o) }
        }
        filtro = Plana(bits); claves = Plana(kk); desde = Plana(ds); cuantas = Plana(cu); casos = Plana(cs)
        hayCortos = !cc.isEmpty
        var cd: [Int32] = [0], cp: [Int32] = []
        for x in cc { cp += x; cd.append(Int32(cp.count)) }
        cortosDesde = Plana(cd); cortos = Plana(cp)
    }
    /// Lo que cabe: se comprueba antes de dar por buena una descarga.
    static func cabe(_ juegos: [JuegoLeido]) -> Bool { juegos.reduce(0) { $0 + $1.textos.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.ancla()?.variantes.count ?? 0) } } } < casillas / 2 }

    /// Reglas que casan. `d` debe tener al menos 16 bytes de más, a cero, después de los `n` del archivo.
    func buscar(_ d: UnsafeBufferPointer<UInt8>, _ n: Int) -> [Regla] {
        guard n > 0, !reglas.isEmpty else { return [] }
        let p = d.baseAddress!, b = bytes.p, m = mascaras.p, donde = donde.p, largo = largo.p, falta = falta.p
        let texto = Plana(deTexto.map(Int32.init)), seCuenta = Plana((0..<textos).map(contados.contains)), hay = Plana([Bool](repeating: false, count: textos))
        var cuenta: [Int: Set<Int>] = [:]
        @inline(__always) func probar(_ k: Int, _ i: Int) {
            let t = Int(texto.p[k]), l = Int(largo[k]), o = Int(donde[k])
            if hay.p[t], !seCuenta.p[t] { return }
            guard i >= 0, i + l <= n else { return }
            for x in 0..<l where p[i + x] & m[o + x] != b[o + x] { return }
            if falta[k], !patrones[k].casa(d, n, i) { return }
            hay.p[t] = true
            if seCuenta.p[t] { cuenta[t, default: []].insert(i) }
        }
        let f = filtro.p, kk = claves.p, cu = cuantas.p, ds = desde.p, cs = casos.p, tope = Self.casillas - 1
        var v = UInt32(p[0]) << 8 | UInt32(p[1]) << 16 | UInt32(p[2]) << 24
        for i in 0..<n {
            v = v >> 8 | UInt32(p[i + 3]) << 24
            let h = Int((v &* 0x9E37_79B1) >> 11)
            if f[h >> 6] & (1 << UInt64(h & 63)) == 0 { continue }
            var c = h & tope
            while cu[c] != 0, kk[c] != v { c = (c + 1) & tope }
            var x = Int(ds[c]), quedan = cu[c]
            while quedan > 0 { probar(Int(cs[x]), i - Int(cs[x + 1])); x += 2; quedan -= 1 }
        }
        if hayCortos {
            let cd = cortosDesde.p, cp = cortos.p
            for i in 0..<n {
                let a = Int(p[i]) << 8, j = a | Int(p[i + 1]), k = 65536 + (a | Int(p[i + 3]))
                var x = cd[j]
                while x < cd[j + 1] { probar(Int(cp[Int(x)]), i - Int(cp[Int(x) + 1])); x += 2 }
                x = cd[k]
                while x < cd[k + 1] { probar(Int(cp[Int(x)]), i - Int(cp[Int(x) + 1])); x += 2 }
            }
        }
        var e = Evaluador(d: d, n: n, hay: (0..<textos).map { hay.p[$0] }, cuenta: cuenta.mapValues(\.count), patrones: patrones, deTexto: deTexto)
        var salen: [Regla] = []
        for r in reglas {
            let si = e.valor(r.condicion) == true
            e.reglas.append(si)
            if si, !r.privada { salen.append(r) }
        }
        return salen
    }

    func buscar(_ datos: Data) -> [Regla] {
        var x = [UInt8](datos)
        x += [UInt8](repeating: 0, count: 16)
        return x.withUnsafeBufferPointer { buscar($0, datos.count) }
    }
}

private struct Evaluador {
    let d: UnsafeBufferPointer<UInt8>, n: Int, hay: [Bool], cuenta: [Int: Int], patrones: [Patron], deTexto: [Int]
    var reglas: [Bool] = [], sha256: String?, sha1: String?

    /// nil: no definido, como leer fuera del archivo. Negarlo no lo vuelve cierto.
    mutating func valor(_ c: Condicion) -> Bool? {
        switch c {
        case .y(let a, let b): return valor(a) == true && valor(b) == true
        case .o(let a, let b): return valor(a) == true || valor(b) == true
        case .no(let a): return valor(a).map { !$0 }
        case .fijo(let b): return b
        case .regla(let r): return reglas[r]
        case .hay(let t): return hay[t]
        case .en(let t, let p): if let q = num(p) { return casa(t, q) } else { return nil }
        case .entre(let t, let a, let b):
            guard let a = num(a), let b = num(b) else { return nil }
            guard hay[t], max(a, 0) <= min(b, n) else { return false }
            for i in max(a, 0)...min(b, n) where casa(t, i) { return true }
            return false
        case .de(let q, let k):
            var s = 0
            for t in k where hay[t] { s += 1 }
            switch q { case .todos: return s == k.count; case .ninguno: return s == 0; case .alMenos(let m): return s >= m }
        case .compara(let a, let o, let b):
            guard let a = num(a), let b = num(b) else { return nil }
            switch o { case "==": return a == b; case "!=": return a != b; case "<": return a < b; case ">": return a > b; case "<=": return a <= b; default: return a >= b }
        case .huella(let es256, let h):
            if es256, sha256 == nil { sha256 = SHA256.hash(data: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(d)[0..<n])).hexa }
            if !es256, sha1 == nil { sha1 = Insecure.SHA1.hash(data: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(d)[0..<n])).hexa }
            return (es256 ? sha256 : sha1) == h
        }
    }
    private func casa(_ t: Int, _ i: Int) -> Bool { deTexto.indices.contains { deTexto[$0] == t && patrones[$0].casa(d, n, i) } }
    private func num(_ x: Numero) -> Int? {
        switch x {
        case .n(let v): return v
        case .tam: return n
        case .cuenta(let t): return cuenta[t] ?? 0
        case .mas(let a, let b): return num(a).flatMap { a in num(b).map { a &+ $0 } }
        case .menos(let a, let b): return num(a).flatMap { a in num(b).map { a &- $0 } }
        case .entero(let bytes, let signo, let grande, let p):
            guard let p = num(p), p >= 0, p <= n - bytes else { return nil }
            var v: UInt32 = 0
            for k in 0..<bytes { v |= UInt32(d[p + k]) << UInt32(8 * (grande ? bytes - 1 - k : k)) }
            if !signo { return Int(v) }
            return bytes == 1 ? Int(Int8(truncatingIfNeeded: v)) : bytes == 2 ? Int(Int16(truncatingIfNeeded: v)) : Int(Int32(bitPattern: v))
        }
    }
}

extension Sequence where Element == UInt8 {
    var hexa: String { let c = Array("0123456789abcdef"); return String(flatMap { [c[Int($0 >> 4)], c[Int($0 & 15)]] }) }
}

private extension Numero {
    func mover(_ t: Int) -> Numero {
        switch self {
        case .n, .tam: return self
        case .cuenta(let k): return .cuenta(k + t)
        case .entero(let b, let s, let g, let p): return .entero(bytes: b, signo: s, grande: g, p.mover(t))
        case .mas(let a, let b): return .mas(a.mover(t), b.mover(t))
        case .menos(let a, let b): return .menos(a.mover(t), b.mover(t))
        }
    }
    func contados(_ s: inout Set<Int>) {
        switch self {
        case .n, .tam: break
        case .cuenta(let k): s.insert(k)
        case .entero(_, _, _, let p): p.contados(&s)
        case .mas(let a, let b), .menos(let a, let b): a.contados(&s); b.contados(&s)
        }
    }
}
private extension Condicion {
    func mover(textos t: Int, reglas r: Int) -> Condicion {
        switch self {
        case .y(let a, let b): return .y(a.mover(textos: t, reglas: r), b.mover(textos: t, reglas: r))
        case .o(let a, let b): return .o(a.mover(textos: t, reglas: r), b.mover(textos: t, reglas: r))
        case .no(let a): return .no(a.mover(textos: t, reglas: r))
        case .fijo, .huella: return self
        case .regla(let k): return .regla(k + r)
        case .hay(let k): return .hay(k + t)
        case .en(let k, let a): return .en(k + t, a.mover(t))
        case .entre(let k, let a, let b): return .entre(k + t, a.mover(t), b.mover(t))
        case .de(let q, let k): return .de(q, k.map { $0 + t })
        case .compara(let a, let o, let b): return .compara(a.mover(t), o, b.mover(t))
        }
    }
    func contados(_ s: inout Set<Int>) {
        switch self {
        case .y(let a, let b), .o(let a, let b): a.contados(&s); b.contados(&s)
        case .no(let a): a.contados(&s)
        case .compara(let a, _, let b): a.contados(&s); b.contados(&s)
        case .en(_, let a): a.contados(&s)
        case .entre(_, let a, let b): a.contados(&s); b.contados(&s)
        default: break
        }
    }
}
