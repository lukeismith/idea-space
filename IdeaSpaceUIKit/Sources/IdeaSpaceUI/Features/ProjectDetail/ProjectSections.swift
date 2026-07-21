import SwiftUI
import SwiftData
import PhotosUI
import UIKit
import IdeaSpaceCore

// MARK: - Materials

/// DIY materials/tools checklist: toggle acquired, add/edit/delete, remaining
/// count in the header.
struct MaterialsSection: View {
    let project: Project

    @Environment(\.modelContext) private var modelContext
    @State private var editing: IdeaSpaceCore.Material?
    @State private var showAdd = false

    private var materials: [IdeaSpaceCore.Material] {
        (project.materials ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }
    private var remaining: Int { materials.filter { !$0.isAcquired }.count }

    var body: some View {
        SectionCard(title: "Materials", systemImage: "shippingbox", accessory: AnyView(headerAccessory)) {
            VStack(spacing: Theme.Spacing.s) {
                if materials.isEmpty {
                    Text("No materials yet.")
                        .font(Theme.Font.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(materials) { material in
                        MaterialRow(material: material, onToggle: { toggle(material) })
                            .contextMenu {
                                Button { editing = material } label: { Label("Edit", systemImage: "pencil") }
                                Button(role: .destructive) { delete(material) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
                Button { showAdd = true } label: {
                    Label("Add material", systemImage: "plus.circle")
                        .font(Theme.Font.subheadline)
                }
                .tint(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $showAdd) { MaterialEditorSheet(material: nil, project: project) }
        .sheet(item: $editing) { material in MaterialEditorSheet(material: material, project: project) }
    }

    @ViewBuilder private var headerAccessory: some View {
        if !materials.isEmpty {
            Text(remaining == 0 ? "All set" : "\(remaining) to get")
                .font(Theme.Font.numeric)
                .foregroundStyle(remaining == 0 ? Theme.success : Theme.secondaryText)
        }
    }

    private func toggle(_ material: IdeaSpaceCore.Material) {
        material.isAcquired.toggle()
        Haptics.tick()
        try? modelContext.save()
    }

    private func delete(_ material: IdeaSpaceCore.Material) {
        modelContext.delete(material)
        try? modelContext.save()
    }
}

private struct MaterialRow: View {
    let material: IdeaSpaceCore.Material
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button(action: onToggle) {
                Image(systemName: material.isAcquired ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(material.isAcquired ? Theme.success : Theme.separator)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(material.name.isEmpty ? "Untitled" : material.name)
                    .font(Theme.Font.body)
                    .foregroundStyle(material.isAcquired ? Theme.secondaryText : Theme.primaryText)
                    .strikethrough(material.isAcquired, color: Theme.secondaryText)
                if let quantity = material.quantity, !quantity.isEmpty {
                    Text(quantity)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct MaterialEditorSheet: View {
    let material: IdeaSpaceCore.Material?
    let project: Project

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var quantity = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Quantity (optional)", text: $quantity)
            }
            .navigationTitle(material == nil ? "Add material" : "Edit material")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let material {
                    name = material.name
                    quantity = material.quantity ?? ""
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let trimmedQuantity = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        if let material {
            material.name = trimmedName
            material.quantity = trimmedQuantity.isEmpty ? nil : trimmedQuantity
        } else {
            let new = IdeaSpaceCore.Material(
                name: trimmedName,
                quantity: trimmedQuantity.isEmpty ? nil : trimmedQuantity,
                orderIndex: (project.materials ?? []).count
            )
            new.project = project
            modelContext.insert(new)
        }
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Notes

/// Rich-text notes over the iOS 26 `TextEditor(text: Binding<AttributedString>)`.
/// Edits are mirrored into `project.notes` (encoded) and `project.notesPlainText`
/// on change, and persisted on disappear (design §2.3).
struct ProjectNotesSection: View {
    let project: Project

    @Environment(\.modelContext) private var modelContext
    @State private var text = AttributedString()
    @State private var loaded = false

    var body: some View {
        SectionCard(title: "Notes", systemImage: "note.text") {
            TextEditor(text: $text)
                .frame(minHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(Theme.Spacing.s)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: 1)
                )
                .onChange(of: text) { _, newValue in
                    // `loaded` is already true when the onAppear assignment's
                    // change event arrives, so also skip no-op write-backs —
                    // they would dirty the model (and CloudKit) on every visit.
                    guard loaded else { return }
                    let encoded = RichText.encode(newValue)
                    guard encoded != project.notes else { return }
                    project.notes = encoded
                    project.notesPlainText = String(newValue.characters)
                }
        }
        .onAppear {
            text = RichText.decode(project.notes)
            loaded = true
        }
        .onDisappear { try? modelContext.save() }
    }
}

// MARK: - Photos

/// Horizontal thumbnails of the project's photo attachments, a PhotosPicker to
/// add, tap-to-view full screen, and delete via context menu.
struct ProjectPhotosSection: View {
    let project: Project

    @Environment(\.modelContext) private var modelContext
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var viewing: Attachment?
    @State private var inspecting: Attachment?

    private var photos: [Attachment] {
        (project.attachments ?? [])
            .filter { $0.type == .photo && $0.data != nil }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        SectionCard(title: "Photos", systemImage: "photo.on.rectangle", accessory: AnyView(picker)) {
            if photos.isEmpty {
                Text("No photos yet.")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.s) {
                        ForEach(photos) { attachment in
                            Thumbnail(attachment: attachment)
                                .onTapGesture { viewing = attachment }
                                .contextMenu {
                                    Button { inspecting = attachment } label: {
                                        Label("Image details", systemImage: "info.circle")
                                    }
                                    Button(role: .destructive) { delete(attachment) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
            }
        }
        .onChange(of: pickerItems) { _, items in importPicked(items) }
        // Snapshot the ordered strip so the viewer pages the same set/order the
        // thumbnails show; `attachment` is the initially tapped page.
        .fullScreenCover(item: $viewing) { attachment in PhotoViewer(photos: photos, initial: attachment) }
        .sheet(item: $inspecting) { attachment in ImageEnrichmentDetailView(attachment: attachment) }
    }

    private var picker: some View {
        PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .images) {
            Label("Add", systemImage: "plus")
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.accent)
        }
    }

    private func importPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let attachment = Attachment(type: .photo)
                    attachment.data = (try? ImageProcessor.compress(data)) ?? data
                    attachment.project = project
                    modelContext.insert(attachment)
                }
            }
            try? modelContext.save()
            pickerItems = []
            ImageEnrichmentService.sweep(context: modelContext)
        }
    }

    private func delete(_ attachment: Attachment) {
        modelContext.delete(attachment)
        try? modelContext.save()
    }
}

private struct Thumbnail: View {
    let attachment: Attachment

    var body: some View {
        Group {
            if let data = attachment.data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(width: 88, height: 88)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }
}

/// Full-screen, Photos-style viewer over an ordered snapshot of the project's
/// photos. Left/right pages between them (`.page` TabView); a downward drag
/// pulls the content away, fades the backdrop, and dismisses past a threshold
/// or on a strong flick.
///
/// Gesture conflict: the dismiss drag runs `.simultaneousGesture` alongside the
/// TabView's own paging. `lockedAxis` commits the drag to one axis once it has
/// clearly moved (>12pt) — a horizontal (paging) drag never translates the
/// dismiss state, and it resets cleanly on release so a page-swipe can't leave a
/// half-dragged viewer. Reduce Motion drops the follow/scale and gives
/// opacity-only feedback.
private struct PhotoViewer: View {
    let photos: [Attachment]

    // Selection type follows `Attachment.ID` so paging tags and the initial
    // value stay in lock-step regardless of the model's id representation.
    @State private var selection: Attachment.ID
    @State private var drag: CGSize = .zero
    @State private var lockedAxis: Axis?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Release past this downward translation, or a downward flick whose
    // projected end clears `dismissFlick`, closes the viewer.
    private let dismissDistance: CGFloat = 120
    private let dismissFlick: CGFloat = 350
    private let axisCommit: CGFloat = 12

    init(photos: [Attachment], initial: Attachment) {
        self.photos = photos
        _selection = State(initialValue: initial.id)
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(backdropOpacity)
                .ignoresSafeArea()

            TabView(selection: $selection) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, attachment in
                    page(for: attachment, index: index)
                        .tag(attachment.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .scaleEffect(reduceMotion ? 1 : contentScale)
            .offset(reduceMotion ? .zero : drag)
        }
        .simultaneousGesture(dismissDrag)
        .overlay(alignment: .top) { positionIndicator }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white, .black.opacity(0.4))
                    .padding(Theme.Spacing.m)
            }
        }
        .onAppear { if photos.isEmpty { dismiss() } }
    }

    @ViewBuilder private func page(for attachment: Attachment, index: Int) -> some View {
        Group {
            if let data = attachment.data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 44))
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private var positionIndicator: some View {
        if photos.count > 1 {
            Text("\(currentIndex + 1) of \(photos.count)")
                .font(Theme.Font.numeric)
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Spacing.s)
                .padding(.vertical, Theme.Spacing.xs)
                .background(.black.opacity(0.35), in: Capsule())
                .padding(.top, Theme.Spacing.s)
                // Fade the chrome away with the pull-down.
                .opacity(1 - Double(dragProgress))
                .accessibilityHidden(true)
        }
    }

    // MARK: Drag-to-dismiss

    private var dismissDrag: some Gesture {
        DragGesture()
            .onChanged { value in
                if lockedAxis == nil {
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    guard max(dx, dy) > axisCommit else { return }
                    lockedAxis = dy > dx ? .vertical : .horizontal
                }
                if lockedAxis == .vertical { drag = value.translation }
            }
            .onEnded { value in
                defer { lockedAxis = nil }
                // Horizontal (paging) or never-committed: guarantee no lingering
                // half-drag.
                guard lockedAxis == .vertical else {
                    if drag != .zero { withAnimation(settle) { drag = .zero } }
                    return
                }
                if drag.height > dismissDistance || value.predictedEndTranslation.height > dismissFlick {
                    dismiss()
                } else {
                    withAnimation(settle) { drag = .zero }
                }
            }
    }

    // MARK: Derived progress

    /// 0 at rest, 1 at the dismiss threshold; downward only.
    private var dragProgress: CGFloat {
        guard drag.height > 0 else { return 0 }
        return min(drag.height / dismissDistance, 1)
    }
    private var backdropOpacity: Double { 1 - Double(dragProgress) * 0.9 }
    private var contentScale: CGFloat { 1 - dragProgress * 0.15 } // 0.85 floor
    private var currentIndex: Int { photos.firstIndex { $0.id == selection } ?? 0 }
    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.3, dampingFraction: 0.8)
    }
}
