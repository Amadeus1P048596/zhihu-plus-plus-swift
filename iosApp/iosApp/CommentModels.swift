import CoreGraphics
import Foundation

struct CommentSessionID: Hashable, Codable {
    let rawValue: UUID

    init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

enum CommentSubjectDTO: Hashable {
    case answer(Int64)
    case article(Int64)
    case question(Int64)
    case pin(Int64)
    case segment(contentID: String, contentTypeRaw: String, segmentID: String)
}

enum CommentLevelKey: Hashable {
    case root
    case replies(rootCommentID: String)
}

struct CommentShareContextDTO: Hashable {
    let title: String
    let excerpt: String?
    let sourceURL: URL
}

struct CommentThreadRouteDTO: Hashable {
    let subject: CommentSubjectDTO
    let initialLevel: CommentLevelKey
    let shareContext: CommentShareContextDTO?

    init(
        subject: CommentSubjectDTO,
        initialLevel: CommentLevelKey = .root,
        shareContext: CommentShareContextDTO? = nil
    ) {
        self.subject = subject
        self.initialLevel = initialLevel
        self.shareContext = shareContext
    }
}

enum CommentSortDTO: String, CaseIterable, Hashable, Identifiable {
    case score
    case time

    var id: Self { self }

    var title: String {
        switch self {
        case .score: return "最热"
        case .time: return "最新"
        }
    }

    var queryValue: String {
        switch self {
        case .score: return "score"
        case .time: return "ts"
        }
    }
}

struct CommentPageAcceptanceKey: Hashable {
    let sessionID: CommentSessionID
    let level: CommentLevelKey
    let generation: UInt64
}

struct CommentAuthorDTO: Hashable {
    let memberID: String
    let urlToken: String
    let displayName: String
    let avatarURL: URL?

    var personRoute: PersonRoutePayload? {
        PersonRoutePayload(
            memberID: memberID,
            urlToken: urlToken,
            displayName: displayName,
            initialTab: .answers
        )
    }
}

enum CommentMediaKind: String, Hashable {
    case image
    case animatedImage
    case sticker
}

struct CommentMediaDTO: Hashable, Identifiable {
    let kind: CommentMediaKind
    let url: URL

    var id: String { "\(kind.rawValue):\(url.absoluteString)" }
}

struct CommentDTO: Hashable, Identifiable {
    let id: String
    let contentHTML: String
    let createdTimeSeconds: Int64
    let author: CommentAuthorDTO
    let replyToAuthor: CommentAuthorDTO?
    let isLiked: Bool
    let likeCount: Int
    let childCommentCount: Int
    let embeddedReplies: [CommentDTO]
    let media: [CommentMediaDTO]

    func replacingLikeState(isLiked: Bool, likeCount: Int) -> Self {
        Self(
            id: id,
            contentHTML: contentHTML,
            createdTimeSeconds: createdTimeSeconds,
            author: author,
            replyToAuthor: replyToAuthor,
            isLiked: isLiked,
            likeCount: max(0, likeCount),
            childCommentCount: childCommentCount,
            embeddedReplies: embeddedReplies,
            media: media
        )
    }

    func appendingEmbeddedReply(_ reply: CommentDTO, incrementingCount: Bool) -> Self {
        var replies = embeddedReplies.filter { $0.id != reply.id }
        replies.append(reply)
        return Self(
            id: id,
            contentHTML: contentHTML,
            createdTimeSeconds: createdTimeSeconds,
            author: author,
            replyToAuthor: replyToAuthor,
            isLiked: isLiked,
            likeCount: likeCount,
            childCommentCount: max(replies.count, childCommentCount + (incrementingCount ? 1 : 0)),
            embeddedReplies: replies,
            media: media
        )
    }
}

enum CommentInitialLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

enum CommentNextPageState: Equatable {
    case idle
    case loading
    case failed(String)
}

struct CommentLikeMutationDTO: Equatable {
    let operationID: UInt64
    let acceptanceKey: CommentPageAcceptanceKey
    let commentID: String
    let targetIsLiked: Bool
}

struct CommentPageState {
    var acceptanceKey: CommentPageAcceptanceKey
    var initialLoad: CommentInitialLoadState = .idle
    var nextPage: CommentNextPageState = .idle
    var isEnd = false
    var items: [CommentDTO] = []
    var nextURL: URL?
    var activeLikeMutation: CommentLikeMutationDTO?

    init(acceptanceKey: CommentPageAcceptanceKey) {
        self.acceptanceKey = acceptanceKey
    }
}

enum CommentSubmissionState: Equatable {
    case idle
    case submitting(operationID: UInt64)
    case failed(operationID: UInt64, message: String)
}

struct CommentComposerDraft: Equatable {
    var text = ""
    var imageData: Data?
    var replyTargetCommentID: String?
    var submissionState: CommentSubmissionState = .idle
}

struct CommentSubmissionSnapshotDTO: Equatable {
    let operationID: UInt64
    let acceptanceKey: CommentPageAcceptanceKey
    let subject: CommentSubjectDTO
    let level: CommentLevelKey
    let text: String
    let imageData: Data?
    let replyToCommentID: String?
}

struct CommentEmoji: Decodable, Identifiable, Hashable {
    let placeholder: String
    let staticImageURL: URL

    var id: String { placeholder }

    enum CodingKeys: String, CodingKey {
        case placeholder
        case staticImageURL = "static_image_url"
    }
}

enum CommentEmojiCatalog {
    private struct Catalog: Decodable {
        let stickers: [CommentEmoji]
    }

    static let variants: [CommentEmoji] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "CommentEmoticons"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [] }
        return catalog.stickers
    }()

    static let entries: [CommentEmoji] = {
        var seen = Set<String>()
        return variants.filter { seen.insert($0.placeholder).inserted }
    }()
    static let byPlaceholder = Dictionary(uniqueKeysWithValues: entries.map { ($0.placeholder, $0) })
    private static let byFilename = Dictionary(grouping: variants) { $0.staticImageURL.lastPathComponent }

    static func inlineImage(_ attributes: [String: String]) -> (text: String, url: URL?)? {
        let marker = attributes["data-zhihu-emoticon"]
        let label = attributes["alt"] ?? marker
        if let raw = attributes["src"], let url = URL(string: raw),
           let host = url.host?.lowercased(), host.hasSuffix(".zhimg.com"),
           let choices = byFilename[url.lastPathComponent],
           let emoji = choices.first(where: { $0.placeholder == label }) ?? choices.first {
            return (emoji.placeholder, emoji.staticImageURL)
        }
        let isSticker = attributes["class"]?.split(whereSeparator: \.isWhitespace).contains("sticker") == true
        guard let token = [marker, label].compactMap({ $0 }).first(where: { $0.hasPrefix("[") && $0.hasSuffix("]") }),
              marker != nil || isSticker else { return nil }
        return (token, byPlaceholder[token]?.staticImageURL)
    }

    // Plain-text copies keep the existing system emoji substitutions.
    private static let plainTextSymbols: [(placeholder: String, symbol: String)] = [
        ("[微笑]", "😊"),
        ("[大笑]", "😄"),
        ("[笑哭]", "😂"),
        ("[飙泪笑]", "🤣"),
        ("[害羞]", "☺️"),
        ("[捂脸]", "🤦"),
        ("[捂嘴]", "🤭"),
        ("[思考]", "🤔"),
        ("[好奇]", "🧐"),
        ("[酷]", "😎"),
        ("[白眼]", "🙄"),
        ("[惊讶]", "😮"),
        ("[流泪]", "😢"),
        ("[大哭]", "😭"),
        ("[生气]", "😠"),
        ("[发火]", "🤬"),
        ("[调皮]", "😜"),
        ("[尴尬]", "😅"),
        ("[可怜]", "🥺"),
        ("[口罩]", "😷"),
        ("[爱]", "😍"),
        ("[红心]", "❤️"),
        ("[赞]", "👍"),
        ("[赞同]", "👍"),
        ("[握手]", "🤝"),
        ("[感谢]", "🙏"),
        ("[拜托]", "🙏"),
        ("[耶]", "✌️"),
        ("[吃瓜]", "🍉"),
        ("[柠檬]", "🍋"),
        ("[蹲]", "🧎"),
        ("[潜水]", "🤿"),
        ("[嘘]", "🤫"),
        ("[发呆]", "😶"),
        ("[魔性笑]", "😆"),
        ("[开心]", "🥳"),
    ]

    static func renderedText(_ source: String) -> String {
        plainTextSymbols.reduce(source) { text, entry in
            text.replacingOccurrences(of: entry.placeholder, with: entry.symbol)
        }
    }
}

struct CommentScrollAnchor: Hashable {
    let commentID: String
    let offsetFromViewportTopPoints: CGFloat
}

struct CommentRestorationContext {
    let sessionID: CommentSessionID
    let level: CommentLevelKey
    let rootSort: CommentSortDTO
    let rootAnchor: CommentScrollAnchor?
    let replyAnchors: [String: CommentScrollAnchor]
    let activeDraft: CommentComposerDraft
}

enum CommentAnchorRestorationResult: Equatable {
    case restored(CommentScrollAnchor)
    case noAnchor
    case missingAnchor(CommentScrollAnchor)
}

struct CommentUserMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

struct CommentMediaGalleryDestination: Identifiable, Equatable {
    let id = UUID()
    let urls: [URL]
    let initialIndex: Int

    init?(media: [CommentMediaDTO], selectedID: CommentMediaDTO.ID) {
        let urls = media.map(\.url)
        guard !urls.isEmpty,
              let initialIndex = media.firstIndex(where: { $0.id == selectedID })
        else { return nil }
        self.urls = urls
        self.initialIndex = initialIndex
    }
}
