import Foundation

/// Small hidden surprises. This file is only the *what* (matching and wording); the screens call it where a
/// surprise can happen. Every matcher is a pure function so it can be tested without a screen.
///
/// The list, with how each one is triggered, is in `docs/easter-eggs.md`. Do not list them anywhere else
/// (summaries, release notes, comments elsewhere): the owner wants to find them himself.
///
/// All text here is Spanish on purpose and is shown verbatim (never looked up in `Localizable.strings`):
/// it is content, like the words themselves.
enum EasterEggs {
    /// False while tests run, so a stub word like "ojo" or the time of day can never change what a test sees.
    static var enabled: Bool {
        let info = ProcessInfo.processInfo
        return !info.arguments.contains("-UITestStub") && info.environment["XCTestConfigurationFilePath"] == nil
    }

    /// A surprise: a line for the status pill and, sometimes, a burst of paper.
    struct Reaction: Equatable {
        var text: String
        var confetti: Bool = false
    }

    // MARK: matching

    /// Lowercased, accents and punctuation gone, single spaces: "¿Cuál es…?" → "cual es".
    static func fold(_ raw: String) -> String {
        let es = Locale(identifier: "es")
        let plain = raw.lowercased(with: es).folding(options: [.diacriticInsensitive], locale: es)
        let spaced = String(plain.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    // MARK: 1. typed into the add bar (nothing is queued)

    private static let konami = "arriba arriba abajo abajo izquierda derecha izquierda derecha b a"

    /// What the add bar does with a few phrases that are not words to learn. nil = a normal word.
    static func typed(_ raw: String) -> Reaction? {
        switch fold(raw) {
        case konami, konami + " start", konami + " enter":
            return Reaction(text: "¡Treinta vidas más! Ahora sí, a estudiar.", confetti: true)
        case "hola palabra":
            return Reaction(text: "Hola. Dime una palabra.")
        case "sentido de la vida", "el sentido de la vida", "cual es el sentido de la vida":
            return Reaction(text: "Cuarenta y dos.")
        default:
            return nil
        }
    }

    // MARK: 2. searching the library with nothing found

    struct SearchEgg: Equatable {
        var systemImage: String
        var title: String
        var message: String
    }

    /// What the "No matches" screen says for a few searches (only reached when nothing matched).
    static func search(_ raw: String) -> SearchEgg? {
        let key = fold(raw)
        if raw.trimmingCharacters(in: .whitespaces).lowercased() == "ñ" {
            return SearchEgg(systemImage: "tilde", title: "Ñ", message: "La única letra que lleva su propio sombrero.")
        }
        switch key {
        case "molino", "molinos", "gigante", "gigantes", "quijote", "don quijote", "viento":
            return SearchEgg(systemImage: "wind", title: "Gigantes, no", message: "«¿No ve vuestra merced que no son gigantes, sino molinos de viento?»")
        case "sancho", "panza", "sancho panza":
            return SearchEgg(systemImage: "figure.walk", title: "Sancho Panza", message: "Ninguna palabra con ese nombre. Pero él siempre tenía un refrán a mano.")
        case "dulcinea", "dulcinea del toboso":
            return SearchEgg(systemImage: "heart", title: "Dulcinea del Toboso", message: "No está en tu biblioteca, pero alguien piensa en ella.")
        case "rocinante":
            return SearchEgg(systemImage: "hare", title: "Rocinante", message: "Flaco, fiel y todavía caminando. Como tu racha de estudio.")
        case "cervantes", "miguel de cervantes":
            return SearchEgg(systemImage: "books.vertical", title: "Cervantes", message: "«La libertad, Sancho, es uno de los más preciosos dones que a los hombres dieron los cielos.»")
        case "macondo":
            return SearchEgg(systemImage: "cloud.rain", title: "Macondo", message: "No sale en el mapa. Tampoco en tu biblioteca.")
        case "42":
            return SearchEgg(systemImage: "number", title: "Cuarenta y dos", message: "La respuesta. Ahora falta la pregunta.")
        default:
            return nil
        }
    }

    // MARK: 3. the shake

    private static let shakeLines = ["¡Ay, las maracas!", "¡Otra vez!", "¡Olé!", "Para, que me mareo."]

    /// The nth shake of this launch (1 = the first).
    static func shake(count: Int) -> Reaction {
        let index = max(count - 1, 0) % shakeLines.count
        return Reaction(text: shakeLines[index], confetti: index != shakeLines.count - 1)
    }

    // MARK: 4. the add bar's placeholder on certain days and hours

    /// A different hint than "Add a Spanish word…" on a few days (by month and day) and at a few hours.
    static func placeholder(now: Date, calendar: Calendar = .current) -> String? {
        let parts = calendar.dateComponents([.month, .day, .hour], from: now)
        guard let month = parts.month, let day = parts.day, let hour = parts.hour else { return nil }
        switch (month, day) {
        case (12, 24), (12, 25): return "Feliz Navidad. ¿Una palabra?"
        case (12, 31): return "Nochevieja: doce uvas, doce palabras…"
        case (1, 1): return "¡Feliz año! ¿La primera del año?"
        case (1, 6): return "Día de Reyes: ¿qué palabra te trajeron?"
        case (2, 14): return "Una palabra con cariño…"
        case (4, 23): return "Día del Libro: ¿una palabra de Cervantes?"
        case (9, 30): return "Día del traductor: ¿una intraducible?"
        case (11, 2): return "Una palabra para recordar…"
        default: break
        }
        switch hour {
        case 14..<17: return "Shh… es hora de la siesta. ¿Una palabra?"
        case 0..<5: return "¿Todavía despierto? Una palabra y a dormir."
        default: return nil
        }
    }

    // MARK: 5. what happens when a word is saved

    /// Library sizes that get their own line.
    static let milestones: [Int: String] = [
        42: "Cuarenta y dos palabras. Ya conoces la respuesta.",
        100: "Cien palabras. Cien.",
        365: "Una palabra para cada día del año.",
        500: "Quinientas. Ya podrías discutir con un taxista.",
        1000: "Mil palabras. Ya te toca pedir la cuenta en español.",
    ]

    /// First half of a proverb (folded) → the rest.
    private static let proverbs: [String: String] = [
        "dime con quien andas": "…y te diré quién eres.",
        "a caballo regalado": "…no se le mira el diente.",
        "mas vale tarde": "…que nunca.",
        "mas vale pajaro en mano": "…que ciento volando.",
        "el que madruga": "…Dios le ayuda.",
        "camaron que se duerme": "…se lo lleva la corriente.",
        "en boca cerrada": "…no entran moscas.",
        "quien mucho abarca": "…poco aprieta.",
        "ojos que no ven": "…corazón que no siente.",
        "de tal palo": "…tal astilla.",
        "al mal tiempo": "…buena cara.",
        "quien bien te quiere": "…te hará llorar.",
        "no hay mal que": "…por bien no venga.",
    ]

    /// Words that other languages need a sentence for.
    private static let untranslatable: [String: String] = [
        "sobremesa": "Sobremesa: la charla que sigue a la comida, cuando nadie se levanta de la mesa.",
        "duende": "Duende: ese poder misterioso que no se explica. Lorca lo sabía.",
        "estrenar": "Estrenar: usar algo por primera vez. Una sola palabra, y qué placer.",
        "madrugada": "Madrugada: las horas entre la medianoche y el amanecer.",
        "querencia": "Querencia: el lugar donde uno se siente en casa.",
        "anteayer": "Anteayer: antes de ayer, en una sola palabra.",
    ]

    /// The line for a word that has just been saved, when it has one; nil = the usual "Added …".
    /// `total` is how many words the library holds now, this one included.
    static func saved(word: String, total: Int) -> Reaction? {
        if let line = milestones[total] { return Reaction(text: line, confetti: true) }
        let key = fold(word)
        if let rest = proverbs[key] { return Reaction(text: rest) }
        if let note = untranslatable[key] { return Reaction(text: note) }
        if isAllFiveVowelsOnce(key) { return Reaction(text: "Las cinco vocales, una sola vez cada una.") }
        if isPalindrome(key) { return Reaction(text: "Se lee igual al revés.") }
        if !key.contains(" "), key.count >= 14 { return Reaction(text: "Una palabra larga. Respira hondo.") }
        return nil
    }

    /// One word with a, e, i, o and u exactly once each ("murciélago").
    static func isAllFiveVowelsOnce(_ folded: String) -> Bool {
        guard !folded.contains(" "), folded.count >= 5 else { return false }
        return "aeiou".allSatisfy { vowel in folded.filter { $0 == vowel }.count == 1 }
    }

    /// Reads the same both ways, ignoring spaces ("oso", "reconocer", "amor a roma").
    static func isPalindrome(_ folded: String) -> Bool {
        let letters = Array(folded.filter { $0 != " " })
        return letters.count >= 3 && letters == letters.reversed()
    }

    // MARK: 6. the version number

    static let versionTap = Reaction(text: "Modo desarrollador activado. Es broma: aquí no hay nada que ver.", confetti: true)

    // MARK: 7. the headword

    /// Long words hop as one piece instead of letter by letter.
    static let maxDancingLetters = 14
}
