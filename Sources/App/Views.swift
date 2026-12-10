import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    let onSize: (CGSize) -> Void

    var body: some View {
        VStack(spacing: 0) {
            InputRow(model: model).padding(.horizontal, 16).padding(.vertical, 14)
            if model.showLibrary {
                Divider().opacity(0.5)
                LibraryPane(model: model, height: 340).padding(10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if model.phase != .idle {
                Divider().opacity(0.5)
                ResultPane(model: model).padding(16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            HintsBar(model: model).padding(.horizontal, 16).padding(.bottom, 10).padding(.top, 2)
        }
        .frame(width: 620)
        .glassEffect(.regular, in: .rect(cornerRadius: Theme.radius))
        .overlay(alignment: .bottom) { ToastView(text: model.toast).offset(y: 18) }
        .background { KeyCommands(model: model) }
        .padding(Theme.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }
}

// MARK: Composants

struct InputRow: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // L'icône reste dans la mise en page (ligne de base du champ) ; l'orbe la recouvre pendant le travail.
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .opacity(model.isBusy ? 0 : 1)
                .overlay {
                    if model.isBusy {
                        ThinkingOrb(state: model.phase == .streaming ? .composing : .shaping, size: .px20)
                            .accessibilityLabel(Text("Brief réfléchit…"))
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: model.isBusy)
            TextField("Ton idée brute…", text: $model.input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .lineLimit(1...7)
                .focused($focused)
                .onSubmit { model.submit() }
            ModelChip(model: model)
        }
        .onChange(of: model.focusToken, initial: true) { focused = true }
    }
}

struct ModelChip: View {
    @Bindable var model: AppModel

    var body: some View {
        Button {
            withAnimation(Theme.spring) { model.model = model.model == .sonnet ? .haiku : .sonnet }
        } label: {
            Text(model.model.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.quaternary.opacity(0.6), in: .capsule)
                .contentTransition(.numericText())
        }
        .buttonStyle(.plain)
        .help("Modèle par défaut (⌥⌘↩ force Haiku)")
    }
}

struct ResultPane: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .failed(let message) = model.phase {
                HStack(alignment: .firstTextBaseline) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    if model.needsSetup {
                        Button("Réparer…") { model.onSetup() }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                    }
                }
            } else if model.output.prompt.isEmpty {
                ThinkingLines()
            } else {
                ScrollView {
                    Text(model.output.prompt)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !model.output.criteria.isEmpty {
                FoldBlock(title: "Critères d'acceptation", icon: "checkmark.circle", items: model.output.criteria)
            }
            if !model.output.questions.isEmpty {
                FoldBlock(title: "À trancher par toi", icon: "questionmark.circle", items: model.output.questions, startOpen: true)
            }
            if model.phase == .done {
                ActionRow(model: model).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            }
        }
    }
}

struct ThinkingLines: View {
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([0.92, 0.78, 0.55], id: \.self) { w in
                RoundedRectangle(cornerRadius: 4)
                    .fill(.quaternary)
                    .frame(height: 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scaleEffect(x: w, anchor: .leading)
                    .opacity(phase ? 0.45 : 1)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { phase = true }
        }
    }
}

struct FoldBlock: View {
    let title: LocalizedStringKey
    let icon: String
    let items: [String]
    var startOpen = false
    @State private var open: Bool?

    var body: some View {
        let isOpen = open ?? startOpen
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(Theme.spring) { open = !isOpen }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Image(systemName: icon).foregroundStyle(Theme.accent)
                    Text(title)
                    Text(verbatim: "\(items.count)").foregroundStyle(.tertiary)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "•").foregroundStyle(.tertiary)
                            Text(item).textSelection(.enabled)
                        }
                    }
                }
                .font(.system(size: 13))
                .padding(.leading, 15)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }
}

struct ActionRow: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Button("Copier", systemImage: "doc.on.doc") { model.copyAndClose() }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
            Button("Coller", systemImage: "arrow.down.doc") { model.pasteResult() }
                .buttonStyle(.glass)
            Button {
                model.toggleFavorite()
            } label: {
                Image(systemName: model.currentFavorite ? "star.fill" : "star")
                    .foregroundStyle(model.currentFavorite ? .yellow : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.glass)
            .help("Favori (⌘D)")
            Button("Refaire", systemImage: "arrow.clockwise") {
                model.resultInput = ""
                model.optimize()
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .controlSize(.small)
    }
}

struct LibraryPane: View {
    @Bindable var model: AppModel
    let height: CGFloat
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher dans \(model.libraryTotal) prompts…", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
                    .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
                    .onSubmit { model.useSelection() }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Theme.inner))

            FilterBar(selection: $model.filter)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.library) { record in
                            LibraryRow(model: model, record: record, selected: record.id == model.selection)
                                .id(record.id)
                        }
                        if model.library.isEmpty {
                            (model.query.isEmpty ? Text("Aucun prompt pour l'instant.") : Text("Aucun résultat."))
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 24)
                        }
                    }
                }
                .onChange(of: model.selection) { _, id in withAnimation(.snappy) { proxy.scrollTo(id) } }
            }
            .frame(height: height)
        }
        .onAppear { searchFocused = true }
    }
}

/// Filtres de la bibliothèque : indicateur de verre qui glisse vers le filtre actif.
struct FilterBar: View {
    @Binding var selection: LibraryFilter
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LibraryFilter.allCases, id: \.self) { f in
                Button {
                    withAnimation(Theme.spring) { selection = f }
                } label: {
                    Text(f.label)
                        .font(.system(size: 11.5, weight: selection == f ? .semibold : .regular))
                        .foregroundStyle(selection == f ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if selection == f {
                                Capsule().fill(Theme.accent.opacity(0.16))
                                    .matchedGeometryEffect(id: "indicator", in: indicator)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(.quaternary.opacity(0.4), in: .capsule)
    }
}

struct LibraryRow: View {
    @Bindable var model: AppModel
    let record: PromptRecord
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.text)
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    if record.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    if !record.project.isEmpty {
                        Text(record.project)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Theme.accent.opacity(0.14), in: .capsule)
                            .foregroundStyle(Theme.accent)
                    }
                    ForEach(record.tags.prefix(2), id: \.self) { Text(verbatim: "#\($0)") }
                    Text(record.createdAt, format: .relative(presentation: .named))
                    if record.source == .brief && !record.optimized.isEmpty {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            if hover || selected {
                HStack(spacing: 2) {
                    iconButton(record.favorite ? "star.fill" : "star", "Favori") { model.setFavorite(id: record.id, !record.favorite) }
                    iconButton("arrow.uturn.left", "Retravailler") { model.load(record) }
                    iconButton("trash", "Supprimer") { model.delete(record) }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(selected || hover ? AnyShapeStyle(.quaternary.opacity(0.7)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Theme.inner))
        .contentShape(.rect)
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hover = h } }
        .onTapGesture { model.use(record) }
        .help("Clic : copier · ↩ : copier la sélection")
    }

    private func iconButton(_ symbol: String, _ help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

struct HintsBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            ForEach(hints, id: \.0) { key, label in
                HStack(spacing: 4) {
                    Text(verbatim: key).fontWeight(.semibold)
                    Text(label)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.tertiary)
        .contentTransition(.opacity)
    }

    private var hints: [(String, LocalizedStringKey)] {
        if model.isBusy { return [("Esc", "annuler")] }
        if model.showLibrary { return [("↑↓", "choisir"), ("↩", "copier"), ("⌘L", "composer"), ("Esc", "retour")] }
        if model.resultIsFresh { return [("↩", "copier"), ("⌥↩", "coller"), ("⌘D", "favori"), ("⌘L", "bibliothèque")] }
        return [("⌘↩", "optimiser"), ("⌥⌘↩", "rapide"), ("⌘L", "bibliothèque"), ("Esc", "fermer")]
    }
}

struct ToastView: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Raccourcis du panneau, portés par des boutons invisibles.
struct KeyCommands: View {
    @Bindable var model: AppModel

    var body: some View {
        Group {
            Button { model.optimize() } label: { Text(verbatim: "") }.keyboardShortcut(.return, modifiers: .command)
            Button { model.optimize(fast: true) } label: { Text(verbatim: "") }.keyboardShortcut(.return, modifiers: [.command, .option])
            Button { model.pasteResult() } label: { Text(verbatim: "") }.keyboardShortcut(.return, modifiers: .option)
            Button { model.toggleLibrary() } label: { Text(verbatim: "") }.keyboardShortcut("l", modifiers: .command)
            Button { model.toggleFavorite() } label: { Text(verbatim: "") }.keyboardShortcut("d", modifiers: .command)
            Button { model.reset() } label: { Text(verbatim: "") }.keyboardShortcut("n", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
