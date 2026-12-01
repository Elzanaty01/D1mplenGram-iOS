import Foundation
import UIKit
import AVFoundation
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import UndoUI
import PromptUI
import SaveToCameraRoll
import LocalMediaResources
import SGSettingsUI
import SGSimpleSettings

// MARK: - Floating Button View

final class D1mplenChatButtonView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let iconView = UIImageView()
    private let activeDot = UIView()
    private let button = UIButton(type: .custom)
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = false
        self.layer.shadowColor = UIColor.black.cgColor
        self.layer.shadowOpacity = 0.22
        self.layer.shadowRadius = 6.0
        self.layer.shadowOffset = CGSize(width: 0.0, height: 2.0)

        self.blurView.clipsToBounds = true
        self.blurView.layer.borderWidth = 0.6
        self.blurView.isUserInteractionEnabled = false
        self.addSubview(self.blurView)

        self.iconView.contentMode = .scaleAspectFit
        self.iconView.image = UIImage(systemName: "crown.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.0, weight: .semibold))
        self.iconView.tintColor = UIColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1.0)
        self.iconView.isUserInteractionEnabled = false
        self.addSubview(self.iconView)

        self.activeDot.backgroundColor = UIColor(red: 0.2, green: 0.84, blue: 0.48, alpha: 1.0)
        self.activeDot.layer.borderColor = UIColor.white.cgColor
        self.activeDot.layer.borderWidth = 1.5
        self.activeDot.isHidden = true
        self.activeDot.isUserInteractionEnabled = false
        self.addSubview(self.activeDot)

        self.button.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
        self.addSubview(self.button)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func buttonPressed() {
        UIView.animate(withDuration: 0.1, animations: {
            self.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }, completion: { _ in
            UIView.animate(withDuration: 0.15) {
                self.transform = .identity
            }
        })
        self.onTap?()
    }

    func update(theme: PresentationTheme, active: Bool) {
        self.blurView.effect = UIBlurEffect(style: theme.overallDarkAppearance ? .systemThinMaterialDark : .systemThinMaterialLight)
        self.blurView.layer.borderColor = UIColor(red: 1.0, green: 0.84, blue: 0.0, alpha: active ? 0.7 : 0.25).cgColor
        self.iconView.tintColor = active ? UIColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1.0) : (theme.overallDarkAppearance ? UIColor(red: 1.0, green: 0.85, blue: 0.35, alpha: 0.9) : UIColor(red: 0.82, green: 0.65, blue: 0.05, alpha: 1.0))
        self.activeDot.isHidden = !active
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(self.bounds.width, self.bounds.height)
        self.blurView.frame = self.bounds
        self.blurView.layer.cornerRadius = side / 2.0
        self.button.frame = self.bounds
        self.iconView.frame = self.bounds.insetBy(dx: 10.0, dy: 10.0)
        let dotSize: CGFloat = 10.0
        self.activeDot.frame = CGRect(x: self.bounds.width - dotSize - 2.0, y: 2.0, width: dotSize, height: dotSize)
        self.activeDot.layer.cornerRadius = dotSize / 2.0
    }
}

// MARK: - Runtime Manager

final class D1mplenChatToolsManager {
    static let shared = D1mplenChatToolsManager()

    private struct FakeStatusState {
        var timer: SwiftSignalKit.Timer
        var endTime: Double
        var kind: D1mplenFakeActivityKind
    }

    private struct MassReactionState {
        var timer: SwiftSignalKit.Timer
        var ids: [EngineMessage.Id]
        var index: Int
        var emoji: String
        var context: AccountContext
        var peerId: EnginePeer.Id
        var onDone: ((Int) -> Void)?
    }

    private var fakeStatuses: [EnginePeer.Id: FakeStatusState] = [:]
    private var massReactions: [EnginePeer.Id: MassReactionState] = [:]

    private init() {}

    func hasActiveTask(for peerId: EnginePeer.Id) -> Bool {
        return self.fakeStatuses[peerId] != nil || self.massReactions[peerId] != nil
    }

    func isFakeStatusActive(for peerId: EnginePeer.Id) -> Bool {
        return self.fakeStatuses[peerId] != nil
    }

    func isMassReactionActive(for peerId: EnginePeer.Id) -> Bool {
        return self.massReactions[peerId] != nil
    }

    func startFakeStatus(
        context: AccountContext,
        peerId: EnginePeer.Id,
        threadId: Int64?,
        kind: D1mplenFakeActivityKind,
        durationSeconds: Int,
        onFinish: @escaping () -> Void
    ) {
        self.stopFakeStatus(context: context, peerId: peerId, threadId: threadId, sendCancel: false)
        let clamped = max(2, min(1800, durationSeconds))
        let endTime = CFAbsoluteTimeGetCurrent() + Double(clamped)
        let _ = d1mplenSendFakeActivity(account: context.account, peerId: peerId, threadId: threadId, kind: kind).startStandalone()

        let timer = SwiftSignalKit.Timer(timeout: 4.0, repeat: true, completion: { [weak self] in
            guard let self else {
                return
            }
            if CFAbsoluteTimeGetCurrent() >= endTime {
                self.stopFakeStatus(context: context, peerId: peerId, threadId: threadId, sendCancel: true)
                onFinish()
                return
            }
            let _ = d1mplenSendFakeActivity(account: context.account, peerId: peerId, threadId: threadId, kind: kind).startStandalone()
        }, queue: Queue.mainQueue())

        self.fakeStatuses[peerId] = FakeStatusState(timer: timer, endTime: endTime, kind: kind)
        timer.start()
    }

    func stopFakeStatus(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64?, sendCancel: Bool = true) {
        if let existing = self.fakeStatuses.removeValue(forKey: peerId) {
            existing.timer.invalidate()
        }
        if sendCancel {
            let _ = d1mplenSendFakeActivity(account: context.account, peerId: peerId, threadId: threadId, kind: .cancel).startStandalone()
        }
    }

    func startMassReactions(
        context: AccountContext,
        peerId: EnginePeer.Id,
        filter: D1mplenRecentMessageFilter,
        limit: Int,
        emoji: String,
        onStarted: @escaping (Int) -> Void,
        onDone: @escaping (Int) -> Void
    ) {
        self.stopMassReactions(for: peerId)
        let clamped = max(1, min(200, limit))
        let _ = (d1mplenRecentMessageIds(account: context.account, peerId: peerId, filter: filter, limit: clamped)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] ids in
            guard let self else {
                return
            }
            guard !ids.isEmpty else {
                onDone(0)
                return
            }
            onStarted(ids.count)
            self.runReactionStep(context: context, peerId: peerId, ids: ids, emoji: emoji, onDone: onDone)
        })
    }

    private func runReactionStep(
        context: AccountContext,
        peerId: EnginePeer.Id,
        ids: [EngineMessage.Id],
        emoji: String,
        onDone: @escaping (Int) -> Void
    ) {
        let timer = SwiftSignalKit.Timer(timeout: 0.45, repeat: true, completion: { [weak self] in
            guard let self, var state = self.massReactions[peerId] else {
                return
            }
            if state.index >= state.ids.count {
                let count = state.ids.count
                state.timer.invalidate()
                self.massReactions.removeValue(forKey: peerId)
                state.onDone?(count)
                return
            }
            let messageId = state.ids[state.index]
            state.index += 1
            self.massReactions[peerId] = state
            let _ = updateMessageReactionsInteractively(
                account: state.context.account,
                messageIds: [messageId],
                reactions: [.builtin(state.emoji)],
                isLarge: false,
                storeAsRecentlyUsed: false,
                add: true
            ).startStandalone()
        }, queue: Queue.mainQueue())

        let initialState = MassReactionState(
            timer: timer,
            ids: ids,
            index: 1,
            emoji: emoji,
            context: context,
            peerId: peerId,
            onDone: onDone
        )
        self.massReactions[peerId] = initialState
        let _ = updateMessageReactionsInteractively(
            account: context.account,
            messageIds: [ids[0]],
            reactions: [.builtin(emoji)],
            isLarge: false,
            storeAsRecentlyUsed: false,
            add: true
        ).startStandalone()
        timer.start()
    }

    func stopMassReactions(for peerId: EnginePeer.Id) {
        if let state = self.massReactions.removeValue(forKey: peerId) {
            state.timer.invalidate()
        }
    }

    func sendAnimatedMessage(
        context: AccountContext,
        peerId: EnginePeer.Id,
        threadId: Int64?,
        silent: Bool,
        frames: [String],
        interval: Double = 0.95,
        onComplete: ((Bool) -> Void)? = nil
    ) {
        var deduped: [String] = []
        for f in frames.map({ $0.trimmingCharacters(in: .newlines) }).filter({ !$0.isEmpty }) {
            if deduped.last != f {
                deduped.append(f)
            }
        }
        guard let firstFrame = deduped.first else {
            onComplete?(false)
            return
        }
        var attributes: [EngineMessage.Attribute] = []
        if silent {
            attributes.append(NotificationInfoMessageAttribute(flags: .muted))
        }
        let message: EnqueueMessage = .message(
            text: firstFrame,
            attributes: attributes,
            inlineStickers: [:],
            mediaReference: nil,
            threadId: threadId,
            replyToMessageId: nil,
            replyToStoryId: nil,
            localGroupingKey: nil,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        )
        let _ = (enqueueMessages(account: context.account, peerId: peerId, messages: [message])
        |> mapToSignal { localIds -> Signal<EngineMessage.Id?, NoError> in
            guard let localId = localIds.first ?? nil else {
                return .single(nil)
            }
            return d1mplenWaitForCloudMessageId(
                account: context.account,
                peerId: peerId,
                localId: localId,
                matchText: firstFrame,
                timeout: 25.0
            )
        }
        |> deliverOnMainQueue).startStandalone(next: { cloudId in
            guard let cloudId else {
                onComplete?(false)
                return
            }
            let remaining = Array(deduped.dropFirst())
            guard !remaining.isEmpty else {
                onComplete?(true)
                return
            }
            func applyFrame(at idx: Int) {
                guard idx < remaining.count else {
                    onComplete?(true)
                    return
                }
                let text = remaining[idx]
                let _ = (context.engine.messages.requestEditMessage(
                    messageId: cloudId,
                    text: text,
                    media: .keep,
                    entities: nil,
                    richText: nil,
                    inlineStickers: [:],
                    webpagePreviewAttribute: nil,
                    invertMediaAttribute: nil,
                    disableUrlPreview: false,
                    scheduleInfoAttribute: nil
                )
                |> `catch` { _ -> Signal<RequestEditMessageResult, NoError> in
                    return .complete()
                }
                |> deliverOnMainQueue).startStandalone(next: { _ in }, completed: {
                    Queue.mainQueue().after(interval) {
                        applyFrame(at: idx + 1)
                    }
                })
            }
            Queue.mainQueue().after(interval) {
                applyFrame(at: 0)
            }
        })
    }

    static func parseMarkdownBold(_ input: String) -> (text: String, entities: [MessageTextEntity]) {
        var cleanText = ""
        var entities: [MessageTextEntity] = []
        var index = input.startIndex

        while index < input.endIndex {
            if input[index...].hasPrefix("**") {
                let afterStart = input.index(index, offsetBy: 2)
                if let endRange = input[afterStart...].range(of: "**") {
                    let boldContent = String(input[afterStart..<endRange.lowerBound])
                    let startUtf16 = (cleanText as NSString).length
                    cleanText.append(boldContent)
                    let endUtf16 = (cleanText as NSString).length
                    entities.append(MessageTextEntity(range: startUtf16 ..< endUtf16, type: .Bold))
                    index = endRange.upperBound
                    continue
                }
            }
            cleanText.append(input[index])
            index = input.index(after: index)
        }

        return (cleanText, entities)
    }

    func sendPlainMessage(
        context: AccountContext,
        peerId: EnginePeer.Id,
        threadId: Int64?,
        text: String
    ) {
        let (cleanText, entities) = Self.parseMarkdownBold(text)
        var attributes: [EngineMessage.Attribute] = []
        if !entities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: entities))
        }
        let message: EnqueueMessage = .message(
            text: cleanText,
            attributes: attributes,
            inlineStickers: [:],
            mediaReference: nil,
            threadId: threadId,
            replyToMessageId: nil,
            replyToStoryId: nil,
            localGroupingKey: nil,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        )
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [message]).startStandalone()
    }

    func sendSelfDestructMessage(
        context: AccountContext,
        peerId: EnginePeer.Id,
        threadId: Int64?,
        silent: Bool,
        text: String,
        seconds: Int,
        onScheduled: ((Bool) -> Void)? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onScheduled?(false)
            return
        }
        let delaySeconds = Double(max(1, min(86400, seconds)))
        var attributes: [EngineMessage.Attribute] = []
        if silent {
            attributes.append(NotificationInfoMessageAttribute(flags: .muted))
        }
        let message: EnqueueMessage = .message(
            text: trimmed,
            attributes: attributes,
            inlineStickers: [:],
            mediaReference: nil,
            threadId: threadId,
            replyToMessageId: nil,
            replyToStoryId: nil,
            localGroupingKey: nil,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        )
        let _ = (enqueueMessages(account: context.account, peerId: peerId, messages: [message])
        |> mapToSignal { localIds -> Signal<EngineMessage.Id?, NoError> in
            guard let localId = localIds.first ?? nil else {
                return .single(nil)
            }
            return d1mplenWaitForCloudMessageId(
                account: context.account,
                peerId: peerId,
                localId: localId,
                matchText: trimmed,
                timeout: 25.0
            )
        }
        |> deliverOnMainQueue).startStandalone(next: { cloudId in
            guard let cloudId else {
                onScheduled?(false)
                return
            }
            onScheduled?(true)
            Queue.mainQueue().after(delaySeconds) {
                let _ = context.engine.messages.deleteMessagesInteractively(messageIds: [cloudId], type: .forEveryone).startStandalone()
            }
        })
    }

    func cleanMyRecentMessages(
        context: AccountContext,
        peerId: EnginePeer.Id,
        count: Int,
        completion: @escaping (Int) -> Void
    ) {
        let clamped = max(1, min(100, count))
        let _ = (d1mplenRecentMessageIds(account: context.account, peerId: peerId, filter: .outgoing, limit: clamped)
        |> mapToSignal { ids -> Signal<Int, NoError> in
            guard !ids.isEmpty else {
                return .single(0)
            }
            return context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone)
            |> map { _ -> Int in ids.count }
            |> then(.single(ids.count))
            |> take(1)
        }
        |> deliverOnMainQueue).startStandalone(next: { deleted in
            completion(deleted)
        })
    }

    // MARK: - Frame Builders & Text Stylers

    static func typewriterFrames(for finalText: String) -> [String] {
        let words = finalText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
        guard words.count > 1 else {
            return [finalText]
        }
        let maxSteps = 12
        let groupSize = max(1, Int(ceil(Double(words.count) / Double(maxSteps))))
        var frames: [String] = []
        var idx = groupSize
        while idx < words.count {
            frames.append(words.prefix(idx).joined(separator: " ") + " ▌")
            idx += groupSize
        }
        frames.append(finalText)
        return frames
    }

    static func loadingFrames(for finalText: String) -> [String] {
        return [
            "⏳ Loading… [░░░░░] 15%",
            "⏳ Loading… [██░░░] 45%",
            "⏳ Loading… [████░] 80%",
            "✅ Done 100%\n\n\(finalText)"
        ]
    }

    static func heartFrames(for finalText: String) -> [String] {
        return [
            "🤍 ...",
            "❤️ ...",
            "💓 ...",
            "💘 \(finalText)"
        ]
    }

    static func hackFrames(for finalText: String) -> [String] {
        return [
            "🟢 [DECRYPTING 01001101] ░░░",
            "🟢 0x7F #$@!*&^ ~~~",
            "🟢 DECRYPTING CHANNEL...",
            "🟢 DATA RESTORED:",
            finalText
        ]
    }

    static func waveFrames(for finalText: String) -> [String] {
        return [
            "🌊 ~ ✦ . . . ✦ ~",
            "🌊 ~~ ✦ . \(finalText.prefix(4)) . ✦ ~~",
            "🌊 ~~~ ✦ \(finalText) ✦ ~~~",
            "✨ \(finalText) ✨"
        ]
    }

    static func rainbowHeartFrames(for finalText: String) -> [String] {
        return [
            "🤍 ─── 🤍",
            "💛 ─── 💛",
            "🧡 ─── 🧡",
            "❤️ ─── ❤️",
            "💜 ─── 💜",
            "💙 ─── 💙",
            "🌈 \(finalText) 💖"
        ]
    }

    static func brickLoadingFrames(for finalText: String) -> [String] {
        return [
            "🧱 System loading... [■□□□□] 20%",
            "🧱 System loading... [■■■□□] 60%",
            "🧱 System loading... [■■■■□] 85%",
            "✅ Access granted 100%\n\n\(finalText)"
        ]
    }

    static func explosionFrames(for finalText: String) -> [String] {
        return [
            "💣 Timer started: 3...",
            "🧨 Detonation in: 2...",
            "🔥 Ready: 1...",
            "💥 BOOM! 💥\n\n\(finalText)"
        ]
    }

    static func neonSignFrames(for finalText: String) -> [String] {
        return [
            "💡 [ Neon Off ]",
            "⚡ [ Flickering... ]",
            "🌟 [ NEON ON ]",
            "✨ \(finalText) ✨"
        ]
    }

    static func flipTextFrames(for finalText: String) -> [String] {
        return [
            "🔒 Transmitting secret packet...",
            "🔄 Rotating encryption key...",
            "🔓 Packet decrypted:\n\n\(finalText)"
        ]
    }

    static func alternatingCase(_ text: String) -> String {
        var upper = true
        var result = ""
        for ch in text {
            if ch.isLetter {
                result.append(upper ? ch.uppercased() : ch.lowercased())
                upper.toggle()
            } else {
                result.append(ch)
            }
        }
        return result
    }

    static func spacedText(_ text: String) -> String {
        return text.map { String($0) }.joined(separator: " ")
    }

    static func wordSpoilerEntities(for text: String) -> [MessageTextEntity] {
        var entities: [MessageTextEntity] = []
        var currentStart: String.Index?
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            let isWs = ch.isWhitespace || ch.isNewline
            if !isWs && currentStart == nil {
                currentStart = idx
            } else if isWs, let start = currentStart {
                let nsRange = NSRange(start ..< idx, in: text)
                if nsRange.length > 0 {
                    entities.append(MessageTextEntity(range: nsRange.location ..< (nsRange.location + nsRange.length), type: .Spoiler))
                }
                currentStart = nil
            }
            idx = text.index(after: idx)
        }
        if let start = currentStart {
            let nsRange = NSRange(start ..< text.endIndex, in: text)
            if nsRange.length > 0 {
                entities.append(MessageTextEntity(range: nsRange.location ..< (nsRange.location + nsRange.length), type: .Spoiler))
            }
        }
        return entities
    }

    static func parseDurationSeconds(_ input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasSuffix("m") || trimmed.hasSuffix("м") || trimmed.hasSuffix("мин") {
            let digits = trimmed.prefix(while: { $0.isNumber })
            if let mins = Int(digits), mins > 0 {
                return mins * 60
            }
        }
        let digits = trimmed.prefix(while: { $0.isNumber })
        return Int(digits)
    }
}

// MARK: - Chat Video -> Round Video Exporter

func d1mplenConvertMessageVideoToRound(
    context: AccountContext,
    message: EngineMessage,
    file: TelegramMediaFile,
    targetPeerId: EnginePeer.Id,
    targetThreadId: Int64?,
    silentPosting: Bool,
    presentOverlay: @escaping (ViewController) -> Void,
    pushController: @escaping (ViewController) -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    presentOverlay(
        UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: "Preparing video message…", timeout: 2.0, customUndoText: nil),
            elevatedLayout: false,
            action: { _ in return false }
        )
    )

    let mediaRef = FileMediaReference.message(message: MessageReference(message._asMessage()), media: file).abstract
    let _ = (fetchMediaData(context: context, userLocation: .peer(message.id.peerId), mediaReference: mediaRef)
    |> mapToSignal { state, _ -> Signal<String, NoError> in
        if case let .data(data) = state, data.isComplete {
            return .single(data.path)
        }
        return .complete()
    }
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { path in
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let sourceCopyURL = tempDir.appendingPathComponent("d1mplen-src-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: sourceCopyURL)
        do {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: sourceCopyURL)
        } catch {
            presentOverlay(
                UndoOverlayController(
                    presentationData: presentationData,
                    content: .info(title: nil, text: "Failed to read video file", timeout: 2.5, customUndoText: nil),
                    elevatedLayout: false,
                    action: { _ in return false }
                )
            )
            return
        }

        let editor = ayuGramRoundVideoEditorController(context: context, videoURL: sourceCopyURL, completion: { selection in
            d1mplenExportAndSendRoundVideo(
                context: context,
                selection: selection,
                tempSourceURL: sourceCopyURL,
                targetPeerId: targetPeerId,
                targetThreadId: targetThreadId,
                silentPosting: silentPosting,
                presentOverlay: presentOverlay
            )
        })
        pushController(editor)
    })
}

private func d1mplenExportAndSendRoundVideo(
    context: AccountContext,
    selection: AyuGramRoundVideoURLSelection,
    tempSourceURL: URL,
    targetPeerId: EnginePeer.Id,
    targetThreadId: Int64?,
    silentPosting: Bool,
    presentOverlay: @escaping (ViewController) -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    presentOverlay(
        UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: "Encoding 384×384 video message…", timeout: 3.0, customUndoText: nil),
            elevatedLayout: false,
            action: { _ in return false }
        )
    )

    let asset = AVURLAsset(url: selection.videoURL)
    asset.loadValuesAsynchronously(forKeys: ["tracks", "duration"]) {
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            try? FileManager.default.removeItem(at: tempSourceURL)
            return
        }

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            try? FileManager.default.removeItem(at: tempSourceURL)
            return
        }

        let totalDuration = max(0.5, asset.duration.seconds)
        let startSec = max(0.0, min(selection.start, max(0.0, totalDuration - 0.5)))
        let trimDuration = max(0.5, min(selection.duration, totalDuration - startSec))
        let timeRange = CMTimeRange(
            start: CMTime(seconds: startSec, preferredTimescale: 600),
            duration: CMTime(seconds: trimDuration, preferredTimescale: 600)
        )

        do {
            try compVideoTrack.insertTimeRange(timeRange, of: videoTrack, at: .zero)
        } catch {
            try? FileManager.default.removeItem(at: tempSourceURL)
            return
        }

        if let audioTrack = asset.tracks(withMediaType: .audio).first,
           let compAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? compAudioTrack.insertTimeRange(timeRange, of: audioTrack, at: .zero)
        }

        let naturalRect = CGRect(origin: .zero, size: videoTrack.naturalSize)
        let transformedRect = naturalRect.applying(videoTrack.preferredTransform)
        let renderSide: CGFloat = 384.0
        let cropSide = max(1.0, min(selection.cropRect.width, selection.cropRect.height))
        let scale = renderSide / cropSide

        var transform = videoTrack.preferredTransform
        transform = transform.concatenating(CGAffineTransform(translationX: -transformedRect.origin.x, y: -transformedRect.origin.y))
        transform = transform.concatenating(CGAffineTransform(translationX: -selection.cropRect.origin.x, y: -selection.cropRect.origin.y))
        transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)
        layerInstruction.setTransform(transform, at: .zero)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: trimDuration, preferredTimescale: 600))
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = [instruction]
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.renderSize = CGSize(width: renderSide, height: renderSide)

        let exportURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("d1mplen-round-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: exportURL)

        let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
            ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetMediumQuality)
        guard let exportSession else {
            try? FileManager.default.removeItem(at: tempSourceURL)
            return
        }
        exportSession.outputURL = exportURL
        exportSession.outputFileType = .mp4
        exportSession.videoComposition = videoComposition
        exportSession.shouldOptimizeForNetworkUse = true

        exportSession.exportAsynchronously {
            try? FileManager.default.removeItem(at: tempSourceURL)
            DispatchQueue.main.async {
                guard exportSession.status == .completed else {
                    try? FileManager.default.removeItem(at: exportURL)
                    presentOverlay(
                        UndoOverlayController(
                            presentationData: presentationData,
                            content: .info(title: nil, text: "Failed to convert video message", timeout: 2.5, customUndoText: nil),
                            elevatedLayout: false,
                            action: { _ in return false }
                        )
                    )
                    return
                }

                let fileSize = (try? FileManager.default.attributesOfItem(atPath: exportURL.path)[.size] as? NSNumber)?.int64Value
                let videoResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                context.engine.resources.moveResourceData(id: EngineMediaResource.Id(videoResource.id), fromTempPath: exportURL.path)

                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                if let thumbnail = selection.thumbnail {
                    let thumbnailSize = CGSize(width: 320.0, height: 320.0)
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1.0
                    let scaled = UIGraphicsImageRenderer(size: thumbnailSize, format: format).image { _ in
                        thumbnail.draw(in: CGRect(origin: .zero, size: thumbnailSize))
                    }
                    if let data = scaled.jpegData(compressionQuality: 0.5) {
                        let thumbResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                        context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbResource.id), data: data)
                        previewRepresentations.append(TelegramMediaImageRepresentation(
                            dimensions: PixelDimensions(thumbnailSize),
                            resource: thumbResource,
                            progressiveSizes: [],
                            immediateThumbnailData: nil,
                            hasVideo: false,
                            isPersonal: false
                        ))
                    }
                }

                let media = TelegramMediaFile(
                    fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
                    partialReference: nil,
                    resource: videoResource,
                    previewRepresentations: previewRepresentations,
                    videoThumbnails: [],
                    immediateThumbnailData: nil,
                    mimeType: "video/mp4",
                    size: fileSize,
                    attributes: [
                        .FileName(fileName: "round.mp4"),
                        .Video(
                            duration: trimDuration,
                            size: PixelDimensions(width: Int32(renderSide), height: Int32(renderSide)),
                            flags: [.instantRoundVideo],
                            preloadSize: nil,
                            coverTime: nil,
                            videoCodec: nil
                        )
                    ],
                    alternativeRepresentations: []
                )

                var attributes: [EngineMessage.Attribute] = []
                if silentPosting {
                    attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                }
                let roundMsg: EnqueueMessage = .message(
                    text: "",
                    attributes: attributes,
                    inlineStickers: [:],
                    mediaReference: .standalone(media: media),
                    threadId: targetThreadId,
                    replyToMessageId: nil,
                    replyToStoryId: nil,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                )
                let _ = enqueueMessages(account: context.account, peerId: targetPeerId, messages: [roundMsg]).startStandalone()
            }
        }
    }
}

// MARK: - ChatControllerImpl Hub & Commands

extension ChatControllerImpl {
    func d1mplenShowToast(_ text: String, isSuccess: Bool = true) {
        self.chatDisplayNode.d1mplenRefreshButton()
        let data = self.presentationData
        let content: UndoOverlayContent = isSuccess
            ? .succeed(text: text, timeout: 2.5, customUndoText: nil)
            : .info(title: nil, text: text, timeout: 2.5, customUndoText: nil)
        self.present(
            UndoOverlayController(presentationData: data, content: content, elevatedLayout: false, action: { _ in return false }),
            in: .current
        )
    }

    func d1mplenPresentChatTools() {
        guard case let .peer(peerId) = self.chatLocation else {
            return
        }
        let extra = AyuGramSettings.shared.extra
        let data = self.presentationData
        let rawPeerId = peerId.toInt64()
        let rawPeer = self.presentationInterfaceState.renderedPeer?.peer
        let enginePeer = rawPeer.map(EnginePeer.init)
        let isUserPeer = (rawPeer as? TelegramUser)?.botInfo == nil && (rawPeer is TelegramUser) && peerId != self.context.account.peerId
        let displayName = enginePeer?.debugDisplayTitle ?? "Contact"
        let username = enginePeer?.addressName
        let threadId = self.chatLocation.threadId
        let silent = self.presentationInterfaceState.interfaceState.silentPosting
        let manager = D1mplenChatToolsManager.shared

        let sheet = ActionSheetController(presentationData: data)
        var mainItems: [ActionSheetItem] = []

        if isUserPeer {
            let isTracked = D1mplenTrackerStore.shared.isTracked(rawPeerId)
            if isTracked {
                mainItems.append(ActionSheetButtonItem(title: "📡 Tracking Active · Analytics", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentTrackingOptions(peerId: peerId, displayName: displayName, username: username)
                }))
            } else {
                mainItems.append(ActionSheetButtonItem(title: "📡 Start Tracking Contact", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    D1mplenTrackerStore.shared.addOrUpdateContact(peerId: rawPeerId, displayName: displayName, username: username)
                    self.d1mplenShowToast("Contact added to Pip Radar")
                    self.chatDisplayNode.d1mplenRefreshButton()
                }))
            }

            let contact = D1mplenTrackerStore.shared.contact(for: rawPeerId)
            let isAiActive = contact?.aiAutoReplyEnabled ?? false
            let delay = contact?.aiAutoReplyDelaySeconds ?? 10
            let aiBtnTitle = isAiActive ? "🤖 AI Auto-Reply: ON (\(delay)s) — Turn Off" : "🤖 Enable AI Auto-Reply for Chat"
            mainItems.append(ActionSheetButtonItem(title: aiBtnTitle, color: isAiActive ? .destructive : .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                if !D1mplenTrackerStore.shared.isTracked(rawPeerId) {
                    D1mplenTrackerStore.shared.addOrUpdateContact(peerId: rawPeerId, displayName: displayName, username: username)
                }
                let nextActive = !isAiActive
                D1mplenTrackerStore.shared.updateAiSettings(for: rawPeerId, enabled: nextActive, delaySeconds: delay)
                self.d1mplenShowToast(nextActive ? "🤖 AI Auto-Reply enabled for this chat" : "AI Auto-Reply disabled")
            }))

            let isPhantomBlocked = D1mplenTrackerStore.shared.isPhantomBlocked(rawPeerId)
            let phantomBtnTitle = isPhantomBlocked ? "👻 Phantom Block: ON (Disable)" : "👻 Phantom Block (Auto-Delete Both)"
            mainItems.append(ActionSheetButtonItem(title: phantomBtnTitle, color: isPhantomBlocked ? .destructive : .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                let newBlocked = D1mplenTrackerStore.shared.togglePhantomBlock(peerId: rawPeerId, displayName: displayName, username: username)
                if newBlocked {
                    self.d1mplenShowToast("👻 Phantom Block ON. All new messages will be auto-deleted for both sides!")
                } else {
                    self.d1mplenShowToast("Phantom Block disabled")
                }
            }))
        }

        if extra.d1mplenFakeStatusEnabled {
            if manager.isFakeStatusActive(for: peerId) {
                mainItems.append(ActionSheetButtonItem(title: "⏹ Stop Fake Status", color: .destructive, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    manager.stopFakeStatus(context: self.context, peerId: peerId, threadId: threadId)
                    self.d1mplenShowToast("Fake status stopped")
                }))
            } else {
                mainItems.append(ActionSheetButtonItem(title: "🎭 Fake Status (Typing / Video / Voice)", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentFakeStatusPicker(peerId: peerId, threadId: threadId)
                }))
            }
        }

        if extra.d1mplenMassReactionsEnabled {
            if manager.isMassReactionActive(for: peerId) {
                mainItems.append(ActionSheetButtonItem(title: "⏹ Stop Mass Reactions", color: .destructive, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    manager.stopMassReactions(for: peerId)
                    self.d1mplenShowToast("Mass reactions stopped")
                }))
            } else {
                mainItems.append(ActionSheetButtonItem(title: "❤️ Mass React to Last N Messages", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentMassReactionsFilter(peerId: peerId)
                }))
            }
        }

        if extra.d1mplenTextAnimEnabled {
            mainItems.append(ActionSheetButtonItem(title: "✨ Animated Text Send", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentAnimationPicker(peerId: peerId, threadId: threadId, silent: silent)
            }))
            mainItems.append(ActionSheetButtonItem(title: "🔤 Text Styles (AlTeRnAtInG / Spoiler)", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentTextStyler(peerId: peerId, threadId: threadId, silent: silent)
            }))
        }

        if extra.d1mplenSendWhenOnlineEnabled && isUserPeer {
            let queuedCount = D1mplenTrackerStore.shared.queuedMessages(for: rawPeerId).count
            let queueSuffix = queuedCount > 0 ? " (\(queuedCount) queued)" : ""
            mainItems.append(ActionSheetButtonItem(title: "🕒 Send When Online\(queueSuffix)", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPromptSendWhenOnline(peerId: peerId, displayName: displayName, username: username, silent: silent)
            }))
        }

        if extra.d1mplenSelfDestructEnabled {
            mainItems.append(ActionSheetButtonItem(title: "💣 Self-Destructing Message", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentSelfDestructPicker(peerId: peerId, threadId: threadId, silent: silent)
            }))
        }

        if extra.d1mplenCleanMyMessagesEnabled {
            mainItems.append(ActionSheetButtonItem(title: "🧹 Purge My Last N Messages", color: .destructive, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentCleanCountPicker(peerId: peerId)
            }))
        }

        mainItems.append(ActionSheetButtonItem(title: "🎲 Randomizer (Coin, Yes/No, Number)", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            self?.d1mplenPresentMiniGames(peerId: peerId, threadId: threadId)
        }))

        mainItems.append(ActionSheetButtonItem(title: "🧠 AI Semantic Chat Search", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            self.push(pipSemanticChatFinderController(context: self.context))
        }))

        let settingsGroup = ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: "⚙️ Pip Tools Settings", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                self.push(d1mplenGramSettingsScreen(context: self.context))
            })
        ])

        var groups: [ActionSheetItemGroup] = []
        if !mainItems.isEmpty {
            groups.append(ActionSheetItemGroup(items: mainItems))
        }
        groups.append(settingsGroup)
        groups.append(ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
            })
        ]))
        sheet.setItemGroups(groups)
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentTrackingOptions(peerId: EnginePeer.Id, displayName: String, username: String?) {
        let data = self.presentationData
        let sheet = ActionSheetController(presentationData: data)
        let rawId = peerId.toInt64()
        let isPhantomBlocked = D1mplenTrackerStore.shared.isPhantomBlocked(rawId)
        let phantomTitle = isPhantomBlocked ? "👻 Phantom Block: ON (Disable)" : "👻 Enable Phantom Block (Auto-Delete)"

        sheet.setItemGroups([
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: "📊 Open Analytics", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    D1mplenTrackerStore.shared.addOrUpdateContact(peerId: peerId.toInt64(), displayName: displayName, username: username)
                    self.push(d1mplenContactStatsScreen(context: self.context, peerId: peerId))
                }),
                ActionSheetButtonItem(title: phantomTitle, color: isPhantomBlocked ? .destructive : .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    guard let self else { return }
                    let newBlocked = D1mplenTrackerStore.shared.togglePhantomBlock(peerId: rawId, displayName: displayName, username: username)
                    if newBlocked {
                        self.d1mplenShowToast("👻 Phantom Block ON. All new messages will be auto-deleted for both sides!")
                    } else {
                        self.d1mplenShowToast("Phantom Block disabled")
                    }
                }),
                ActionSheetButtonItem(title: "Stop Tracking", color: .destructive, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    D1mplenTrackerStore.shared.removeContact(peerId.toInt64())
                    self?.d1mplenShowToast("Tracking disabled for this chat")
                })
            ]),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in
                    sheet?.dismissAnimated()
                })
            ])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentFakeStatusPicker(peerId: EnginePeer.Id, threadId: Int64?) {
        let data = self.presentationData
        let choices: [(String, D1mplenFakeActivityKind)] = [
            ("✍️ Typing text", .typing),
            ("🎥 Recording video message", .recordingRound),
            ("🎤 Recording voice message", .recordingVoice),
            ("🖼 Uploading photo", .uploadingPhoto),
            ("📹 Uploading video", .uploadingVideo),
            ("🎮 Playing a game", .playingGame),
            ("👾 Choosing a sticker", .choosingSticker)
        ]
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Choose a Fake Activity Status (nothing is sent)")]
        for (title, kind) in choices {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentFakeDurationPicker(peerId: peerId, threadId: threadId, kind: kind, label: title)
            }))
        }
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentFakeDurationPicker(peerId: EnginePeer.Id, threadId: Int64?, kind: D1mplenFakeActivityKind, label: String) {
        let data = self.presentationData
        let presets: [(String, Int)] = [
            ("15 seconds", 15),
            ("30 seconds", 30),
            ("1 minute", 60),
            ("3 minutes", 180),
            ("5 minutes", 300)
        ]
        let applyDuration: (Int) -> Void = { [weak self] seconds in
            guard let self else { return }
            D1mplenChatToolsManager.shared.startFakeStatus(
                context: self.context,
                peerId: peerId,
                threadId: threadId,
                kind: kind,
                durationSeconds: seconds,
                onFinish: { [weak self] in
                    self?.d1mplenShowToast("Fake status finished")
                }
            )
            self.d1mplenShowToast("\(label) · \(seconds)s")
        }

        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "\(label): Duration")]
        for (title, seconds) in presets {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                applyDuration(seconds)
            }))
        }
        items.append(ActionSheetButtonItem(title: "⏱ Custom Duration…", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "Enter duration in seconds (e.g. 45 or 2m):",
                value: "45",
                placeholder: "Seconds or 2m",
                characterLimit: 12,
                apply: { value in
                    guard let value, let parsed = D1mplenChatToolsManager.parseDurationSeconds(value), parsed > 0 else {
                        return
                    }
                    applyDuration(parsed)
                }
            )
            self.present(prompt, in: .window(.root))
        }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentMassReactionsFilter(peerId: EnginePeer.Id) {
        let data = self.presentationData
        let sheet = ActionSheetController(presentationData: data)
        sheet.setItemGroups([
            ActionSheetItemGroup(items: [
                ActionSheetTextItem(title: "Which messages to react to?"),
                ActionSheetButtonItem(title: "Theirs Only", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentMassReactionsCount(peerId: peerId, filter: .incoming)
                }),
                ActionSheetButtonItem(title: "Mine Only", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentMassReactionsCount(peerId: peerId, filter: .outgoing)
                }),
                ActionSheetButtonItem(title: "All Messages", color: .accent, action: { [weak self, weak sheet] in
                    sheet?.dismissAnimated()
                    self?.d1mplenPresentMassReactionsCount(peerId: peerId, filter: .all)
                })
            ]),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentMassReactionsCount(peerId: EnginePeer.Id, filter: D1mplenRecentMessageFilter) {
        let data = self.presentationData
        let counts = [5, 10, 20, 50, 100]
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "How many recent messages?")]
        for count in counts {
            items.append(ActionSheetButtonItem(title: "Last \(count)", color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.d1mplenPresentMassReactionsEmoji(peerId: peerId, filter: filter, count: count)
            }))
        }
        items.append(ActionSheetButtonItem(title: "✏️ Custom Count…", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "Enter number of messages (1–200):",
                value: "25",
                placeholder: "Count",
                characterLimit: 4,
                apply: { [weak self] value in
                    guard let self, let value, let num = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)), num > 0 else {
                        return
                    }
                    self.d1mplenPresentMassReactionsEmoji(peerId: peerId, filter: filter, count: num)
                }
            )
            self.present(prompt, in: .window(.root))
        }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentMassReactionsEmoji(peerId: EnginePeer.Id, filter: D1mplenRecentMessageFilter, count: Int) {
        let data = self.presentationData
        let emojis = ["❤️", "👍", "🔥", "😂", "😍", "⚡", "🍓"]
        let run: (String) -> Void = { [weak self] emoji in
            guard let self else { return }
            D1mplenChatToolsManager.shared.startMassReactions(
                context: self.context,
                peerId: peerId,
                filter: filter,
                limit: count,
                emoji: emoji,
                onStarted: { [weak self] actual in
                    self?.d1mplenShowToast("Adding \(emoji) to \(actual) msgs…")
                },
                onDone: { [weak self] total in
                    self?.d1mplenShowToast(total > 0 ? "Done: \(emoji) on \(total) msgs" : "No matching messages found")
                }
            )
        }

        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Choose reaction for \(count) messages")]
        for emoji in emojis {
            items.append(ActionSheetButtonItem(title: "\(emoji)  React \(emoji)", color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                run(emoji)
            }))
        }
        items.append(ActionSheetButtonItem(title: "✏️ Custom Emoji…", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "Enter a standard emoji to react with:",
                value: "🔥",
                placeholder: "Emoji",
                characterLimit: 8,
                apply: { value in
                    guard let value else { return }
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    run(trimmed)
                }
            )
            self.present(prompt, in: .window(.root))
        }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentAnimationPicker(peerId: EnginePeer.Id, threadId: Int64?, silent: Bool) {
        let data = self.presentationData
        let styles: [(title: String, builder: (String) -> [String])] = [
            ("⌨️ Typewriter", D1mplenChatToolsManager.typewriterFrames(for:)),
            ("🟢 Matrix / Glitch", D1mplenChatToolsManager.hackFrames(for:)),
            ("🧱 System Loading 20% → 100%", D1mplenChatToolsManager.brickLoadingFrames(for:)),
            ("🌈 Rainbow Hearts", D1mplenChatToolsManager.rainbowHeartFrames(for:)),
            ("💥 Countdown Boom 3..2..1", D1mplenChatToolsManager.explosionFrames(for:)),
            ("✨ Neon Sign", D1mplenChatToolsManager.neonSignFrames(for:)),
            ("🌊 Neon Wave", D1mplenChatToolsManager.waveFrames(for:)),
            ("🔓 Secret Packet / Cipher", D1mplenChatToolsManager.flipTextFrames(for:))
        ]
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Choose an Animation Effect")]
        for style in styles {
            items.append(ActionSheetButtonItem(title: style.title, color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                let prompt = promptController(
                    context: self.context,
                    text: "Final message text:",
                    value: "",
                    placeholder: "Enter text",
                    characterLimit: 1000,
                    apply: { [weak self] value in
                        guard let self, let value else { return }
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let frames = style.builder(trimmed)
                        D1mplenChatToolsManager.shared.sendAnimatedMessage(
                            context: self.context,
                            peerId: peerId,
                            threadId: threadId,
                            silent: silent,
                            frames: frames,
                            onComplete: { [weak self] ok in
                                if !ok {
                                    self?.d1mplenShowToast("Failed to finish animation", isSuccess: false)
                                }
                            }
                        )
                    }
                )
                self.present(prompt, in: .window(.root))
            }))
        }
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentMiniGames(peerId: EnginePeer.Id, threadId: Int64?) {
        let data = self.presentationData
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "🎲 Mini-Games & Randomizer")]

        items.append(ActionSheetButtonItem(title: "🪙 Heads or Tails (Coin Flip)", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let isHeads = Bool.random()
            let result = isHeads ? "🪙 Coin Flip: **HEADS!** 🦅" : "🪙 Coin Flip: **TAILS!** 👑"
            D1mplenChatToolsManager.shared.sendPlainMessage(context: self.context, peerId: peerId, threadId: threadId, text: result)
            self.d1mplenShowToast("Result sent to chat")
        }))

        items.append(ActionSheetButtonItem(title: "❓ Yes or No (Magic Answer)", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let answers = [
                "❓ Answer: **YES!** ✅",
                "❓ Answer: **NO!** ❌",
                "🤔 Answer: **MAYBE...** 🔮",
                "🎯 Answer: **DEFINITELY YES!** 🔥"
            ]
            let result = answers.randomElement()!
            D1mplenChatToolsManager.shared.sendPlainMessage(context: self.context, peerId: peerId, threadId: threadId, text: result)
            self.d1mplenShowToast("Result sent to chat")
        }))

        items.append(ActionSheetButtonItem(title: "🎲 Random Number 1–100", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let num = Int.random(in: 1...100)
            let result = "🎲 Rolled number: **\(num)** (out of 100) 🎯"
            D1mplenChatToolsManager.shared.sendPlainMessage(context: self.context, peerId: peerId, threadId: threadId, text: result)
            self.d1mplenShowToast("Result sent to chat")
        }))

        items.append(ActionSheetButtonItem(title: "🎲 Roll a Die (1–6)", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let dice = ["⚀ 1", "⚁ 2", "⚂ 3", "⚃ 4", "⚄ 5", "⚅ 6"]
            let result = "🎲 Dice Roll: **\(dice.randomElement()!)**"
            D1mplenChatToolsManager.shared.sendPlainMessage(context: self.context, peerId: peerId, threadId: threadId, text: result)
            self.d1mplenShowToast("Result sent to chat")
        }))

        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentTextStyler(peerId: EnginePeer.Id, threadId: Int64?, silent: Bool) {
        let data = self.presentationData
        enum TextStyleKind {
            case alternating
            case spaced
            case reversed
            case wordSpoilers
        }
        let choices: [(String, TextStyleKind)] = [
            ("AlTeRnAtInG (HeLlO)", .alternating),
            ("S p a c e d   O u t", .spaced),
            ("Reversed (olleH)", .reversed),
            ("Spoiler Every Word", .wordSpoilers)
        ]
        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Choose Text Style Before Sending")]
        for (title, kind) in choices {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                guard let self else { return }
                let prompt = promptController(
                    context: self.context,
                    text: "Enter text:",
                    value: "",
                    placeholder: "Text",
                    characterLimit: 1000,
                    apply: { [weak self] value in
                        guard let self, let value else { return }
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        var outText = trimmed
                        var attributes: [EngineMessage.Attribute] = []
                        if silent {
                            attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                        }
                        switch kind {
                        case .alternating:
                            outText = D1mplenChatToolsManager.alternatingCase(trimmed)
                        case .spaced:
                            outText = D1mplenChatToolsManager.spacedText(trimmed)
                        case .reversed:
                            outText = String(trimmed.reversed())
                        case .wordSpoilers:
                            let entities = D1mplenChatToolsManager.wordSpoilerEntities(for: trimmed)
                            if !entities.isEmpty {
                                attributes.append(TextEntitiesMessageAttribute(entities: entities))
                            }
                        }
                        let msg: EnqueueMessage = .message(
                            text: outText,
                            attributes: attributes,
                            inlineStickers: [:],
                            mediaReference: nil,
                            threadId: threadId,
                            replyToMessageId: nil,
                            replyToStoryId: nil,
                            localGroupingKey: nil,
                            correlationId: nil,
                            bubbleUpEmojiOrStickersets: []
                        )
                        let _ = enqueueMessages(account: self.context.account, peerId: peerId, messages: [msg]).startStandalone()
                    }
                )
                self.present(prompt, in: .window(.root))
            }))
        }
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPromptSendWhenOnline(peerId: EnginePeer.Id, displayName: String, username: String?, silent: Bool) {
        let prompt = promptController(
            context: self.context,
            text: "Message for '\(displayName)' will send automatically as soon as they come online:",
            value: "",
            placeholder: "Message text",
            characterLimit: 2000,
            apply: { [weak self] value in
                guard let self, let value else { return }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                D1mplenTrackerStore.shared.addOrUpdateContact(peerId: peerId.toInt64(), displayName: displayName, username: username)
                D1mplenTrackerStore.shared.enqueueOnlineMessage(peerId: peerId.toInt64(), text: trimmed, silent: silent)
                self.d1mplenShowToast("Queued to send when online")
            }
        )
        self.present(prompt, in: .window(.root))
    }

    private func d1mplenPresentSelfDestructPicker(peerId: EnginePeer.Id, threadId: Int64?, silent: Bool) {
        let data = self.presentationData
        let askText: (Int) -> Void = { [weak self] seconds in
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "Message text (deletes for everyone \(seconds)s after delivery):",
                value: "",
                placeholder: "Secret message",
                characterLimit: 1000,
                apply: { [weak self] value in
                    guard let self, let value else { return }
                    D1mplenChatToolsManager.shared.sendSelfDestructMessage(
                        context: self.context,
                        peerId: peerId,
                        threadId: threadId,
                        silent: silent,
                        text: value,
                        seconds: seconds,
                        onScheduled: { [weak self] ok in
                            self?.d1mplenShowToast(ok ? "Deletes in \(seconds)s" : "Failed to start timer", isSuccess: ok)
                        }
                    )
                }
            )
            self.present(prompt, in: .window(.root))
        }

        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Delete for everyone after how many seconds?")]
        for sec in [5, 15, 30, 60] {
            items.append(ActionSheetButtonItem(title: "\(sec) seconds", color: .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                askText(sec)
            }))
        }
        items.append(ActionSheetButtonItem(title: "⏱ Custom Duration…", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "Self-destruct timer in seconds (e.g. 20 or 2m):",
                value: "20",
                placeholder: "Seconds",
                characterLimit: 12,
                apply: { value in
                    guard let value, let seconds = D1mplenChatToolsManager.parseDurationSeconds(value), seconds > 0 else { return }
                    askText(seconds)
                }
            )
            self.present(prompt, in: .window(.root))
        }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    private func d1mplenPresentCleanCountPicker(peerId: EnginePeer.Id) {
        let data = self.presentationData
        let runClean: (Int) -> Void = { [weak self] count in
            guard let self else { return }
            D1mplenChatToolsManager.shared.cleanMyRecentMessages(context: self.context, peerId: peerId, count: count, completion: { [weak self] deleted in
                self?.d1mplenShowToast(deleted > 0 ? "Deleted \(deleted) of your msgs" : "No messages found")
            })
        }

        let sheet = ActionSheetController(presentationData: data)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "Delete your recent messages for everyone")]
        for count in [5, 10, 20, 50] {
            items.append(ActionSheetButtonItem(title: "Delete Last \(count)", color: .destructive, action: { [weak sheet] in
                sheet?.dismissAnimated()
                runClean(count)
            }))
        }
        items.append(ActionSheetButtonItem(title: "✏️ Custom Count…", color: .accent, action: { [weak self, weak sheet] in
            sheet?.dismissAnimated()
            guard let self else { return }
            let prompt = promptController(
                context: self.context,
                text: "How many of your recent messages to delete (1–100)?",
                value: "15",
                placeholder: "Count",
                characterLimit: 4,
                apply: { value in
                    guard let value, let count = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)), count > 0 else { return }
                    runClean(count)
                }
            )
            self.present(prompt, in: .window(.root))
        }))
        sheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])
        ])
        self.present(sheet, in: .window(.root))
    }

    // MARK: - Local Command Interceptor

    func d1mplenHandleLocalCommand(_ rawText: String, silentPosting: Bool) -> Bool {
        let extra = AyuGramSettings.shared.extra
        guard extra.d1mplenCommandsEnabled else {
            return false
        }
        guard case let .peer(peerId) = self.chatLocation else {
            return false
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(".") else {
            return false
        }

        let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).map(String.init)
        let cmd = parts[0].lowercased()
        let arg = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let threadId = self.chatLocation.threadId
        let silent = silentPosting || self.presentationInterfaceState.interfaceState.silentPosting
        let manager = D1mplenChatToolsManager.shared

        switch cmd {
        case ".menu":
            self.d1mplenPresentChatTools()
            return true
        case ".fake":
            guard extra.d1mplenFakeStatusEnabled else {
                self.d1mplenShowToast("Fake statuses are disabled in Pip Settings", isSuccess: false)
                return true
            }
            let tokens = arg.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
            if tokens.first == "stop" {
                manager.stopFakeStatus(context: self.context, peerId: peerId, threadId: threadId)
                self.d1mplenShowToast("Fake status stopped")
                return true
            }
            let kind: D1mplenFakeActivityKind
            switch tokens.first {
            case "round":
                kind = .recordingRound
            case "voice", "audio":
                kind = .recordingVoice
            case "photo":
                kind = .uploadingPhoto
            case "video":
                kind = .uploadingVideo
            case "game":
                kind = .playingGame
            case "sticker":
                kind = .choosingSticker
            default:
                kind = .typing
            }
            let seconds = tokens.dropFirst().first.flatMap(D1mplenChatToolsManager.parseDurationSeconds) ?? 30
            manager.startFakeStatus(context: self.context, peerId: peerId, threadId: threadId, kind: kind, durationSeconds: seconds, onFinish: { [weak self] in
                self?.d1mplenShowToast("Fake status finished")
            })
            self.d1mplenShowToast("Fake status running for \(seconds)s")
            return true
        case ".like":
            guard extra.d1mplenMassReactionsEnabled else {
                self.d1mplenShowToast("Mass reactions are disabled in Pip Settings", isSuccess: false)
                return true
            }
            let tokens = arg.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if tokens.first?.lowercased() == "stop" {
                manager.stopMassReactions(for: peerId)
                self.d1mplenShowToast("Mass reactions stopped")
                return true
            }
            var count = 20
            var emoji = "❤️"
            var filter: D1mplenRecentMessageFilter = .incoming
            for token in tokens {
                let lower = token.lowercased()
                if let n = Int(token), n > 0 {
                    count = n
                } else if lower == "all" || lower == "все" {
                    filter = .all
                } else if lower == "me" || lower == "мои" {
                    filter = .outgoing
                } else if lower == "them" || lower == "он" || lower == "она" {
                    filter = .incoming
                } else {
                    emoji = token
                }
            }
            manager.startMassReactions(
                context: self.context,
                peerId: peerId,
                filter: filter,
                limit: count,
                emoji: emoji,
                onStarted: { [weak self] actual in
                    self?.d1mplenShowToast("Adding \(emoji) to \(actual) msgs…")
                },
                onDone: { [weak self] total in
                    self?.d1mplenShowToast(total > 0 ? "Done: \(emoji) on \(total) msgs" : "No messages found")
                }
            )
            return true
        case ".type":
            guard extra.d1mplenTextAnimEnabled else {
                self.d1mplenShowToast("Text animations are disabled in Pip Settings", isSuccess: false)
                return true
            }
            guard !arg.isEmpty else {
                self.d1mplenShowToast("Usage: .type your text", isSuccess: false)
                return true
            }
            manager.sendAnimatedMessage(
                context: self.context,
                peerId: peerId,
                threadId: threadId,
                silent: silent,
                frames: D1mplenChatToolsManager.typewriterFrames(for: arg)
            )
            return true
        case ".timer":
            guard extra.d1mplenSelfDestructEnabled else {
                self.d1mplenShowToast("Self-destruct timer is disabled in Pip Settings", isSuccess: false)
                return true
            }
            let sub = arg.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).map(String.init)
            guard sub.count == 2, let seconds = D1mplenChatToolsManager.parseDurationSeconds(sub[0]), seconds > 0 else {
                self.d1mplenShowToast("Usage: .timer 15s your text", isSuccess: false)
                return true
            }
            manager.sendSelfDestructMessage(
                context: self.context,
                peerId: peerId,
                threadId: threadId,
                silent: silent,
                text: sub[1],
                seconds: seconds,
                onScheduled: { [weak self] ok in
                    self?.d1mplenShowToast(ok ? "Deletes in \(seconds)s" : "Failed to start timer", isSuccess: ok)
                }
            )
            return true
        case ".online":
            guard extra.d1mplenSendWhenOnlineEnabled else {
                self.d1mplenShowToast("Send When Online is disabled in Settings", isSuccess: false)
                return true
            }
            guard !arg.isEmpty else {
                self.d1mplenShowToast("Usage: .online your text", isSuccess: false)
                return true
            }
            let enginePeer = self.presentationInterfaceState.renderedPeer?.peer.map(EnginePeer.init)
            let displayName = enginePeer?.debugDisplayTitle ?? "Contact"
            D1mplenTrackerStore.shared.addOrUpdateContact(peerId: peerId.toInt64(), displayName: displayName, username: enginePeer?.addressName)
            D1mplenTrackerStore.shared.enqueueOnlineMessage(peerId: peerId.toInt64(), text: arg, silent: silent)
            self.d1mplenShowToast("Queued to send when online")
            return true
        case ".clean":
            guard extra.d1mplenCleanMyMessagesEnabled else {
                self.d1mplenShowToast("Message purge is disabled in Settings", isSuccess: false)
                return true
            }
            let count = Int(arg) ?? 10
            manager.cleanMyRecentMessages(context: self.context, peerId: peerId, count: count, completion: { [weak self] deleted in
                self?.d1mplenShowToast(deleted > 0 ? "Deleted \(deleted) of your msgs" : "No messages found")
            })
            return true
        default:
            return false
        }
    }
}
