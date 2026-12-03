import SwiftUI

struct PoliticalTheoryReviewView: View {
    @AppStorage(PoliticalReviewDeck.progressKey) private var progress = Data()
    @State private var queue: [PoliticalReviewCard]?
    @State private var position = 0
    @State private var showsAnswer = false
    @State private var showsSaveError = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.contentSpacing) {
                if let queue {
                    if queue.indices.contains(position) {
                        reviewCard(queue[position], total: queue.count)
                    } else {
                        completion(count: queue.count)
                    }
                } else {
                    TimelineView(.everyMinute) { context in
                        overview(PoliticalReviewDeck.dueCards(progress: progress, on: context.date))
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.groupedBackground)
        .navigationTitle("政治理论")
        .navigationBarTitleDisplayMode(.inline)
        .alert("进度保存失败", isPresented: $showsSaveError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("当前卡片仍在，可以再试一次。")
        }
    }

    @ViewBuilder
    private func overview(_ dueCards: [PoliticalReviewCard]) -> some View {
        if dueCards.isEmpty {
            ContentUnavailableView("今天的卡片已复习完", systemImage: "checkmark.circle")
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("今日待复习")
                    .font(.headline)
                Text("\(dueCards.count) 张")
                    .font(.largeTitle.weight(.semibold))
                    .monospacedDigit()
                Button("开始复习") {
                    position = 0
                    showsAnswer = false
                    queue = dueCards
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .nativeCard()
        }
    }

    private func reviewCard(_ card: PoliticalReviewCard, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("第 \(position + 1) 张，共 \(total) 张")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            PoliticalReviewPrompt(card: card, showsAnswer: showsAnswer)
            if showsAnswer {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { ratingButtons(for: card) }
                    VStack(alignment: .leading, spacing: 12) { ratingButtons(for: card) }
                }
            } else {
                Button("显示答案") { showsAnswer = true }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeCard()
    }

    @ViewBuilder
    private func ratingButtons(for card: PoliticalReviewCard) -> some View {
        Button("没记住") { rate(.forgot, card: card) }
            .buttonStyle(.bordered)
        Button("记住了") { rate(.remembered, card: card) }
            .buttonStyle(.borderedProminent)
    }

    private func completion(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("本轮复习完成", systemImage: "checkmark.circle.fill")
                .font(.title2.weight(.semibold))
            Text("已复习 \(count) 张")
                .foregroundStyle(.secondary)
            Button("返回概览") { queue = nil }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeCard()
    }

    private func rate(_ rating: PoliticalReviewRating, card: PoliticalReviewCard) {
        guard showsAnswer, let queue, queue.indices.contains(position), queue[position].id == card.id else {
            return
        }
        do {
            progress = try PoliticalReviewDeck.record(rating, for: card, in: progress, on: .now)
            showsAnswer = false
            position += 1
        } catch {
            showsSaveError = true
        }
    }
}

private struct PoliticalReviewPrompt: View {
    let card: PoliticalReviewCard
    let showsAnswer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(card.chapter)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(card.question)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if showsAnswer {
                Divider()
                Text("答题要点")
                    .font(.headline)
                ForEach(card.answerPoints, id: \.self) { point in
                    Text("• \(point)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Link("查看出处", destination: card.source)
                    .font(.footnote)
            }
        }
    }
}

#Preview("概览") {
    NavigationStack {
        PoliticalTheoryReviewView()
            .defaultAppStorage(UserDefaults(suiteName: "PoliticalTheoryReviewPreview")!)
    }
}

#Preview("展开答案") {
    ScrollView {
        if let card = PoliticalReviewDeck.cards.first {
            PoliticalReviewPrompt(card: card, showsAnswer: true)
                .padding()
        }
    }
}
