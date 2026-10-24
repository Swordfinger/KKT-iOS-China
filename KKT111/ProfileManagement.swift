import SwiftUI
import PhotosUI
import UIKit
import CryptoKit
import AVFoundation

struct ManagedProfilePhoto: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let ownerUserID: String
    let fullSizeFilename: String
    let thumbnailFilename: String
    let contentHash: String
    var order: Int
    var isPrimary: Bool
    let createdAt: Date
}

struct EditablePublicProfile: Codable, Equatable, Sendable {
    var introduction: String
    var photos: [ManagedProfilePhoto]
    var avatar: ManagedProfilePhoto? = nil

    static let empty = EditablePublicProfile(introduction: "", photos: [], avatar: nil)
}

enum ProfileMediaConfiguration {
    static let introductionLimit = 500
    static let maximumPhotoCount = 5
    static let fullSizeMaximumDimension: CGFloat = 2560
    static let thumbnailMaximumDimension: CGFloat = 640
    static let fullSizeJPEGQuality: CGFloat = 0.9
    static let thumbnailJPEGQuality: CGFloat = 0.82
}

enum ProfileStorageError: LocalizedError {
    case invalidImage
    case duplicatePhoto
    case unauthorized
    case introductionTooLong
    case photoLimitReached
    case simulatedUploadFailure

    var errorDescription: String? {
        switch self {
        case .invalidImage: String(localized: "This photo couldn't be read. Select a JPEG, HEIF, or PNG image.", defaultValue: "无法读取这张照片，请选择 JPEG、HEIF 或 PNG 图片。", comment: "Profile photo error")
        case .duplicatePhoto: String(localized: "This photo has already been added.", defaultValue: "这张照片已经添加过了。", comment: "Profile photo error")
        case .unauthorized: String(localized: "You can edit only your own profile.", defaultValue: "只能修改自己的个人资料。", comment: "Profile authorization error")
        case .introductionTooLong: String(localized: "About Me exceeds the character limit.", defaultValue: "“关于我”超过字数上限。", comment: "Profile validation error")
        case .photoLimitReached: String(localized: "You can add up to 5 public photos.", defaultValue: "公开照片最多可添加 5 张。", comment: "Profile photo limit error")
        case .simulatedUploadFailure: String(localized: "The demo upload failed. Try again.", defaultValue: "演示上传失败，请重试。", comment: "Profile upload error")
        }
    }
}

struct PendingProfileUpload: Identifiable {
    let id: UUID
    let data: Data
    var progress: Double
    var errorMessage: String?

    init(id: UUID = UUID(), data: Data, progress: Double, errorMessage: String?) {
        self.id = id
        self.data = data
        self.progress = progress
        self.errorMessage = errorMessage
    }
}

struct LocalProfileRepository {
    private let rootURL: URL

    init(rootURL: URL? = nil) {
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.rootURL = base.appending(path: "ZhiyuanProfiles", directoryHint: .isDirectory)
        }
    }

    func load(ownerUserID: String) throws -> EditablePublicProfile {
        let url = metadataURL(ownerUserID: ownerUserID)
        guard FileManager.default.fileExists(atPath: url.path) else { return .empty }
        return try JSONDecoder().decode(EditablePublicProfile.self, from: Data(contentsOf: url))
    }

    func importPhoto(
        data: Data,
        ownerUserID: String,
        existing: EditablePublicProfile
    ) throws -> EditablePublicProfile {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        guard existing.photos.count < ProfileMediaConfiguration.maximumPhotoCount else {
            throw ProfileStorageError.photoLimitReached
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard !existing.photos.contains(where: { $0.contentHash == hash }) else {
            throw ProfileStorageError.duplicatePhoto
        }
        guard let image = UIImage(data: data),
              let normalized = image.normalized(),
              let fullData = normalized.resized(maxDimension: ProfileMediaConfiguration.fullSizeMaximumDimension)
                .jpegData(compressionQuality: ProfileMediaConfiguration.fullSizeJPEGQuality),
              let thumbnailData = normalized.resized(maxDimension: ProfileMediaConfiguration.thumbnailMaximumDimension)
                .jpegData(compressionQuality: ProfileMediaConfiguration.thumbnailJPEGQuality) else {
            throw ProfileStorageError.invalidImage
        }

        let id = UUID()
        let fullName = "\(id.uuidString)-full.jpg"
        let thumbName = "\(id.uuidString)-thumb.jpg"
        let directory = mediaDirectory(ownerUserID: ownerUserID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fullData.write(to: directory.appending(path: fullName), options: .atomic)
        do {
            try thumbnailData.write(to: directory.appending(path: thumbName), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory.appending(path: fullName))
            throw error
        }

        var updated = existing
        updated.photos.append(
            ManagedProfilePhoto(
                id: id,
                ownerUserID: ownerUserID,
                fullSizeFilename: fullName,
                thumbnailFilename: thumbName,
                contentHash: hash,
                order: existing.photos.count,
                isPrimary: existing.photos.isEmpty,
                createdAt: .now
            )
        )
        do {
            try save(updated, ownerUserID: ownerUserID)
            return normalizedProfile(updated)
        } catch {
            try? FileManager.default.removeItem(at: directory.appending(path: fullName))
            try? FileManager.default.removeItem(at: directory.appending(path: thumbName))
            throw error
        }
    }

    func importAvatar(
        data: Data,
        ownerUserID: String,
        existing: EditablePublicProfile
    ) throws -> EditablePublicProfile {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        try authorize(existing.photos + [existing.avatar].compactMap { $0 }, ownerUserID: ownerUserID)
        guard let image = UIImage(data: data),
              let normalized = image.normalized(),
              let cropped = normalized.centerCroppedSquare(),
              let fullData = cropped.resized(maxDimension: 1200)
                .jpegData(compressionQuality: ProfileMediaConfiguration.fullSizeJPEGQuality),
              let thumbnailData = cropped.resized(maxDimension: 480)
                .jpegData(compressionQuality: ProfileMediaConfiguration.thumbnailJPEGQuality) else {
            throw ProfileStorageError.invalidImage
        }

        let id = UUID()
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let fullName = "\(id.uuidString)-avatar-full.jpg"
        let thumbName = "\(id.uuidString)-avatar-thumb.jpg"
        let directory = mediaDirectory(ownerUserID: ownerUserID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fullData.write(to: directory.appending(path: fullName), options: .atomic)
        do {
            try thumbnailData.write(to: directory.appending(path: thumbName), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory.appending(path: fullName))
            throw error
        }

        let previousAvatar = existing.avatar
        var updated = existing
        updated.avatar = ManagedProfilePhoto(
            id: id,
            ownerUserID: ownerUserID,
            fullSizeFilename: fullName,
            thumbnailFilename: thumbName,
            contentHash: hash,
            order: 0,
            isPrimary: true,
            createdAt: .now
        )
        do {
            try save(updated, ownerUserID: ownerUserID)
            if let previousAvatar {
                try? FileManager.default.removeItem(at: directory.appending(path: previousAvatar.fullSizeFilename))
                try? FileManager.default.removeItem(at: directory.appending(path: previousAvatar.thumbnailFilename))
            }
            return normalizedProfile(updated)
        } catch {
            try? FileManager.default.removeItem(at: directory.appending(path: fullName))
            try? FileManager.default.removeItem(at: directory.appending(path: thumbName))
            throw error
        }
    }

    func saveIntroduction(_ introduction: String, ownerUserID: String, existing: EditablePublicProfile) throws -> EditablePublicProfile {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        guard introduction.count <= ProfileMediaConfiguration.introductionLimit else {
            throw ProfileStorageError.introductionTooLong
        }
        var updated = existing
        updated.introduction = introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        try save(updated, ownerUserID: ownerUserID)
        return normalizedProfile(updated)
    }

    func setPrimary(_ photoID: UUID, ownerUserID: String, existing: EditablePublicProfile) throws -> EditablePublicProfile {
        try authorize(existing.photos, ownerUserID: ownerUserID)
        var updated = existing
        for index in updated.photos.indices {
            updated.photos[index].isPrimary = updated.photos[index].id == photoID
        }
        try save(updated, ownerUserID: ownerUserID)
        return normalizedProfile(updated)
    }

    func reorder(fromOffsets: IndexSet, toOffset: Int, ownerUserID: String, existing: EditablePublicProfile) throws -> EditablePublicProfile {
        try authorize(existing.photos, ownerUserID: ownerUserID)
        var updated = existing
        updated.photos.move(fromOffsets: fromOffsets, toOffset: toOffset)
        for index in updated.photos.indices { updated.photos[index].order = index }
        try save(updated, ownerUserID: ownerUserID)
        return normalizedProfile(updated)
    }

    func deletePhoto(_ photoID: UUID, ownerUserID: String, existing: EditablePublicProfile) throws -> EditablePublicProfile {
        try authorize(existing.photos, ownerUserID: ownerUserID)
        guard let removed = existing.photos.first(where: { $0.id == photoID }) else { return existing }
        var updated = existing
        updated.photos.removeAll { $0.id == photoID }
        if removed.isPrimary, let firstID = updated.photos.sorted(by: { $0.order < $1.order }).first?.id {
            for index in updated.photos.indices { updated.photos[index].isPrimary = updated.photos[index].id == firstID }
        }
        for index in updated.photos.indices { updated.photos[index].order = index }
        try save(updated, ownerUserID: ownerUserID)

        let directory = mediaDirectory(ownerUserID: ownerUserID)
        try? FileManager.default.removeItem(at: directory.appending(path: removed.fullSizeFilename))
        try? FileManager.default.removeItem(at: directory.appending(path: removed.thumbnailFilename))
        return normalizedProfile(updated)
    }

    func imageURL(for photo: ManagedProfilePhoto, thumbnail: Bool) -> URL? {
        guard !photo.ownerUserID.isEmpty else { return nil }
        let filename = thumbnail ? photo.thumbnailFilename : photo.fullSizeFilename
        return mediaDirectory(ownerUserID: photo.ownerUserID).appending(path: filename)
    }

    func deleteAll(ownerUserID: String) throws {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        let directory = userDirectory(ownerUserID: ownerUserID)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func save(_ profile: EditablePublicProfile, ownerUserID: String) throws {
        try authorize(profile.photos + [profile.avatar].compactMap { $0 }, ownerUserID: ownerUserID)
        let directory = userDirectory(ownerUserID: ownerUserID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(normalizedProfile(profile))
        try data.write(to: metadataURL(ownerUserID: ownerUserID), options: .atomic)
    }

    private func authorize(_ photos: [ManagedProfilePhoto], ownerUserID: String) throws {
        guard !ownerUserID.isEmpty, photos.allSatisfy({ $0.ownerUserID == ownerUserID }) else {
            throw ProfileStorageError.unauthorized
        }
    }

    private func normalizedProfile(_ profile: EditablePublicProfile) -> EditablePublicProfile {
        var value = profile
        value.photos.sort { $0.order < $1.order }
        if !value.photos.isEmpty, !value.photos.contains(where: \.isPrimary) {
            value.photos[0].isPrimary = true
        }
        for index in value.photos.indices { value.photos[index].order = index }
        value.avatar?.order = 0
        value.avatar?.isPrimary = true
        return value
    }

    private func userDirectory(ownerUserID: String) -> URL {
        rootURL.appending(path: ownerUserID, directoryHint: .isDirectory)
    }

    private func mediaDirectory(ownerUserID: String) -> URL {
        userDirectory(ownerUserID: ownerUserID).appending(path: "Media", directoryHint: .isDirectory)
    }

    private func metadataURL(ownerUserID: String) -> URL {
        userDirectory(ownerUserID: ownerUserID).appending(path: "profile.json")
    }
}

private extension UIImage {
    func normalized() -> UIImage? {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    func resized(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        guard largest > maxDimension else { return self }
        let scale = maxDimension / largest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    func centerCroppedSquare() -> UIImage? {
        guard let cgImage else { return nil }
        let side = min(cgImage.width, cgImage.height)
        let origin = CGPoint(
            x: (cgImage.width - side) / 2,
            y: (cgImage.height - side) / 2
        )
        guard let cropped = cgImage.cropping(to: CGRect(origin: origin, size: CGSize(width: side, height: side))) else {
            return nil
        }
        return UIImage(cgImage: cropped, scale: scale, orientation: .up)
    }
}

struct ManagedPhotoImage: View {
    let store: AppStore
    let photo: ManagedProfilePhoto
    var thumbnail = false

    var body: some View {
        Group {
            if let image = store.profileImage(for: photo, thumbnail: thumbnail) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.title)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(photo.isPrimary ? String(localized: "Primary Photo", defaultValue: "主照片") : String(localized: "Profile Photo", defaultValue: "个人照片"))
    }
}

struct CurrentUserAvatar: View {
    let store: AppStore

    private var displayedPhoto: ManagedProfilePhoto? {
        store.publicProfile.avatar ?? store.publicProfile.photos.first(where: \.isPrimary)
    }

    var body: some View {
        if let displayedPhoto {
            ManagedPhotoImage(store: store, photo: displayedPhoto, thumbnail: true)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .padding(8)
        }
    }
}

struct AvatarEditorControl: View {
    @Bindable var store: AppStore
    var showsDescription = true
    var avatarSize: CGFloat = 112
    @State private var pickerItem: PhotosPickerItem?
    @State private var isPhotoPickerPresented = false
    @State private var isCameraPresented = false
    @State private var isSourceDialogPresented = false
    @State private var candidateImage: UIImage?
    @State private var cameraIssue: AvatarCameraIssue?
    @State private var isLoadingSelection = false
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsDescription {
                Text("Avatar", comment: "Avatar section title").font(.title2.bold())
            }
            Button {
                isSourceDialogPresented = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    CurrentUserAvatar(store: store)
                        .frame(width: avatarSize, height: avatarSize)
                        .clipShape(Circle())
                        .overlay { Circle().stroke(theme.separator, lineWidth: 1) }
                    Image(systemName: "pencil")
                        .font(.system(size: max(9, avatarSize * 0.12), weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: max(20, avatarSize * 0.3), height: max(20, avatarSize * 0.3))
                        .background(theme.accent, in: Circle())
                        .overlay { Circle().stroke(theme.elevated, lineWidth: 3) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Edit Avatar", comment: "Avatar edit accessibility label"))

            if showsDescription {
                Text("Your avatar is separate from your 5 public photos and doesn't count toward the limit.", comment: "Avatar gallery relationship explanation")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            if isLoadingSelection {
                Label("Loading Photo…", systemImage: "icloud.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("Edit Avatar", isPresented: $isSourceDialogPresented) {
            Button("Choose from Photo Library") {
                isPhotoPickerPresented = true
            }
            Button("Take Photo") {
                Task { await prepareCamera() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose an avatar source.")
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $pickerItem,
            matching: .images
        )
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            let revision = store.accountRevision
            isLoadingSelection = true
            Task {
                defer {
                    isLoadingSelection = false
                    pickerItem = nil
                }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data)?.normalized() else {
                        throw ProfileStorageError.invalidImage
                    }
                    guard store.accountRevision == revision, store.isSignedIn else { return }
                    candidateImage = image
                } catch {
                    guard store.accountRevision == revision, store.isSignedIn else { return }
                    store.toastMessage = String(localized: "Couldn't load the photo. Your previous avatar was kept. \(error.localizedDescription)")
                }
            }
        }
        .sheet(isPresented: $isCameraPresented) {
            CameraImagePicker { image in
                candidateImage = image.normalized()
                isCameraPresented = false
            } onCancel: {
                isCameraPresented = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(
            get: { candidateImage != nil },
            set: { if !$0 { candidateImage = nil } }
        )) {
            if let candidateImage {
                AvatarCropConfirmationView(store: store, image: candidateImage) {
                    self.candidateImage = nil
                }
            }
        }
        .alert(item: $cameraIssue) { issue in
            Alert(
                title: Text(issue.title),
                message: Text(issue.message),
                primaryButton: issue.canOpenSettings
                    ? .default(Text("Open Settings")) { openSettings() }
                    : .default(Text("OK")),
                secondaryButton: issue.canOpenSettings ? .cancel(Text("Cancel")) : .cancel()
            )
        }
    }

    private func prepareCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            cameraIssue = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isCameraPresented = true
        case .notDetermined:
            let granted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { continuation.resume(returning: $0) }
            }
            if granted {
                isCameraPresented = true
            } else {
                cameraIssue = .denied
            }
        case .denied, .restricted:
            cameraIssue = .denied
        @unknown default:
            cameraIssue = .unavailable
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

private enum AvatarCameraIssue: String, Identifiable {
    case unavailable
    case denied

    var id: String { rawValue }
    var title: String {
        self == .denied
            ? String(localized: "Camera Access Unavailable", defaultValue: "无法使用相机", comment: "Camera error title")
            : String(localized: "Camera Unavailable", defaultValue: "相机不可用", comment: "Camera error title")
    }
    var message: String {
        self == .denied
            ? String(localized: "Allow KKT to use the camera in Settings. You can still choose an avatar from your photo library.", defaultValue: "请在系统设置中允许 KKT 使用相机。你仍可以从照片图库选择头像。", comment: "Camera permission explanation")
            : String(localized: "This device can't take photos right now. You can still choose an avatar from your photo library.", defaultValue: "此设备当前无法拍摄照片。你仍可以从照片图库选择头像。", comment: "Camera unavailable explanation")
    }
    var canOpenSettings: Bool { self == .denied }
}

private struct AvatarCropConfirmationView: View {
    @Bindable var store: AppStore
    let image: UIImage
    let onFinish: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                Image(uiImage: image.centerCroppedSquare() ?? image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 280, height: 280)
                    .clipShape(Circle())
                    .overlay { Circle().stroke(.white.opacity(0.8), lineWidth: 2) }
                    .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                    .accessibilityLabel(Text("New Avatar Preview"))
                Text("Your avatar will be center-cropped to a circle. Your current avatar won't change until you confirm.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Spacer()
            }
            .navigationTitle("Crop and Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                        onFinish()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard let cropped = image.centerCroppedSquare(),
                              let data = cropped.jpegData(compressionQuality: 0.92) else {
                            store.toastMessage = ProfileStorageError.invalidImage.localizedDescription
                            return
                        }
                        if store.saveAvatar(data: data) {
                            dismiss()
                            onFinish()
                        }
                    } label: {
                        if store.isProfileSaving { ProgressView() } else { Text("Confirm") }
                    }
                    .disabled(store.isProfileSaving)
                }
            }
        }
    }
}

private struct CameraImagePicker: UIViewControllerRepresentable {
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
        picker.showsCameraControls = true
        if UIImagePickerController.isCameraDeviceAvailable(.front) {
            picker.cameraDevice = .front
        }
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

private struct PublicPhotoEditorSection: View {
    @Bindable var store: AppStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var previewIndex = 0
    @State private var isPreviewPresented = false
    @State private var photoToDelete: ManagedProfilePhoto?
    @State private var isReordering = false

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var remainingCapacity: Int {
        max(0, ProfileMediaConfiguration.maximumPhotoCount - store.publicProfile.photos.count)
    }
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Public Photos").font(.title2.bold())
                        Spacer()
                        Text("\(store.publicProfile.photos.count)/\(ProfileMediaConfiguration.maximumPhotoCount)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(remainingCapacity == 0 ? theme.accent : theme.secondaryText)
                    }
                    Text("Your primary photo appears in Me and on match cards. Photos are currently stored locally and aren't synced to other users.")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                }

                if store.publicProfile.photos.isEmpty {
                    ContentUnavailableView(
                        "No Photos Yet",
                        systemImage: "person.crop.rectangle.badge.plus",
                        description: Text("Add a few clear, natural photos to help others get to know you.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(store.publicProfile.photos.enumerated()), id: \.element.id) { index, photo in
                            photoTile(photo, index: index)
                        }
                    }
                }

                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: max(remainingCapacity, 1),
                    matching: .images
                ) {
                    Label(
                        remainingCapacity == 0
                            ? String(localized: "5-photo limit reached", defaultValue: "已达到 5 张上限", comment: "Public photo limit status")
                            : String(localized: "Add Photos (\(remainingCapacity) remaining)"),
                        systemImage: remainingCapacity == 0 ? "checkmark.circle.fill" : "plus"
                    )
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
                .controlSize(.large)
                .disabled(remainingCapacity == 0)
                .onChange(of: pickerItems) { _, items in
                    let revision = store.accountRevision
                    Task {
                        let acceptedItems = items.prefix(remainingCapacity)
                        for item in acceptedItems {
                            guard let uploadID = store.beginProfileUpload(accountRevision: revision) else { return }
                            do {
                                guard let data = try await item.loadTransferable(type: Data.self) else {
                                    throw ProfileStorageError.invalidImage
                                }
                                guard store.accountRevision == revision, store.isSignedIn else { return }
                                await store.importProfilePhoto(data: data, uploadID: uploadID)
                            } catch {
                                guard store.accountRevision == revision, store.isSignedIn else { return }
                                store.failProfileUpload(uploadID, error: error)
                            }
                        }
                        pickerItems = []
                    }
                }

                if !store.publicProfile.photos.isEmpty {
                    Button("Reorder Photos", systemImage: "arrow.up.arrow.down") { isReordering = true }
                        .buttonStyle(.bordered)
                }

                ForEach(store.pendingProfileUploads) { upload in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(upload.errorMessage == nil ? String(localized: "Processing Photo", defaultValue: "正在处理照片") : String(localized: "Photo Upload Failed", defaultValue: "照片上传失败"))
                            Spacer()
                            if upload.errorMessage != nil {
                                Button("Retry") { store.retryUpload(upload.id) }
                            } else {
                                Text(upload.progress, format: .percent)
                            }
                        }
                        ProgressView(value: upload.progress)
                        if let error = upload.errorMessage {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                    }
                    .padding()
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
        }
        .sheet(isPresented: $isPreviewPresented) {
            PhotoPreviewView(store: store, selectedIndex: $previewIndex)
        }
        .sheet(isPresented: $isReordering) {
            PhotoReorderView(store: store)
        }
        .confirmationDialog("Delete This Photo?", isPresented: Binding(
            get: { photoToDelete != nil },
            set: { if !$0 { photoToDelete = nil } }
        ), titleVisibility: .visible) {
            Button("Delete Photo", role: .destructive) {
                if let photoToDelete { store.deleteProfilePhoto(photoToDelete.id) }
                photoToDelete = nil
            }
            Button("Cancel", role: .cancel) { photoToDelete = nil }
        } message: {
            Text("The photo will be removed from your current profile and local demo storage.")
        }
    }

    private func photoTile(_ photo: ManagedProfilePhoto, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                previewIndex = index
                isPreviewPresented = true
            } label: {
                ManagedPhotoImage(store: store, photo: photo, thumbnail: true)
                    .frame(height: 142)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(alignment: .bottomLeading) {
                        if photo.isPrimary {
                            Label("Primary Photo", systemImage: "star.fill")
                                .font(.caption.bold())
                                .padding(7)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(8)
                        }
                    }
            }
            .buttonStyle(.plain)

            Menu {
                if !photo.isPrimary {
                    Button("Set as Primary", systemImage: "star") { store.setPrimaryPhoto(photo.id) }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { photoToDelete = photo }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .padding(7)
            }
            .accessibilityLabel(Text("Manage photo \(index + 1)"))
        }
    }
}

private struct PhotoPreviewView: View {
    @Bindable var store: AppStore
    @Binding var selectedIndex: Int
    @Environment(\.dismiss) private var dismiss
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedIndex) {
                ForEach(Array(store.publicProfile.photos.enumerated()), id: \.element.id) { index, photo in
                    ManagedPhotoImage(store: store, photo: photo)
                        .scaledToFit()
                        .padding()
                        .tag(index)
                        .accessibilityLabel(Text("Photo \(index + 1) of \(store.publicProfile.photos.count)"))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(theme.canvas)
            .navigationTitle("Photo Preview")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct PhotoReorderView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.publicProfile.photos) { photo in
                    HStack(spacing: 12) {
                        ManagedPhotoImage(store: store, photo: photo, thumbnail: true)
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text(photo.isPrimary ? String(localized: "Primary Photo", defaultValue: "主照片") : String(localized: "Profile Photo", defaultValue: "个人照片"))
                    }
                }
                .onMove { store.moveProfilePhotos(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Photos")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct EditPublicProfileView: View {
    @Bindable var store: AppStore
    @State private var introduction: String
    @State private var showDiscardConfirmation = false
    @Environment(\.dismiss) private var dismiss
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var hasChanges: Bool { introduction != store.publicProfile.introduction }
    private var isValid: Bool { introduction.count <= ProfileMediaConfiguration.introductionLimit }

    init(store: AppStore) {
        self.store = store
        _introduction = State(initialValue: store.publicProfile.introduction)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PublicProfilePreviewSection(
                    store: store,
                    introduction: introduction
                )
                PublicPhotoEditorSection(store: store)
                PublicIntroductionEditorSection(
                    introduction: $introduction,
                    limit: ProfileMediaConfiguration.introductionLimit
                )
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("Edit Profile")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasChanges)
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            if hasChanges {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showDiscardConfirmation = true }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task {
                        if await store.saveIntroductionToAccount(introduction) {
                            introduction = store.publicProfile.introduction
                        }
                    }
                } label: {
                    if store.isProfileSaving {
                        ProgressView()
                    } else {
                        Text("Save")
                    }
                }
                .disabled(!hasChanges || !isValid || store.isProfileSaving)
            }
        }
        .confirmationDialog("Discard Unsaved Changes?", isPresented: $showDiscardConfirmation) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }
}

private struct PublicProfilePreviewSection: View {
    let store: AppStore
    let introduction: String
    @State private var selectedPhoto = 0
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Public Profile Preview", systemImage: "eye")
                    .font(.headline)
                Spacer()
                Text("How other users see you")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }

            if store.publicProfile.photos.isEmpty {
                ContentUnavailableView(
                    "No Public Photos",
                    systemImage: "person.crop.rectangle.badge.plus",
                    description: Text("Photos you add below will appear here immediately.")
                )
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                TabView(selection: $selectedPhoto) {
                    ForEach(Array(store.publicProfile.photos.enumerated()), id: \.element.id) { index, photo in
                        ManagedPhotoImage(store: store, photo: photo)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .frame(height: 360)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .onAppear { selectPrimaryPhoto() }
                .onChange(of: store.publicProfile.photos) { _, photos in
                    selectedPhoto = min(selectedPhoto, max(0, photos.count - 1))
                }
            }

            HStack(spacing: 12) {
                CurrentUserAvatar(store: store)
                    .frame(width: 58, height: 58)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.draft.nickname.isEmpty ? String(localized: "Demo User", defaultValue: "演示用户") : store.draft.nickname)
                        .font(.title.bold())
                    Text(LocationCatalog.city(id: store.draft.cityID)?.displayName ?? String(localized: "No city selected", defaultValue: "尚未选择城市"))
                        .foregroundStyle(theme.secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("About Me").font(.headline)
                Text(introduction.isEmpty ? String(localized: "No introduction yet.", defaultValue: "还没有填写个人介绍。") : introduction)
                    .foregroundStyle(introduction.isEmpty ? theme.secondaryText : theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(16)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

    }

    private func selectPrimaryPhoto() {
        selectedPhoto = store.publicProfile.photos.firstIndex(where: \.isPrimary) ?? 0
    }
}

private struct PublicIntroductionEditorSection: View {
    @Binding var introduction: String
    let limit: Int

    private var isValid: Bool { introduction.count <= limit }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("About Me").font(.title2.bold())
                Spacer()
                Text("\(introduction.count)/\(limit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isValid ? Color.secondary : Color.red)
            }
            TextEditor(text: $introduction)
                .frame(minHeight: 170)
                .padding(10)
                .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(isValid ? Color.secondary.opacity(0.2) : Color.red, lineWidth: 1)
                }
                .accessibilityLabel(Text("About Me"))
            Text("Share your personality, lifestyle, and the kind of connection you're looking for. Changes appear in the preview above.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
