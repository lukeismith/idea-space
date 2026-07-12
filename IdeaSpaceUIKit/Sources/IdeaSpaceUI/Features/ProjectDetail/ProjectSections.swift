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
        .fullScreenCover(item: $viewing) { attachment in PhotoViewer(attachment: attachment) }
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

private struct PhotoViewer: View {
    let attachment: Attachment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let data = attachment.data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 44))
                    .foregroundStyle(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white, .black.opacity(0.4))
                    .padding(Theme.Spacing.m)
            }
        }
    }
}
