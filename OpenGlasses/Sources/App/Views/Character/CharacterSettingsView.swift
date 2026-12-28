import PhotosUI
import SwiftUI

/// Settings → Look & Feel → Experimental → Character (Plan OJ): the wearer's own sticker for each mood, and how it
/// moves.
struct CharacterSettingsView: View {
    @ObservedObject private var store = CharacterStore.shared
    @State private var previewed: CharacterMood = .ready
    @State private var confirmsRemoval = false
    @State private var onLens = Config.characterOnLensEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var character: CharacterProfile { store.character }

    var body: some View {
        Form {
            master
            if store.isOn {
                if !character.isEmpty { preview }
                moods
                if !character.offered.isEmpty { addMood }
                movement
                if Config.glassesDisplayEnabled { lens }
            }
            if !character.isEmpty { removal }
        }
        .navigationTitle("Character")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear { store.loadIfNeeded() }
        .onChange(of: character.listed) { _, listed in
            if !listed.contains(previewed) { previewed = .ready }
        }
    }

    private var master: some View {
        Section {
            Toggle("Show My Character", isOn: Binding(get: { store.isOn }, set: store.setOn))
                .accessibilityIdentifier("character-on")
        } footer: {
            Text("Your character takes the logo's place in the session card, where you see what the assistant is doing. It stays hidden while Field Assist or Medical Compliance is on.")
        }
    }

    private var preview: some View {
        Section {
            CharacterPreview(mood: previewed, store: store)
            Picker("Try a mood", selection: $previewed) {
                ForEach(character.listed) { Text($0.title).tag($0) }
            }
        }
    }

    private var moods: some View {
        Section {
            ForEach(character.listed) { mood in
                NavigationLink {
                    CharacterMoodView(mood: mood)
                } label: {
                    CharacterMoodRow(mood: mood, store: store)
                }
            }
        } header: {
            Text("Moods")
        } footer: {
            Text("Add a sticker for each mood, such as your Memoji. One is enough to start: a mood without its own uses the one in Ready.")
        }
    }

    private var addMood: some View {
        Section {
            Menu {
                ForEach(character.offered) { mood in
                    Button(mood.title) { store.addMood(mood) }
                }
            } label: {
                WrappingRowLabel(title: "Add a Mood", systemImage: "plus")
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("character-add-mood")
        }
    }

    private var movement: some View {
        Section {
            Picker("Movement", selection: Binding(get: { character.strength }, set: store.setStrength)) {
                ForEach(CharacterStrength.allCases) { Text($0.title).tag($0) }
            }
        } footer: {
            if reduceMotion {
                Text("Reduce Motion is on in iOS Settings, so your character stays still.")
            } else {
                Text("You can choose a different movement for any one mood. Your character stays still in Low Power Mode.")
            }
        }
    }

    /// Only with the glasses display switched on: there is nothing to choose without one.
    private var lens: some View {
        Section {
            Toggle("Show on Glasses Display", isOn: $onLens)
                .accessibilityIdentifier("character-on-lens")
                .onChange(of: onLens) { _, on in Config.characterOnLensEnabled = on }
        } footer: {
            Text("A small, still picture above Listening and Thinking. While it shows, your words appear on the display about once a second.")
        }
    }

    private var removal: some View {
        Section {
            Button("Remove Character", role: .destructive) { confirmsRemoval = true }
                .confirmationDialog("Remove your character?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        store.deleteAll()
                        CharacterPictures.forget()
                    }
                } message: {
                    Text("Every sticker and choice on this screen is deleted from Avenkin. Your Memoji and photos are not touched.")
                }
        } footer: {
            if Config.glassesDisplayEnabled, onLens {
                Text("Your stickers stay on this phone and in its backup, apart from the small picture sent to your glasses. They are never sent to an AI model.")
            } else {
                Text("Your stickers stay on this phone and in its backup. They are never sent to an AI model.")
            }
        }
    }
}

/// The character large enough to judge.
private struct CharacterPreview: View {
    let mood: CharacterMood
    @ObservedObject var store: CharacterStore
    @StateObject private var quiet = PlaybackActivityMonitor()

    var body: some View {
        CharacterMark(mood: mood, side: 120, store: store, activity: quiet) {
            Image(systemName: "face.dashed")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }
}

private struct CharacterMoodRow: View {
    let mood: CharacterMood
    @ObservedObject var store: CharacterStore
    @ScaledMetric(relativeTo: .body) private var thumb: CGFloat = 40

    var body: some View {
        let stickers = store.character.choice(for: mood).stickers
        HStack(spacing: 12) {
            Group {
                if let first = stickers.first, let picture = CharacterPictures.picture(first, in: store) {
                    CharacterPicture(sticker: first, picture: picture)
                } else {
                    Image(systemName: "face.dashed").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: min(thumb, 60), height: min(thumb, 60))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(mood.title)
                Text(mood.explanation).font(.caption).foregroundStyle(OGTheme.secondaryLabel)
            }
            Spacer(minLength: 4)
            if stickers.count > 1 {
                Text(stickers.count, format: .number).foregroundStyle(OGTheme.secondaryLabel)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mood.title)
        .accessibilityValue(stickers.isEmpty ? String(localized: "No sticker") : String(localized: "\(stickers.count) stickers"))
        .accessibilityHint(mood.explanation)
    }
}

/// One mood: its stickers, and its own movement.
struct CharacterMoodView: View {
    let mood: CharacterMood
    @ObservedObject private var store = CharacterStore.shared
    @State private var picking = false
    @State private var photo: PhotosPickerItem?
    @State private var message: String?
    @State private var confirmsRemoval = false
    @ScaledMetric(relativeTo: .body) private var cell: CGFloat = 84
    @Environment(\.dismiss) private var dismiss

    private var choice: CharacterMoodChoice { store.character.choice(for: mood) }
    private var isFull: Bool { choice.stickers.count >= CharacterProfile.mostPerMood }

    var body: some View {
        Form {
            if !store.character.isEmpty {
                Section { CharacterPreview(mood: mood, store: store) }
            }
            stickers
            Section {
                Picker("Movement", selection: Binding(get: { choice.movement }, set: { store.setMovement($0, for: mood) })) {
                    Text("Same as Character").tag(CharacterMovement?.none)
                    ForEach(CharacterMovement.allCases) { Text($0.title).tag(Optional($0)) }
                }
                // A page of choices, so a long name wraps rather than being cut off at large text sizes.
                .pickerStyle(.navigationLink)
            }
            if !mood.isCore {
                Section {
                    Button("Remove Mood", role: .destructive) { confirmsRemoval = true }
                        .confirmationDialog("Remove this mood and its stickers?", isPresented: $confirmsRemoval,
                                            titleVisibility: .visible) {
                            Button("Remove", role: .destructive) {
                                dismiss()
                                store.removeMood(mood)
                            }
                        }
                }
            }
        }
        .navigationTitle(mood.title)
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .sheet(isPresented: $picking) { StickerSheet { add($0) } }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { add(data) }
                else { message = String(localized: "That picture couldn't be opened.") }
            }
        }
    }

    private var stickers: some View {
        Section {
            if !choice.stickers.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: min(cell, 140)), spacing: 12)], spacing: 12) {
                    ForEach(Array(choice.stickers.enumerated()), id: \.element.id) { index, sticker in
                        stickerCell(sticker, number: index + 1)
                    }
                }
                .padding(.vertical, 4)
            }
            if isFull {
                Text("This mood has \(CharacterProfile.mostPerMood) stickers, the most it can hold.")
                    .foregroundStyle(OGTheme.secondaryLabel)
            } else {
                Button { message = nil; picking = true } label: { WrappingRowLabel(title: "Add a Sticker", systemImage: "face.smiling") }
                    .accessibilityIdentifier("character-add-sticker")
                PhotosPicker(selection: $photo, matching: .images) {
                    WrappingRowLabel(title: "Choose from Photos", systemImage: "photo")
                }
            }
            if let message { Text(message).foregroundStyle(OGTheme.errorLabel) }
        } header: {
            Text("Stickers")
        } footer: {
            Text("\(mood.explanation). With more than one, your character shows a different one each time.")
        }
    }

    private func stickerCell(_ sticker: CharacterSticker, number: Int) -> some View {
        Menu {
            Button("Remove Sticker", systemImage: "trash", role: .destructive) { store.remove(sticker, from: mood) }
        } label: {
            Group {
                if let picture = CharacterPictures.picture(sticker, in: store) {
                    CharacterPicture(sticker: sticker, picture: picture)
                } else {
                    Image(systemName: "questionmark").foregroundStyle(OGTheme.secondaryLabel)
                }
            }
            .frame(width: min(cell, 140) - 12, height: min(cell, 140) - 12)
            .contentShape(.rect)
        }
        .accessibilityLabel("Sticker \(number)")
        .accessibilityHint("Opens a menu to remove it.")
    }

    private func add(_ data: Data) {
        Task {
            switch await store.add(data, to: mood) {
            case .added: message = nil
            case .full: message = String(localized: "This mood is full. Remove a sticker to add another.")
            case .unreadable: message = String(localized: "That picture couldn't be opened.")
            case .notSaved: message = String(localized: "That sticker couldn't be saved. Check the phone's free space, then try again.")
            }
        }
    }
}

/// The emoji keyboard, with one job: tap a sticker and it is added.
private struct StickerSheet: View {
    let onPicture: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    StickerField { data in
                        onPicture(data)
                        dismiss()
                    }
                    .frame(minHeight: 72)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
                    Text("Tap one of your stickers in the emoji keyboard, such as a Memoji. If you don't see them, tap the smiley face on the keyboard, then the sticker button.")
                        .font(.callout)
                        .foregroundStyle(OGTheme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .navigationTitle("Add a Sticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}
