import Foundation

public struct NestRestActivity: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let minutes: Int
    public let icon: String
}

public struct NestRestActivityGroup: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let icon: String
    public let activities: [NestRestActivity]
}

public enum NestRestCatalog {
    public static let groups: [NestRestActivityGroup] = [
        .init(id: "calm", title: "Расслабиться", icon: "leaf", activities: [
            .init(id: "bath", title: "Принять тёплую ванну", minutes: 30, icon: "bathtub"),
            .init(id: "shower", title: "Принять душ", minutes: 15, icon: "shower"),
            .init(id: "tea", title: "Выпить чай в тишине", minutes: 15, icon: "cup.and.saucer"),
            .init(id: "breathe", title: "Дыхательная практика", minutes: 5, icon: "wind"),
            .init(id: "meditate", title: "Медитация", minutes: 10, icon: "sparkles"),
            .init(id: "quiet", title: "Побыть в тишине", minutes: 10, icon: "moon")
        ]),
        .init(id: "body", title: "Восстановить силы", icon: "figure.cooldown", activities: [
            .init(id: "stretch", title: "Лёгкая растяжка", minutes: 10, icon: "figure.cooldown"),
            .init(id: "yoga", title: "Спокойная йога", minutes: 20, icon: "figure.yoga"),
            .init(id: "nap", title: "Короткий дневной сон", minutes: 20, icon: "bed.double"),
            .init(id: "eyes", title: "Отдохнуть от экрана", minutes: 10, icon: "eye"),
            .init(id: "massage", title: "Самомассаж", minutes: 10, icon: "hand.raised"),
            .init(id: "relax", title: "Расслабление мышц", minutes: 15, icon: "figure.mind.and.body")
        ]),
        .init(id: "nature", title: "Прогулки и воздух", icon: "sun.max", activities: [
            .init(id: "walk", title: "Прогуляться", minutes: 30, icon: "figure.walk"),
            .init(id: "park", title: "Прогуляться в парке", minutes: 40, icon: "tree"),
            .init(id: "fresh", title: "Подышать свежим воздухом", minutes: 10, icon: "wind"),
            .init(id: "sun", title: "Посидеть на солнце", minutes: 15, icon: "sun.max"),
            .init(id: "watch", title: "Понаблюдать за природой", minutes: 15, icon: "leaf"),
            .init(id: "photo", title: "Фотопрогулка", minutes: 30, icon: "camera")
        ]),
        .init(id: "creative", title: "Творчество и увлечения", icon: "paintpalette", activities: [
            .init(id: "read", title: "Почитать книгу", minutes: 20, icon: "book"),
            .init(id: "draw", title: "Порисовать", minutes: 20, icon: "paintbrush"),
            .init(id: "color", title: "Раскраска", minutes: 20, icon: "pencil.tip"),
            .init(id: "craft", title: "Рукоделие", minutes: 30, icon: "scissors"),
            .init(id: "music", title: "Послушать музыку", minutes: 15, icon: "headphones"),
            .init(id: "journal", title: "Записать мысли", minutes: 10, icon: "square.and.pencil")
        ]),
        .init(id: "fun", title: "Развлечения", icon: "gamecontroller", activities: [
            .init(id: "series", title: "Посмотреть серию сериала", minutes: 45, icon: "tv"),
            .init(id: "movie", title: "Посмотреть фильм", minutes: 90, icon: "film"),
            .init(id: "podcast", title: "Послушать подкаст", minutes: 30, icon: "headphones"),
            .init(id: "puzzle", title: "Собрать пазл", minutes: 30, icon: "puzzlepiece"),
            .init(id: "game", title: "Поиграть в игру", minutes: 25, icon: "gamecontroller"),
            .init(id: "audio", title: "Послушать аудиокнигу", minutes: 20, icon: "book")
        ]),
        .init(id: "together", title: "Вместе с близкими", icon: "heart", activities: [
            .init(id: "coffee", title: "Выпить кофе вместе", minutes: 20, icon: "cup.and.saucer"),
            .init(id: "talk", title: "Поговорить по душам", minutes: 20, icon: "bubble.left.and.bubble.right"),
            .init(id: "board", title: "Настольная игра", minutes: 30, icon: "dice"),
            .init(id: "familywalk", title: "Семейная прогулка", minutes: 45, icon: "figure.walk"),
            .init(id: "call", title: "Позвонить близкому", minutes: 15, icon: "phone"),
            .init(id: "dance", title: "Потанцевать", minutes: 15, icon: "music.note")
        ])
    ]
}
