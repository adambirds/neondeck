import DeckCore
import SwiftUI
import TwitchKit

/// The Twitch tab: stream info and presets, live stats and goals, and
/// quick actions (marker, clip, ad, raid, shoutout, announcement).
struct TwitchView: View {
    let twitch: TwitchStore
    let deck: DeckStore
    let hint: (HotkeyAction) -> String?

    @Environment(\.openURL) private var openURL
    @State private var draft = ChannelInfo()
    @State private var categoryQuery = ""
    @State private var categoryResults: [TwitchCategory] = []
    @State private var tagInput = ""
    @State private var naming: TwitchPreset?
    @State private var presetName = ""
    @State private var adLength = 60
    @State private var raidLogin = ""
    @State private var shoutoutLogin = ""
    @State private var announcement = ""
    @State private var announcementColor = "purple"

    private var dirty: Bool { twitch.channel.map { $0 != draft } ?? false }

    var body: some View {
        switch twitch.auth {
        case .signedIn(let user): signedIn(user)
        case .connecting: centered { ProgressView().tint(Neon.cyan) }
        case .waitingForApproval(let code): approval(code)
        case .signedOut: signedOut
        }
    }

    // MARK: - Sign-in

    private var signedOut: some View {
        centered {
            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(Neon.violet)
            Text("CONNECT TWITCH").font(Neon.display(16, weight: .heavy)).tracking(2)
            if twitch.settings.clientID.isEmpty {
                Text("Add your Twitch Client ID in Settings → Twitch first.")
                    .font(Neon.body(13)).foregroundStyle(Neon.dim)
            } else {
                Text("Edit your title, category and tags, run ads, raids and more.")
                    .font(Neon.body(13)).foregroundStyle(Neon.dim)
                Button("Sign in with Twitch") { twitch.signIn() }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.violet)
            }
        }
    }

    private func approval(_ code: DeviceCode) -> some View {
        centered {
            Text("APPROVE ON TWITCH").font(Neon.display(16, weight: .heavy)).tracking(2)
            Text("Open the page and check it shows this code:").font(Neon.body(13)).foregroundStyle(Neon.dim)
            Text(code.userCode)
                .font(Neon.mono(34, weight: .bold))
                .tracking(6)
                .foregroundStyle(Neon.cyan)
                .shadow(color: Neon.cyan, radius: 10)
                .textSelection(.enabled)
            HStack {
                Button("Open twitch.tv/activate") { openURL(code.verificationURL) }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.violet)
                Button("Cancel") { twitch.cancelSignIn() }
            }
            Text("NeonDeck signs in by itself once you approve.").font(Neon.mono(11)).foregroundStyle(Neon.dim)
        }
    }

    private func centered(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 12, content: content)
            .padding(28)
            .frame(maxWidth: 460)
            .background(ChamferShape().fill(Neon.panel))
            .overlay(ChamferShape().stroke(Neon.violet.opacity(0.6), lineWidth: 1.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Signed in

    private func signedIn(_ user: TwitchUser) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 22) {
                        infoSection
                        presetsSection
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 22) {
                        statsSection(user)
                        actionsSection
                    }
                    .frame(width: 330)
                }
            }
            .padding(.bottom, 80)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .bottom) { applyBar }
        .onAppear { if let c = twitch.channel { draft = c } }
        .onChange(of: twitch.channel) { old, new in
            // Take Twitch's version unless there are edits in progress.
            if let new, draft == (old ?? ChannelInfo()) || draft == ChannelInfo() { draft = new }
        }
        .task(id: categoryQuery) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            categoryResults = await twitch.searchCategories(categoryQuery)
        }
        .alert("Save as preset", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $presetName)
            Button("Save") {
                if var preset = naming {
                    preset.name = presetName.isEmpty ? "Preset" : presetName
                    twitch.savePreset(preset)
                }
                naming = nil
            }
            Button("Cancel", role: .cancel) { naming = nil }
        } message: {
            Text("Saves the title, category and tags below.")
        }
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "STREAM INFO", accent: Neon.violet)
            label("Title", note: "\(draft.title.count)/\(ChannelInfo.maxTitleLength)")
            NeonTextField(text: $draft.title, placeholder: "Stream title")
                .onChange(of: draft.title) { _, t in
                    if t.count > ChannelInfo.maxTitleLength { draft.title = String(t.prefix(ChannelInfo.maxTitleLength)) }
                }

            label("Category", note: draft.category?.name ?? "None")
            NeonTextField(text: $categoryQuery, placeholder: "Search categories")
            if !categoryResults.isEmpty && !categoryQuery.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(categoryResults) { category in
                        Button {
                            draft.category = category
                            categoryQuery = ""
                            categoryResults = []
                        } label: {
                            HStack(spacing: 10) {
                                AsyncImage(url: category.boxArtURL.flatMap(URL.init(string:))) { image in
                                    image.resizable()
                                } placeholder: {
                                    Color.black.opacity(0.3)
                                }
                                .frame(width: 26, height: 36)
                                Text(category.name).font(Neon.body(13))
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .background(ChamferShape(cut: 8).fill(Color.black.opacity(0.55)))
            }

            label("Tags", note: "\(draft.tags.count)/\(ChannelInfo.maxTags). Letters and numbers only.")
            if !draft.tags.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(draft.tags, id: \.self) { tag in
                        Button {
                            draft.tags.removeAll { $0 == tag }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag).font(Neon.mono(12, weight: .bold))
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Neon.violet.opacity(0.35)))
                            .overlay(Capsule().stroke(Neon.violet, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            NeonTextField(text: $tagInput, placeholder: "Add tags, separated by commas")
                .onSubmit(addTags)
                .disabled(draft.tags.count >= ChannelInfo.maxTags)

            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ContentLabel.allCases) { label in
                        Toggle(
                            label.name,
                            isOn: Binding(
                                get: { draft.labels.contains(label.rawValue) },
                                set: { on in
                                    if on { draft.labels.insert(label.rawValue) } else { draft.labels.remove(label.rawValue) }
                                }))
                    }
                }
                .font(Neon.body(13))
                .padding(.top, 6)
            } label: {
                Text("CONTENT LABELS\(draft.labels.isEmpty ? "" : " (\(draft.labels.count))")")
                    .font(Neon.display(11, weight: .heavy)).tracking(1.2)
            }
        }
    }

    private func addTags() {
        var tags = draft.tags
        for tag in TwitchTags.parse(tagInput)
        where tags.count < ChannelInfo.maxTags && !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            tags.append(tag)
        }
        draft.tags = tags
        tagInput = ""
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "PRESETS", accent: Neon.magenta,
                trailing: AnyView(
                    Button {
                        presetName = ""
                        naming = TwitchPreset(name: "", title: draft.title, category: draft.category, tags: draft.tags)
                    } label: {
                        Label("SAVE CURRENT", systemImage: "plus").font(Neon.mono(11, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Neon.magenta)))
            if twitch.settings.presets.isEmpty {
                Text("Save a title, category and tags to switch to in one click, e.g. one for coding and one per game.")
                    .font(Neon.body(12)).foregroundStyle(Neon.dim)
            }
            ForEach(Array(twitch.settings.presets.enumerated()), id: \.element.id) { i, preset in
                presetRow(preset, index: i)
            }
        }
    }

    private func presetRow(_ preset: TwitchPreset, index: Int) -> some View {
        let live = twitch.channel.map(preset.matches) ?? false
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset.name.uppercased()).font(Neon.display(12, weight: .heavy)).tracking(1)
                    if live { StatusChip(text: "LIVE", color: Neon.green) }
                    if let combo = hint(.twitchPreset(index)) {
                        Text(combo).font(Neon.mono(9)).foregroundStyle(Neon.dim)
                    }
                }
                Text(preset.title).font(Neon.body(12)).lineLimit(1)
                Text(([preset.category?.name ?? "No category"] + preset.tags).joined(separator: " · "))
                    .font(Neon.mono(10)).foregroundStyle(Neon.dim).lineLimit(1)
            }
            Spacer()
            Menu {
                Button("Update from the fields above") {
                    var p = preset
                    p.title = draft.title
                    p.category = draft.category
                    p.tags = draft.tags
                    twitch.savePreset(p)
                }
                Button("Load into the fields above") { draft = preset.applied(to: draft) }
                Menu("Offer when OBS switches to…") {
                    Button("No scene") { setScene(preset, nil) }
                    ForEach(deck.scenes, id: \.self) { scene in
                        Button {
                            setScene(preset, scene)
                        } label: {
                            if preset.scene == scene {
                                Label(deck.settings.displayName(forScene: scene), systemImage: "checkmark")
                            } else {
                                Text(deck.settings.displayName(forScene: scene))
                            }
                        }
                    }
                }
                Button("Rename") {
                    presetName = preset.name
                    naming = preset
                }
                Divider()
                Button("Move up") { twitch.movePreset(from: index, to: index - 1) }.disabled(index == 0)
                Button("Move down") { twitch.movePreset(from: index, to: index + 1) }
                    .disabled(index == twitch.settings.presets.count - 1)
                Button("Delete", role: .destructive) { twitch.deletePreset(preset) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button("Apply") { twitch.applyPreset(preset) }
                .buttonStyle(.borderedProminent)
                .tint(Neon.magenta)
                .disabled(live || twitch.busy.contains("apply"))
        }
        .padding(10)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(Neon.magenta.opacity(live ? 0.9 : 0.3), lineWidth: 1))
    }

    private func setScene(_ preset: TwitchPreset, _ scene: String?) {
        var p = preset
        p.scene = scene
        twitch.savePreset(p)
    }

    private func statsSection(_ user: TwitchUser) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "CHANNEL", accent: Neon.cyan)
            Text(user.displayName).font(Neon.display(13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 12) {
                stat("Viewers", twitch.viewers.map(String.init) ?? "Offline", color: twitch.isLive ? Neon.red : Neon.dim)
                stat("Followers", twitch.followers.map(String.init) ?? "–", color: Neon.cyan)
            }
            ForEach(twitch.goals) { goal in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text((goal.description.isEmpty ? goal.typeName : goal.description).uppercased())
                            .font(Neon.display(10, weight: .heavy)).tracking(1).lineLimit(1)
                        Spacer()
                        Text("\(goal.current)/\(goal.target)").font(Neon.mono(11, weight: .bold))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.black.opacity(0.5))
                            Capsule()
                                .fill(LinearGradient(colors: [Neon.cyan, Neon.magenta], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(8, geo.size.width * goal.progress))
                                .shadow(color: Neon.magenta.opacity(0.7), radius: 6)
                        }
                    }
                    .frame(height: 8)
                }
            }
            if twitch.goals.isEmpty {
                Text("No active goals. Goals are set up in your Twitch dashboard.")
                    .font(Neon.body(11)).foregroundStyle(Neon.dim)
            }
        }
    }

    private func stat(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Neon.display(20, weight: .black)).foregroundStyle(color)
            Text(title.uppercased()).font(Neon.mono(10)).foregroundStyle(Neon.dim)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "QUICK ACTIONS", accent: Neon.yellow)
            HStack(spacing: 10) {
                NeonTile(
                    title: "Marker", icon: .symbol("bookmark.fill"), accent: Neon.yellow,
                    busy: twitch.busy.contains("marker"), hint: hint(.twitchMarker), height: 76
                ) { twitch.marker() }
                .help("Mark this moment in the VOD")
                NeonTile(
                    title: "Clip", icon: .symbol("scissors"), accent: Neon.yellow, busy: twitch.busy.contains("clip"),
                    height: 76
                ) { twitch.clip() }
                .help("Clip the last moments of the stream")
            }
            .disabled(!twitch.isLive)
            if let url = twitch.lastClipURL {
                Button("Open the last clip") { openURL(url) }.font(Neon.mono(11)).buttonStyle(.link)
            }

            HStack {
                Picker("", selection: $adLength) {
                    ForEach([30, 60, 90, 120, 150, 180], id: \.self) { Text("\($0)s").tag($0) }
                }
                .labelsHidden()
                .frame(width: 80)
                HoldButton(
                    title: "Run ad", subtitle: "Hold for a \(adLength)s break", symbol: "megaphone.fill",
                    accent: Neon.yellow, active: false
                ) { twitch.runAd(seconds: adLength) }
            }
            .disabled(!twitch.isLive)

            if let target = twitch.raidTarget {
                HStack {
                    Text("RAIDING \(target.uppercased())").font(Neon.display(11, weight: .heavy))
                    Spacer()
                    Button("Cancel raid") { twitch.cancelRaid() }
                }
            } else {
                VStack(spacing: 8) {
                    NeonTextField(text: $raidLogin, placeholder: "Channel to raid")
                    HoldButton(
                        title: "Raid", subtitle: raidLogin.isEmpty ? "Enter a channel" : "Hold to raid \(raidLogin)",
                        symbol: "person.3.fill", accent: Neon.red, active: false
                    ) { twitch.raid(raidLogin) }
                    .disabled(raidLogin.isEmpty)
                }
                .disabled(!twitch.isLive)
            }

            HStack {
                NeonTextField(text: $shoutoutLogin, placeholder: "Shoutout channel")
                Button("Shout out") {
                    twitch.shoutout(shoutoutLogin)
                    shoutoutLogin = ""
                }
                .disabled(shoutoutLogin.isEmpty || !twitch.isLive)
            }

            NeonTextField(text: $announcement, placeholder: "Chat announcement")
            HStack {
                Picker("", selection: $announcementColor) {
                    ForEach(["primary", "purple", "blue", "green", "orange"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                .labelsHidden()
                .frame(width: 110)
                Spacer()
                Button("Announce") {
                    twitch.announce(announcement, color: announcementColor)
                    announcement = ""
                }
                .disabled(announcement.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !twitch.isLive {
                Text("Marker, clip, ads, raids and shoutouts work while you're live.")
                    .font(Neon.body(11)).foregroundStyle(Neon.dim)
            }
        }
    }

    private var applyBar: some View {
        HStack(spacing: 12) {
            Text(dirty ? "Unsaved changes" : "Twitch is up to date")
                .font(Neon.mono(11))
                .foregroundStyle(dirty ? Neon.yellow : Neon.dim)
            Spacer()
            Button("Revert") { if let c = twitch.channel { draft = c } }
                .disabled(!dirty)
            Button {
                Task { await twitch.apply(draft) }
            } label: {
                Label("Update Twitch", systemImage: "paperplane.fill").font(Neon.body(13, weight: .bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Neon.violet)
            .disabled(!dirty || twitch.busy.contains("apply"))
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(12)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(Neon.violet.opacity(dirty ? 0.8 : 0.3), lineWidth: 1))
    }

    private func label(_ title: String, note: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased()).font(Neon.display(11, weight: .heavy)).tracking(1.2)
            Text(note).font(Neon.mono(10)).foregroundStyle(Neon.dim).lineLimit(1)
        }
    }
}

/// Lays out children left to right, wrapping onto new lines.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, point) in arrange(width: bounds.width, subviews: subviews).points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (points, maxX, y + rowHeight)
    }
}
