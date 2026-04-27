import SwiftUI

@MainActor
final class SampleModel: ObservableObject {
    enum Item: String, CaseIterable, Identifiable {
        case a = "Item A"
        case b = "Item B"
        case c = "Item C"

        var id: String { rawValue }

        var color: Color {
            switch self {
            case .a: return .red
            case .b: return .green
            case .c: return .blue
            }
        }

        var symbol: String {
            switch self {
            case .a: return "flame.fill"
            case .b: return "leaf.fill"
            case .c: return "drop.fill"
            }
        }
    }

    @Published var current: Item = .a
    @Published var lastMutatedAt: Date = .init()

    func switchTo(_ item: Item) {
        current = item
        lastMutatedAt = Date()
    }
}

struct SampleView: View {
    @EnvironmentObject var model: SampleModel

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        let item = model.current
        ZStack {
            LinearGradient(
                colors: [item.color.opacity(0.85), item.color.opacity(0.45)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 16) {
                Image(systemName: item.symbol)
                    .font(.system(size: 64, weight: .bold))
                    .foregroundColor(.white)
                Text(item.rawValue)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(.white)
                Text("mutated at \(Self.timestampFormatter.string(from: model.lastMutatedAt))")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
            }
            .padding()
        }
        .frame(width: 420, height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
