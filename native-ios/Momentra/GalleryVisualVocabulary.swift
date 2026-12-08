import Foundation

enum GalleryVisualVocabulary {
    private static let aliases: [String: String] = [
        "tractor": "trator", "tratores": "trator",
        "pickup": "caminhonete", "camionete": "caminhonete", "caminhonetes": "caminhonete",
        "truck": "caminhao", "caminhoes": "caminhao", "lorry": "caminhao",
        "betoneira": "betoneira", "betoneiras": "betoneira", "mixer": "betoneira",
        "person": "pessoa", "people": "pessoa", "pessoas": "pessoa",
        "men": "homem", "man": "homem", "homens": "homem", "woman": "mulher",
        "worker": "trabalhador", "trabalhadores": "trabalhador",
        "working": "trabalhando", "trabalha": "trabalhando",
        "pouring": "despejando", "despeja": "despejando",
        "concrete": "concreto", "excavator": "escavadeira", "backhoe": "retroescavadeira",
        "car": "carro", "building": "predio", "construction": "obra",
        "dog": "cachorro", "cao": "cachorro", "cat": "gato", "bird": "passaro",
        "tree": "arvore", "grass": "grama", "bicycle": "bicicleta", "bus": "onibus",
        "motorcycle": "moto", "helmet": "capacete", "road": "estrada", "water": "agua",
        "yellow": "amarelo", "amarela": "amarelo", "amarelas": "amarelo", "amarelos": "amarelo",
        "green": "verde", "verdes": "verde", "white": "branco", "branca": "branco",
        "brancos": "branco", "brancas": "branco", "black": "preto", "preta": "preto",
        "blue": "azul", "azuis": "azul", "red": "vermelho", "vermelha": "vermelho",
        "orange": "laranja", "pink": "rosa", "purple": "roxo", "roxa": "roxo",
        "brown": "marrom", "gray": "cinza", "grey": "cinza"
    ]
    private static let stopWords: Set<String> = ["a", "o", "as", "os", "de", "da", "do", "das", "dos",
                                                  "um", "uma", "no", "na", "em", "com", "e", "the", "of"]
    static let colors: Set<String> = ["amarelo", "verde", "branco", "preto", "azul", "vermelho",
                                      "laranja", "rosa", "roxo", "marrom", "cinza"]

    static func query(_ input: String) -> Set<String> {
        let value = input.prefix(240).folding(options: [.caseInsensitive, .diacriticInsensitive],
                                              locale: Locale(identifier: "pt_BR"))
        // Translate multiword labels before extracting exact tokens.
        let compound = value.replacingOccurrences(of: "pickup truck", with: "caminhonete")
            .replacingOccurrences(of: "concrete mixer", with: "caminhao betoneira concreto")
        return Set(compound.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).compactMap {
            let word = String($0)
            return stopWords.contains(word) ? nil : aliases[word, default: word]
        })
    }
}

struct GalleryVisualFeatures: Codable, Equatable, Sendable {
    let colors: Set<String>
    let labels: [Set<String>]?
    // nil means relation/action has not been analyzed. [] is an analyzed image without usable phrases.
    let phrases: [Set<String>]?

    func canAnswer(_ query: Set<String>) -> Bool {
        if query.count > 1 { return phrases != nil }
        return query.isSubset(of: GalleryVisualVocabulary.colors) || labels != nil || phrases != nil
    }

    func matches(_ query: Set<String>) -> Bool {
        guard !query.isEmpty else { return false }
        if query.count == 1 {
            if query.isSubset(of: GalleryVisualVocabulary.colors) { return query.isSubset(of: colors) }
            return ((labels ?? []) + (phrases ?? [])).contains { query.isSubset(of: $0) }
        }
        // Never join a background color to an unrelated subject, or infer action from equipment.
        return (phrases ?? []).contains { query.isSubset(of: $0) }
    }
}
