import Foundation

struct PoliticalReviewCard: Identifiable {
    let id: String
    let chapter: String
    let question: String
    let answerPoints: [String]
    let source: URL
}

enum PoliticalReviewRating {
    case forgot
    case remembered

    var intervalInDays: Int {
        switch self {
        case .forgot: 1
        case .remembered: 3
        }
    }
}

enum PoliticalReviewDeck {
    static let progressKey = "native.politicalTheoryReview.progress.v1"

    static let cards: [PoliticalReviewCard] = {
        let disciplineSource = URL(string: "https://news.cctv.cn/2026/01/12/ARTIcrsDwhzOaKaKYRGxgfkE260112.shtml")!
        let planningSource = URL(string: "https://www.mee.gov.cn/zcwj/zyygwj/202510/t20251030_1131008.shtml")!
        return [
            PoliticalReviewCard(
                id: "discipline-three-priorities",
                chapter: "重要会议",
                question: "二十届中央纪委五次全会关于推进全面从严治党的「三个更加」，分别指向哪三项工作？",
                answerPoints: [
                    "贯彻落实党中央重大决策部署",
                    "把权力关进制度笼子",
                    "推进反腐败斗争"
                ],
                source: disciplineSource
            ),
            PoliticalReviewCard(
                id: "discipline-major-decisions",
                chapter: "重要会议",
                question: "维护党中央权威和集中统一领导的一项根本要求是什么？",
                answerPoints: ["贯彻落实党中央重大决策部署。"],
                source: disciplineSource
            ),
            PoliticalReviewCard(
                id: "planning-fifteenth-period",
                chapter: "谋划「十五五」",
                question: "「十五五」时期在基本实现社会主义现代化进程中处于什么阶段？",
                answerPoints: ["承前启后，是夯实基础、全面发力的关键时期。"],
                source: planningSource
            ),
            PoliticalReviewCard(
                id: "planning-fifteenth-principles",
                chapter: "谋划「十五五」",
                question: "「十五五」时期经济社会发展要遵循哪六项原则？",
                answerPoints: [
                    "坚持党的全面领导",
                    "坚持人民至上",
                    "坚持高质量发展",
                    "坚持全面深化改革",
                    "坚持有效市场和有为政府相结合",
                    "坚持统筹发展和安全"
                ],
                source: planningSource
            )
        ]
    }()

    static func dueCards(
        progress: Data,
        on date: Date,
        calendar: Calendar = .current
    ) -> [PoliticalReviewCard] {
        let dueDates = decode(progress)
        let today = calendar.startOfDay(for: date)
        return cards.filter { card in
            guard let dueDate = dueDates[card.id] else { return true }
            return calendar.startOfDay(for: dueDate) <= today
        }
    }

    static func record(
        _ rating: PoliticalReviewRating,
        for card: PoliticalReviewCard,
        in progress: Data,
        on date: Date,
        calendar: Calendar = .current
    ) throws -> Data {
        var dueDates = progress.isEmpty ? [:] : try JSONDecoder().decode([String: Date].self, from: progress)
        let today = calendar.startOfDay(for: date)
        dueDates[card.id] = calendar.date(byAdding: .day, value: rating.intervalInDays, to: today) ?? today
        return try JSONEncoder().encode(dueDates)
    }

    private static func decode(_ progress: Data) -> [String: Date] {
        (try? JSONDecoder().decode([String: Date].self, from: progress)) ?? [:]
    }
}
