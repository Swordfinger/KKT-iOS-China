import SwiftUI
import PhotosUI
import UIKit
import CryptoKit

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

    static let empty = EditablePublicProfile(introduction: "", photos: [])
}

enum ProfileMediaConfiguration {
    static let introductionLimit = 500
    static let maximumPhotoCount: Int? = nil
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
    case simulatedUploadFailure

    var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取这张照片，请选择 JPEG、HEIF 或 PNG 图片。"
        case .duplicatePhoto: "这张照片已经添加过了。"
        case .unauthorized: "只能修改自己的个人资料。"
        case .introductionTooLong: "“关于我”超过字数上限。"
        case .simulatedUploadFailure: "演示上传失败，请重试。"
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
        try? FileManager.default.removeItem(at: userDirectory(ownerUserID: ownerUserID))
    }

    private func save(_ profile: EditablePublicProfile, ownerUserID: String) throws {
        try authorize(profile.photos, ownerUserID: ownerUserID)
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
        .accessibilityLabel(photo.isPrimary ? "主照片" : "个人照片")
    }
}

struct PhotoManagementView: View {
    @Bindable var store: AppStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var previewIndex = 0
    @State private var isPreviewPresented = false
    @State private var photoToDelete: ManagedProfilePhoto?
    @State private var isReordering = false

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("个人照片").font(.title2.bold())
                    Text("首张主照片会用于“我的”和公开资料。当前为本地演示存储，不代表已同步到云端。")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                }

                if store.publicProfile.photos.isEmpty {
                    ContentUnavailableView(
                        "还没有照片",
                        systemImage: "person.crop.rectangle.badge.plus",
                        description: Text("添加几张自然、清晰的照片，让别人更好地认识你。")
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
                    maxSelectionCount: ProfileMediaConfiguration.maximumPhotoCount ?? 0,
                    matching: .images
                ) {
                    Label("添加照片", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
                .controlSize(.large)
                .onChange(of: pickerItems) { _, items in
                    Task {
                        for item in items {
                            let uploadID = store.beginProfileUpload()
                            do {
                                guard let data = try await item.loadTransferable(type: Data.self) else {
                                    throw ProfileStorageError.invalidImage
                                }
                                await store.importProfilePhoto(data: data, uploadID: uploadID)
                            } catch {
                                store.failProfileUpload(uploadID, error: error)
                            }
                        }
                        pickerItems = []
                    }
                }

                if !store.publicProfile.photos.isEmpty {
                    Button("调整照片顺序", systemImage: "arrow.up.arrow.down") { isReordering = true }
                        .buttonStyle(.bordered)
                }

                ForEach(store.pendingProfileUploads) { upload in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(upload.errorMessage == nil ? "正在处理照片" : "照片上传失败")
                            Spacer()
                            if upload.errorMessage != nil {
                                Button("重试") { store.retryUpload(upload.id) }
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
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("照片管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isPreviewPresented) {
            PhotoPreviewView(store: store, selectedIndex: $previewIndex)
        }
        .sheet(isPresented: $isReordering) {
            PhotoReorderView(store: store)
        }
        .confirmationDialog("删除这张照片？", isPresented: Binding(
            get: { photoToDelete != nil },
            set: { if !$0 { photoToDelete = nil } }
        ), titleVisibility: .visible) {
            Button("删除照片", role: .destructive) {
                if let photoToDelete { store.deleteProfilePhoto(photoToDelete.id) }
                photoToDelete = nil
            }
            Button("取消", role: .cancel) { photoToDelete = nil }
        } message: {
            Text("照片会从当前资料和本地演示存储中移除。")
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
                            Label("主照片", systemImage: "star.fill")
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
                    Button("设为主照片", systemImage: "star") { store.setPrimaryPhoto(photo.id) }
                }
                Button("删除", systemImage: "trash", role: .destructive) { photoToDelete = photo }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .padding(7)
            }
            .accessibilityLabel("管理第 \(index + 1) 张照片")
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
                        .accessibilityLabel("第 \(index + 1) 张照片，共 \(store.publicProfile.photos.count) 张")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(theme.canvas)
            .navigationTitle("照片预览")
            .toolbar { Button("完成") { dismiss() } }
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
                        Text(photo.isPrimary ? "主照片" : "个人照片")
                    }
                }
                .onMove { store.moveProfilePhotos(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("调整顺序")
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

struct EditPublicProfileView: View {
    @Bindable var store: AppStore
    @State private var introduction: String
    @State private var showDiscardConfirmation = false
    @Environment(\.dismiss) private var dismiss

    init(store: AppStore) {
        self.store = store
        _introduction = State(initialValue: store.publicProfile.introduction)
    }

    private var hasChanges: Bool { introduction != store.publicProfile.introduction }
    private var isValid: Bool { introduction.count <= ProfileMediaConfiguration.introductionLimit }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $introduction)
                    .frame(minHeight: 190)
                    .accessibilityLabel("关于我")
                HStack {
                    Text("可以写写你的性格、生活方式，以及期待怎样的连接。")
                    Spacer()
                    Text("\(introduction.count)/\(ProfileMediaConfiguration.introductionLimit)")
                        .foregroundStyle(isValid ? Color.secondary : Color.red)
                }
                .font(.caption)
            } header: {
                Text("关于我")
            }

            Section("写作提示（可选）") {
                Text("• 理想周末是什么样？\n• 最近投入的一件事是什么？\n• 希望两个人如何相处？")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("编辑资料")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    if hasChanges { showDiscardConfirmation = true } else { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    Task {
                        if await store.saveIntroductionToAccount(introduction) { dismiss() }
                    }
                }
                .disabled(!hasChanges || !isValid || store.isProfileSaving)
            }
        }
        .confirmationDialog("放弃未保存的修改？", isPresented: $showDiscardConfirmation) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
    }
}

struct MyPublicProfileView: View {
    @Bindable var store: AppStore
    @State private var selectedPhoto = 0
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if store.publicProfile.photos.isEmpty {
                    ContentUnavailableView("暂无公开照片", systemImage: "person.crop.rectangle", description: Text("前往照片管理添加照片。"))
                        .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    TabView(selection: $selectedPhoto) {
                        ForEach(Array(store.publicProfile.photos.enumerated()), id: \.element.id) { index, photo in
                            ManagedPhotoImage(store: store, photo: photo)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 28))
                }

                Text(store.draft.nickname.isEmpty ? "演示用户" : store.draft.nickname)
                    .font(.largeTitle.bold())
                Text(LocationCatalog.city(id: store.draft.cityID)?.displayName ?? "尚未选择城市")
                    .foregroundStyle(theme.secondaryText)

                VStack(alignment: .leading, spacing: 8) {
                    Text("关于我").font(.headline)
                    Text(store.publicProfile.introduction.isEmpty ? "还没有填写个人介绍。" : store.publicProfile.introduction)
                        .foregroundStyle(store.publicProfile.introduction.isEmpty ? theme.secondaryText : theme.primaryText)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("公开资料预览")
        .navigationBarTitleDisplayMode(.inline)
    }
}

