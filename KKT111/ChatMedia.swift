import AVFoundation
import Foundation
import SwiftUI
import UIKit

struct ImageMessageAttachment: Codable, Equatable, Sendable {
    let storageReference: String
    let pixelWidth: Int
    let pixelHeight: Int
}

struct StoredImageMessage: Codable, Sendable {
    let id: UUID
    let candidateID: UUID
    let senderName: String
    let timestamp: Date
    var delivery: MessageDelivery
    let isMine: Bool
    let attachment: ImageMessageAttachment
}

enum ChatMediaError: LocalizedError {
    case unauthorized
    case invalidImage
    case missingFile
    case storageFailure

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            String(localized: "You are not authorized to send media in this conversation.")
        case .invalidImage:
            String(localized: "This image could not be prepared for sending.")
        case .missingFile:
            String(localized: "The photo file is no longer available.")
        case .storageFailure:
            String(localized: "The photo could not be saved. Please try again.")
        }
    }
}

struct ChatPhotoDraft: Identifiable {
    let id = UUID()
    let data: Data
    let preview: UIImage
}

final class LocalImageMessageRepository {
    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let recordsKey = "chatImageMessages.v1"

    init(fileManager: FileManager = .default, defaults: UserDefaults = .standard) {
        self.fileManager = fileManager
        self.defaults = defaults
    }

    func save(
        data: Data,
        messageID: UUID,
        candidateID: UUID,
        senderName: String,
        ownerUserID: String
    ) throws -> ImageMessageAttachment {
        guard !ownerUserID.isEmpty else { throw ChatMediaError.unauthorized }
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw ChatMediaError.invalidImage
        }

        let directory = try accountDirectory(ownerUserID)
        let fileName = "\(messageID.uuidString).jpg"
        let destination = directory.appending(path: fileName)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw ChatMediaError.storageFailure
        }

        let attachment = ImageMessageAttachment(
            storageReference: fileName,
            pixelWidth: Int(image.size.width * image.scale),
            pixelHeight: Int(image.size.height * image.scale)
        )
        var records = loadRecords(ownerUserID: ownerUserID)
        records.removeAll { $0.id == messageID }
        records.append(
            StoredImageMessage(
                id: messageID,
                candidateID: candidateID,
                senderName: senderName,
                timestamp: .now,
                delivery: .sending,
                isMine: true,
                attachment: attachment
            )
        )
        saveRecords(records, ownerUserID: ownerUserID)
        return attachment
    }

    func messages(candidateID: UUID, ownerUserID: String) -> [ChatMessage] {
        loadRecords(ownerUserID: ownerUserID)
            .filter { $0.candidateID == candidateID && imageURL(for: $0.attachment, ownerUserID: ownerUserID) != nil }
            .sorted { $0.timestamp < $1.timestamp }
            .map {
                ChatMessage(
                    id: $0.id,
                    senderName: $0.senderName,
                    text: "",
                    timestamp: $0.timestamp,
                    delivery: $0.delivery,
                    isMine: $0.isMine,
                    imageAttachment: $0.attachment
                )
            }
    }

    func updateDelivery(_ delivery: MessageDelivery, messageID: UUID, ownerUserID: String) throws {
        var records = loadRecords(ownerUserID: ownerUserID)
        guard let index = records.firstIndex(where: { $0.id == messageID }) else {
            throw ChatMediaError.missingFile
        }
        records[index].delivery = delivery
        saveRecords(records, ownerUserID: ownerUserID)
    }

    func imageURL(for attachment: ImageMessageAttachment, ownerUserID: String) -> URL? {
        guard attachment.storageReference == URL(filePath: attachment.storageReference).lastPathComponent,
              let directory = try? accountDirectory(ownerUserID) else { return nil }
        let url = directory.appending(path: attachment.storageReference)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private func accountDirectory(_ ownerUserID: String) throws -> URL {
        guard !ownerUserID.isEmpty else { throw ChatMediaError.unauthorized }
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let safeOwner = ownerUserID.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "_",
            options: .regularExpression
        )
        let directory = base
            .appending(path: "KKTChatImages", directoryHint: .isDirectory)
            .appending(path: safeOwner, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func storageKey(ownerUserID: String) -> String {
        "\(recordsKey).\(ownerUserID)"
    }

    private func loadRecords(ownerUserID: String) -> [StoredImageMessage] {
        guard let data = defaults.data(forKey: storageKey(ownerUserID: ownerUserID)),
              let records = try? JSONDecoder().decode([StoredImageMessage].self, from: data) else {
            return []
        }
        return records
    }

    private func saveRecords(_ records: [StoredImageMessage], ownerUserID: String) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: storageKey(ownerUserID: ownerUserID))
    }
}

enum CallKind: String, Sendable, Identifiable {
    case voice
    case video

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .voice: String(localized: "Voice Call")
        case .video: String(localized: "Video Call")
        }
    }

    var systemImage: String {
        switch self {
        case .voice: "phone.fill"
        case .video: "video.fill"
        }
    }
}

enum CallConnectionState: String, Sendable {
    case idle
    case calling
    case ringing
    case connecting
    case connected
    case declined
    case canceled
    case busy
    case unanswered
    case disconnected
    case failed
    case unavailable
}

protocol RealtimeCallService: Sendable {
    var isConfigured: Bool { get }
    func startCall(kind: CallKind, conversationID: UUID, participantID: UUID, authenticatedUserID: String) async -> CallConnectionState
}

struct UnconfiguredRealtimeCallService: RealtimeCallService {
    let isConfigured = false

    func startCall(
        kind: CallKind,
        conversationID: UUID,
        participantID: UUID,
        authenticatedUserID: String
    ) async -> CallConnectionState {
        .unavailable
    }
}

enum ChatCameraPermissionIssue: Identifiable {
    case denied
    case restricted
    case unavailable

    var id: String {
        switch self {
        case .denied: "denied"
        case .restricted: "restricted"
        case .unavailable: "unavailable"
        }
    }

    var title: String {
        switch self {
        case .denied: String(localized: "Camera Access Denied")
        case .restricted: String(localized: "Camera Access Restricted")
        case .unavailable: String(localized: "Camera Unavailable")
        }
    }

    var message: String {
        switch self {
        case .denied:
            String(localized: "Allow camera access in Settings to take a photo. Photo Library remains available.")
        case .restricted:
            String(localized: "Camera access is restricted on this device. Photo Library remains available.")
        case .unavailable:
            String(localized: "A camera is not available on this device. Choose a photo from Photo Library instead.")
        }
    }

    var canOpenSettings: Bool { self == .denied }
}

enum ChatCameraAuthorization {
    static func request() async -> ChatCameraPermissionIssue? {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return nil
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video) ? nil : .denied
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .restricted
        }
    }
}

struct ChatCameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                onCancel()
                return
            }
            onCapture(image)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}

struct ZoomableChatImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.imageView = imageView
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }
    }
}

