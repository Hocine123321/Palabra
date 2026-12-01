import Foundation

/// Puts words that belong to a series (months, weekdays, numbers, ordinals…) in their natural order instead of the
/// library's sort order. Pure and on-device: no AI, no network, nothing stored.
///
/// A series needs at least two of its members in the list; the whole series is placed where its first member appeared,
/// so the rest of the list keeps its order.
enum SmartOrder {
    private struct Family {
        let names: [(String, Int)]
    }

    private static func list(_ names: [String]) -> Family {
        Family(names: names.enumerated().map { ($0.element, $0.offset) })
    }

    /// Spelling is folded (no accents, lower case) before lookup, so "Miércoles" matches "miercoles".
    private static let families: [Family] = [
        list(["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]),
        list(["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"]),
        list(["primavera", "verano", "otono", "invierno"]),
        Family(names: [
            ("primero", 1), ("primer", 1), ("primera", 1), ("segundo", 2), ("segunda", 2), ("tercero", 3), ("tercer", 3), ("tercera", 3),
            ("cuarto", 4), ("cuarta", 4), ("quinto", 5), ("quinta", 5), ("sexto", 6), ("sexta", 6), ("septimo", 7), ("septima", 7),
            ("octavo", 8), ("octava", 8), ("noveno", 9), ("novena", 9), ("decimo", 10), ("decima", 10),
            ("undecimo", 11), ("duodecimo", 12), ("vigesimo", 20),
        ]),
        list(["madrugada", "manana", "mediodia", "tarde", "noche"]),
        list(["anteayer", "ayer", "hoy", "manana", "pasado manana"]),
        list(["segundo", "minuto", "hora", "dia", "semana", "quincena", "mes", "ano", "decada", "siglo"]),
        list(["desayuno", "almuerzo", "comida", "merienda", "cena"]),
        list(["nunca", "casi nunca", "raramente", "a veces", "de vez en cuando", "a menudo", "frecuentemente", "casi siempre", "siempre"]),
    ]
    /// The family number for numbers, after the lists above.
    private static let numbersFamily = families.count

    /// name -> (family, position)
    private static let index: [String: [(family: Int, position: Int)]] = {
        var result: [String: [(family: Int, position: Int)]] = [:]
        for (number, family) in families.enumerated() {
            for (name, position) in family.names { result[name, default: []].append((number, position)) }
        }
        // A spelling the dictionaries also accept.
        result["setiembre", default: []].append((0, 8))
        return result
    }()

    private static let articles: Set<String> = ["el", "la", "los", "las"]

    private static func normalized(_ text: String) -> String {
        var words = WordKey.search(text).split(separator: " ").map(String.init)
        if words.count > 1, let first = words.first, articles.contains(first) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    // MARK: numbers

    private static let units: [String: Int] = [
        "cero": 0, "uno": 1, "un": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9,
        "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciseis": 16, "diecisiete": 17, "dieciocho": 18,
        "diecinueve": 19, "veinte": 20, "veintiuno": 21, "veintiun": 21, "veintiuna": 21, "veintidos": 22, "veintitres": 23,
        "veinticuatro": 24, "veinticinco": 25, "veintiseis": 26, "veintisiete": 27, "veintiocho": 28, "veintinueve": 29,
        "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90,
        "cien": 100, "ciento": 100, "doscientos": 200, "doscientas": 200, "trescientos": 300, "trescientas": 300,
        "cuatrocientos": 400, "cuatrocientas": 400, "quinientos": 500, "quinientas": 500, "seiscientos": 600, "seiscientas": 600,
        "setecientos": 700, "setecientas": 700, "ochocientos": 800, "ochocientas": 800, "novecientos": 900, "novecientas": 900,
    ]

    /// The value of a number written in digits or in Spanish ("treinta y uno", "dos mil", "quinientos"), or nil.
    static func numberValue(_ text: String) -> Int? {
        let folded = WordKey.search(text)
        if !folded.isEmpty, folded.count <= 9, folded.allSatisfy(\.isASCII), folded.allSatisfy(\.isNumber) { return Int(folded) }
        let tokens = folded.split(separator: " ").map(String.init).filter { $0 != "y" }
        guard !tokens.isEmpty, tokens.count <= 8 else { return nil }
        var total = 0
        var current = 0
        for token in tokens {
            if let value = units[token] {
                current += value
            } else if token == "mil" {
                total += max(current, 1) * 1_000
                current = 0
            } else if token == "millon" || token == "millones" {
                total += max(current, 1) * 1_000_000
                current = 0
            } else {
                return nil
            }
        }
        return total + current
    }

    // MARK: ordering

    private static func candidates(for text: String) -> [(family: Int, position: Int)] {
        let name = normalized(text)
        var found = index[name] ?? []
        if let value = numberValue(name) { found.append((numbersFamily, value)) }
        return found
    }

    /// `items` with every series put in its natural order. `text` is the word of an item.
    static func apply<T>(_ items: [T], text: (T) -> String) -> [T] {
        guard items.count > 1 else { return items }
        let options = items.map { candidates(for: text($0)) }
        var members: [Int: Int] = [:]
        for choice in options { for family in Set(choice.map(\.family)) { members[family, default: 0] += 1 } }
        // A word that fits two series (mañana, segundo) goes to the one with more members in this list.
        var assigned: [Int: (family: Int, position: Int)] = [:]
        for (itemIndex, choice) in options.enumerated() {
            let usable = choice.filter { (members[$0.family] ?? 0) >= 2 }
            if let best = usable.min(by: { (-(members[$0.family] ?? 0), $0.family) < (-(members[$1.family] ?? 0), $1.family) }) {
                assigned[itemIndex] = best
            }
        }
        guard !assigned.isEmpty else { return items }
        var inFamily: [Int: [Int]] = [:]
        for itemIndex in items.indices { if let slot = assigned[itemIndex] { inFamily[slot.family, default: []].append(itemIndex) } }
        var result: [T] = []
        var emitted = Set<Int>()
        for itemIndex in items.indices {
            guard let slot = assigned[itemIndex] else { result.append(items[itemIndex]); continue }
            guard emitted.insert(slot.family).inserted else { continue }
            let block = (inFamily[slot.family] ?? []).sorted {
                let a = assigned[$0]!.position, b = assigned[$1]!.position
                return a != b ? a < b : $0 < $1
            }
            result.append(contentsOf: block.map { items[$0] })
        }
        return result
    }
}
