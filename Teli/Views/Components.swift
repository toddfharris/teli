import SwiftUI

// MARK: - Artwork

/// Poster or cover art with a graceful placeholder.
///
/// Cover art in particular is frequently missing from the Cover Art Archive, and
/// manually-added items never have any, so the placeholder is a first-class state
/// rather than an error.
struct ArtworkView: View {
    let url: URL?
    let kind: MediaKind
    var width: CGFloat = 46

    private var height: CGFloat {
        // Albums are square; posters are 2:3.
        kind == .album ? width : width * 1.5
    }

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    case .failure, .empty:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Image(systemName: kind == .album ? "record.circle" : "film")
                .font(.system(size: width * 0.36))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Score

/// The derived 0–10 score, colour-coded by band.
struct ScoreBadge: View {
    let score: Double
    let sentiment: Sentiment
    var prominent: Bool = false

    private var tint: Color {
        switch sentiment {
        case .liked: return .green
        case .fine: return .orange
        case .disliked: return .red
        }
    }

    var body: some View {
        Text(String(format: "%.1f", score))
            .font(prominent ? .title2.bold().monospacedDigit() : .subheadline.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, prominent ? 12 : 7)
            .padding(.vertical, prominent ? 6 : 3)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

// MARK: - Rows

/// One row in a ranked list: position, art, title, score.
struct RankedEntryRow: View {
    let position: Int
    let entry: RankedEntry

    var body: some View {
        HStack(spacing: 12) {
            Text("\(position)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 26, alignment: .trailing)

            ArtworkView(url: entry.item?.artworkURL, kind: entry.item?.kind ?? .tvShow)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let subtitle = entry.item?.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !entry.notes.isEmpty {
                    Text(entry.notes)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            ScoreBadge(score: entry.score, sentiment: entry.sentiment)
        }
        .padding(.vertical, 2)
    }
}

/// One row of catalogue search results.
struct SearchResultRow: View {
    let result: SearchResult
    let alreadyRanked: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(
                url: result.artworkURLString.flatMap(URL.init(string:)),
                kind: result.kind
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if alreadyRanked {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Already ranked")
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Empty states

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
    }
}
