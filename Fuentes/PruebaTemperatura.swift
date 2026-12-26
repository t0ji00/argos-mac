import Foundation

private final class SensoresFalsos: OrigenTemp {
    var v: [String: Double], leidas = 0
    init(_ v: [String: Double]) { self.v = v }
    func claves() -> [String] { v.keys.sorted() }
    func leer(_ k: String) -> Double? { leidas += 1; return v[k] }
}

/// Temperatura (2.3.1), con sensores inventados.
func probarTemperatura(_ ver: (String, Bool) -> Void) {
    let f = SensoresFalsos(["Tp00": 60, "Tp01": 70, "Te04": 80, "Tp02": 0, "Tp03": -3.6, "Tp04": .nan, "Tp05": 900, "Tg0C": 50, "TB0T": 30, "TB1T": 32, "TBxx": 99, "Ts0P": 35, "TPD0": 66])
    let s = SensoresTemp { f }, a = s.leer(edad: 2, ahora: 100)
    ver("temperatura: por grupos, media y máximo", a.cpu == GrupoTemp([60, 70, 80]) && a.cpu?.media == 70 && a.cpu?.maximo == 80 && a.cpu?.sensores == 3 && a.gpu?.media == 50 && a.bateria?.media == 31)
    ver("temperatura: 0, negativos, NaN y disparates no cuentan", GrupoTemp([0, -3.6, .nan, .infinity, 900]) == nil && GrupoTemp([]) == nil && GrupoTemp([0, 60])?.sensores == 1)
    ver("temperatura: un sensor desconocido no se da por procesador", ["Ts0P", "TPD0", "TCMb", "TVD0", "TBxx", "", "T"].allSatisfy { ParteTemp.de($0) == nil })
    let n = f.leidas; _ = s.leer(edad: 2, ahora: 101); let igual = f.leidas == n; _ = s.leer([.cpu], edad: 2, ahora: 103)
    ver("temperatura: no se relee antes de tiempo, y solo lo pedido", igual && f.leidas == n + 7)
    f.v = f.v.mapValues { _ in 0 }
    ver("temperatura: si los sensores dejan de dar, no queda la cifra vieja", s.leer(edad: 2, ahora: 200) == Temperaturas())
    var veces = 0; let sin = SensoresTemp { veces += 1; return nil }
    ver("temperatura: sin sensores no hay cifra ni se insiste", sin.leer(ahora: 0) == Temperaturas() && sin.leer(ahora: 599) == Temperaturas() && veces == 1 && sin.leer(ahora: 601) == Temperaturas() && veces == 2)
    var otros = 0; let raros = SensoresTemp { otros += 1; return SensoresFalsos(["Xx": 1]) }
    ver("temperatura: con claves de otra forma, igual que sin sensores", raros.leer(ahora: 0) == Temperaturas() && raros.leer(ahora: 9) == Temperaturas() && otros == 1)
    ver("temperatura: textos", enGrados(71.4) == "71 °C" && enGrados(nil) == noDisponible && enGrados(.nan) == noDisponible)

    // Barra
    ver("temperatura: en la barra, en grados y «–» si falta", textosDeBarra(.temp, ValoresBarra(temp: 71.4)) == ["71°"] && textosDeBarra(.temp, ValoresBarra()) == ["–"] && textosDeBarra(.temp, ValoresBarra(temp: .nan)) == ["–"])
    func leer(_ x: String) -> AjustesBarra? { try? JSONDecoder().decode(AjustesBarra.self, from: Data(x.utf8)) }
    let v = leer(#"{"soloEscudo":false,"orden":["ram","cpu","gpu","red","disco","libre","bateria","termico"],"activos":["ram","gpu","red"],"segundos":10,"dosLineas":false}"#)
    ver("temperatura: lo que ya estaba elegido se conserva y solo se añade TEMP", v?.datos == [.ram, .temp, .gpu, .red] && v?.orden == [.ram, .cpu, .temp, .gpu, .red, .disco, .libre, .bateria, .termico] && v?.segundos == 10 && v?.dosLineas == false)
    ver("temperatura: quien no quería cifras sigue sin ellas", leer(#"{"soloEscudo":true,"orden":["cpu"],"activos":["cpu"]}"#)?.datos == [])
    var q = AjustesBarra(); q.activos.remove(.temp)
    ver("temperatura: si se quita, no vuelve sola", (try? JSONEncoder().encode(q)).flatMap { try? JSONDecoder().decode(AjustesBarra.self, from: $0) } == q)
    let w = DibujoBarra(a: AjustesBarra()).anchoConEscudo + margenDeBarra
    ver("temperatura: sin sitio cae antes la última, no TEMP", datosQueCaben(AjustesBarra(), disponible: w, ahora: 4) == 4 && datosQueCaben(AjustesBarra(), disponible: w - 1, ahora: 4) == 3 && AjustesBarra().datos == [.cpu, .temp, .gpu, .ram])
    var fu = Fuentes(), pedido: [ParteTemp] = [], edad = 0.0
    fu.temp = { pedido = $0; edad = $1; return a }; fu.tics = { [] }
    ver("temperatura: la barra solo lee el procesador, y como mucho cada 5 segundos", LectorBarra(fu).leer([.temp], nil).temp == 70 && pedido == [.cpu] && edad > 4)
    pedido = []; _ = LectorBarra(fu).leer([.cpu], nil)
    ver("temperatura: apagada en la barra, no se lee", pedido.isEmpty)

    // Historial de antes
    let ahora = 1_800_000_000.0, viejo = PuntoRend(t: ahora - 60, v: (0..<12).map { Double($0) }), h = HistorialRend([viejo, PuntoRend(t: ahora - 120, v: [1, 2])], ahora: ahora)
    ver("temperatura: el historial guardado por la 2.3 no se pierde", h.minutos.count == 1 && h.minutos[0][.swap] == 11 && h.minutos[0][.tempCPU] == nil && h.minutos[0].v.count == Serie.allCases.count)
    var hh = HistorialRend([], ahora: ahora)
    for (i, g) in [60.0, 90, 60].enumerated() { var m = Muestra(); m.fecha = Date(timeIntervalSince1970: ahora + Double(i)); m.temp.cpu = GrupoTemp([g]); hh.meter(PuntoRend(m)) }
    ver("temperatura: del minuto, la media y lo más caliente", hh.paraGuardar.first?[.tempCPU] == 70 && hh.paraGuardar.first?[.tempMax] == 90)

    // Aviso de calor
    func pasar(_ x: [(min: Double, t: Int)], _ aj: AjustesRend = AjustesRend()) -> [(Double, AvisoRend)] {
        var vig = VigiaRend(), r: [(Double, AvisoRend)] = []
        for p in x { var m = Muestra(); m.fecha = Date(timeIntervalSince1970: ahora + p.min * 60); m.termico = p.t; m.temp = a; r += vig.ver(m, aj, mayor: "Falso, 45 % del Mac").map { (p.min, $0) } }
        return r
    }
    func fijo(_ t: Int, _ hasta: Int) -> [(min: Double, t: Int)] { (0...hasta).map { (Double($0), t) } }
    let c = pasar(fijo(2, 600))
    ver("calor: avisa a los 3 minutos, dice quién usa más y no repite aunque dure horas", c.map(\.0) == [3] && c.first?.1.detalle.contains("Falso, 45 % del Mac") == true && c.first?.1.detalle.contains("70 °C") == true)
    ver("calor: un pico, o solo tibio, no avisa", pasar([(0, 2), (1, 2), (2, 0), (3, 2), (4, 2), (5, 0)]).isEmpty && pasar(fijo(1, 60)).isEmpty)
    let va = pasar((0...400).map { (Double($0), $0 % 20 < 10 ? 2 : 0) })
    ver("calor: si va y viene, nunca antes de 3 horas", va.count == 3 && zip(va, va.dropFirst()).allSatisfy { $1.0 - $0.0 >= 180 })
    ver("calor: si pasa a crítico se dice aparte", pasar(fijo(2, 10) + (11...20).map { (Double($0), 3) }).map(\.1.clave) == ["termico", "critico"])
    ver("calor: crítico de golpe es un solo aviso", pasar(fijo(3, 30)).map(\.1.clave) == ["critico"])
    var no = AjustesRend(); no.termico = false
    ver("calor: se puede apagar", pasar(fijo(3, 30), no).isEmpty)
    func pro(_ n: String, _ cpu: Double) -> Proceso { Proceso(pid: 70_000 + Int(cpu), ppid: 1, usuario: "u", cpu: cpu, mb: 0, tiempo: "", ruta: "/x/" + n) }
    ver("calor: el que más usa, en % del Mac entero", elQueMasUsa([pro("a", Double(nucleosDelMac) * 50), pro("b", Double(nucleosDelMac) * 10)]) == "a, 50 % del Mac" && elQueMasUsa([]) == nil)
}
