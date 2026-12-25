import Foundation
import SwiftUI

// MARK: - Emby / Jellyfin / Plex media servers
//
// Real REST clients (no server was available to test against while
// writing this, so treat the first connection as a field test):
// - Emby/Jellyfin: POST /Users/AuthenticateByName (or an API key used
//   directly as the token), GET /Users/{id}/Views for libraries,
//   GET /Users/{id}/Items?ParentId=… to browse, playback via
//   /Videos/{id}/stream?static=true&api_key=…
// - Plex: X-Plex-Token auth, GET /library/sections,
//   /library/sections/{key}/all, /library/metadata/{id}/children,
//   playback via the Media/Part key. Plex answers XML by default.
// Credentials are stored on-device in UserDefaults, same as drives.

enum MediaServerKind: String, Codable, CaseIterable {
    case emby = "Emby"
    case jellyfin = "Jellyfin"
    case plex = "Plex"
    var defaultPortHint: String {
        switch self {
        case .emby, .jellyfin: return "http://192.168.1.10:8096"
        case .plex: return "http://192.168.1.10:32400"
        }
    }
    var defaultPort: Int {
        switch self {
        case .emby, .jellyfin: return 8096
        case .plex: return 32400
        }
    }
    var symbol: String {
        switch self {
        case .emby: return "play.rectangle.on.rectangle"
        case .jellyfin: return "film.stack"
        case .plex: return "play.square.stack"
        }
    }
}

struct MediaServerRecord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var kind: MediaServerKind
    var baseURL: String
    var username: String = ""
    var password: String = ""
    /// Emby/Jellyfin access token or API key; Plex X-Plex-Token.
    var token: String = ""
    /// Emby/Jellyfin user id (filled after login).
    var userId: String = ""
}

struct MediaItem: Identifiable, Hashable {
    var id: String
    var title: String
    var kind: String          // Movie / Series / Season / Episode / folder…
    var isFolder: Bool
    var posterURL: String?
    var subtitle: String = ""
    /// Direct play URL when already known (Plex part key).
    var playURL: String?
}

enum MediaServerClient {
    static func normalizedBase(_ raw: String,
                               kind: MediaServerKind? = nil) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’"))
            .replacingOccurrences(of: " ", with: "")
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasPrefix("http://"), !base.hasPrefix("https://") {
            base = "http://" + base
        }
        // 家里服务器常只填 IP：没写端口、也没有反向代理路径时，
        // 按类型自动补默认端口，少让用户记 8096 / 32400。
        if let kind, var parts = URLComponents(string: base),
           parts.port == nil,
           parts.path.isEmpty || parts.path == "/",
           let host = parts.host,
           host == "localhost" || host.hasSuffix(".local")
               || host.allSatisfy({ $0.isNumber || $0 == "." }) {
            parts.port = kind.defaultPort
            if let rebuilt = parts.string { base = rebuilt }
            while base.hasSuffix("/") { base.removeLast() }
        }
        return base
    }

    private static func request(_ server: MediaServerRecord,
                                path: String, method: String = "GET",
                                body: [String: Any]? = nil) async throws -> Data {
        let base = normalizedBase(server.baseURL, kind: server.kind)
        guard let url = URL(string: base + path) else {
            throw PlayerError.badURL(base + path)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        switch server.kind {
        case .emby, .jellyfin:
            let auth = "MediaBrowser Client=\"Muse One\", Device=\"Muse One\", "
                + "DeviceId=\"muse-one\", Version=\"1.0\""
                + (server.token.isEmpty ? "" : ", Token=\"\(server.token)\"")
            req.setValue(auth, forHTTPHeaderField: "X-Emby-Authorization")
            if !server.token.isEmpty {
                req.setValue(server.token, forHTTPHeaderField: "X-Emby-Token")
            }
        case .plex:
            req.setValue(server.token, forHTTPHeaderField: "X-Plex-Token")
            req.setValue("Muse One", forHTTPHeaderField: "X-Plex-Product")
            req.setValue("muse-one", forHTTPHeaderField: "X-Plex-Client-Identifier")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await SharedHTTP.session.data(for: req)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw PlayerError.message(
                "\(server.kind.rawValue) 请求失败（HTTP \(http.statusCode)），"
                + "请检查地址、账号和令牌。")
        }
        return data
    }

    /// Log in / validate and return the record with token+userId filled.
    static func connect(_ input: MediaServerRecord) async throws -> MediaServerRecord {
        var server = input
        server.baseURL = normalizedBase(server.baseURL, kind: server.kind)
        switch server.kind {
        case .plex:
            guard !server.token.isEmpty else {
                throw PlayerError.message("Plex 需要填 X-Plex-Token（在 Plex 网页版任意条目的「查看 XML」地址里能找到）。")
            }
            _ = try await request(server, path: "/library/sections")
            return server
        case .emby, .jellyfin:
            if server.token.isEmpty {
                guard !server.username.isEmpty else {
                    throw PlayerError.message("请填用户名密码，或填 API Key（二选一）。")
                }
                let data = try await request(
                    server, path: "/Users/AuthenticateByName", method: "POST",
                    body: ["Username": server.username, "Pw": server.password])
                let parsed = parseEmbyAuth(data)
                guard let token = parsed.token else {
                    throw PlayerError.message("登录失败：服务器没返回令牌，请检查用户名密码。")
                }
                server.token = token
                server.userId = parsed.userId ?? ""
            }
            if server.userId.isEmpty {
                // API-key path: ask the server who we are.
                let data = try await request(server, path: "/Users/Me")
                server.userId = parseEmbyUserId(data) ?? ""
                guard !server.userId.isEmpty else {
                    throw PlayerError.message("令牌有效但拿不到用户 ID，请改用用户名密码登录。")
                }
            }
            return server
        }
    }

    /// Top level: libraries (Emby/Jellyfin Views, Plex sections).
    static func libraries(_ server: MediaServerRecord) async throws -> [MediaItem] {
        switch server.kind {
        case .plex:
            let data = try await request(server, path: "/library/sections")
            return parsePlexXML(data, server: server).map { item in
                var copy = item
                copy.isFolder = true
                return copy
            }
        case .emby, .jellyfin:
            let data = try await request(
                server, path: "/Users/\(server.userId)/Views")
            return parseEmbyItems(data, server: server)
        }
    }

    /// Children of a library / series / season.
    static func children(_ server: MediaServerRecord,
                         parent: MediaItem) async throws -> [MediaItem] {
        switch server.kind {
        case .plex:
            // Section keys are plain numbers; metadata ids go through
            // /library/metadata/{id}/children.
            let path = parent.id.allSatisfy(\.isNumber)
                ? "/library/sections/\(parent.id)/all"
                : "/library/metadata/\(parent.id)/children"
            let data = try await request(server, path: path)
            return parsePlexXML(data, server: server)
        case .emby, .jellyfin:
            let path = "/Users/\(server.userId)/Items?ParentId=\(parent.id)"
                + "&SortBy=SortName&SortOrder=Ascending"
            let data = try await request(server, path: path)
            return parseEmbyItems(data, server: server)
        }
    }

    static func playURL(_ server: MediaServerRecord, item: MediaItem) -> String {
        if let known = item.playURL { return known }
        let base = normalizedBase(server.baseURL, kind: server.kind)
        switch server.kind {
        case .emby, .jellyfin:
            return "\(base)/Videos/\(item.id)/stream?static=true&api_key=\(server.token)"
        case .plex:
            return "\(base)/library/metadata/\(item.id)?X-Plex-Token=\(server.token)"
        }
    }

    // MARK: Parsers (pure, unit-tested)

    static func parseEmbyAuth(_ data: Data) -> (token: String?, userId: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return (nil, nil) }
        let user = json["User"] as? [String: Any]
        return (json["AccessToken"] as? String, user?["Id"] as? String)
    }

    static func parseEmbyUserId(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["Id"] as? String
    }

    static func parseEmbyItems(_ data: Data,
                               server: MediaServerRecord) -> [MediaItem] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["Items"] as? [[String: Any]] else { return [] }
        let base = normalizedBase(server.baseURL, kind: server.kind)
        return items.compactMap { raw in
            guard let id = raw["Id"] as? String,
                  let name = raw["Name"] as? String else { return nil }
            let type = (raw["Type"] as? String) ?? ""
            let folderTypes = ["CollectionFolder", "Folder", "Series",
                               "Season", "BoxSet", "Playlist"]
            var subtitle = type
            if let year = raw["ProductionYear"] as? Int {
                subtitle = "\(year) · \(type)"
            }
            if let index = raw["IndexNumber"] as? Int, type == "Episode" {
                subtitle = "第 \(index) 集"
            }
            return MediaItem(
                id: id, title: name, kind: type,
                isFolder: folderTypes.contains(type)
                    || (raw["IsFolder"] as? Bool) == true,
                posterURL: "\(base)/Items/\(id)/Images/Primary?api_key=\(server.token)",
                subtitle: subtitle)
        }
    }

    static func parsePlexXML(_ data: Data,
                             server: MediaServerRecord) -> [MediaItem] {
        let delegate = PlexDelegate(server: server)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    private final class PlexDelegate: NSObject, XMLParserDelegate {
        let server: MediaServerRecord
        var items: [MediaItem] = []
        private var current: MediaItem?

        init(server: MediaServerRecord) { self.server = server }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attrs: [String: String] = [:]) {
            let base = MediaServerClient.normalizedBase(server.baseURL, kind: server.kind)
            switch elementName {
            case "Directory", "Video":
                // Sections have key+title; metadata has ratingKey+title.
                let id = attrs["ratingKey"] ?? attrs["key"] ?? ""
                let title = attrs["title"] ?? ""
                guard !id.isEmpty, !title.isEmpty else { return }
                let type = attrs["type"] ?? (elementName == "Video" ? "movie" : "folder")
                let thumb = attrs["thumb"] ?? attrs["art"]
                var subtitle = type
                if let year = attrs["year"] { subtitle = "\(year) · \(type)" }
                if let index = attrs["index"], type == "episode" {
                    subtitle = "第 \(index) 集"
                }
                current = MediaItem(
                    id: id, title: title, kind: type,
                    isFolder: elementName == "Directory",
                    posterURL: thumb.map {
                        "\(base)\($0)?X-Plex-Token=\(server.token)"
                    },
                    subtitle: subtitle)
            case "Part":
                if let key = attrs["key"], current != nil {
                    let base = MediaServerClient.normalizedBase(server.baseURL, kind: server.kind)
                    current?.playURL =
                        "\(base)\(key)?X-Plex-Token=\(server.token)"
                    current?.isFolder = false
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            if (elementName == "Directory" || elementName == "Video"),
               let item = current {
                items.append(item)
                current = nil
            }
        }
    }
}

// MARK: - Views

struct MediaServersView: View {
    @EnvironmentObject private var store: Store
    @State private var showingAdd = false
    @State private var addKind: MediaServerKind = .jellyfin

    var body: some View {
        Group {
            if store.mediaServers.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(store.mediaServers) { server in
                        NavigationLink {
                            MediaBrowseView(server: server, parent: nil)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(Theme.amber)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name)
                                    Text("\(server.kind.rawValue) · \(server.baseURL)")
                                        .font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        store.mediaServers.remove(atOffsets: offsets)
                    }
                    Section {
                        Button {
                            addKind = .jellyfin
                            showingAdd = true
                        } label: {
                            Label("添加媒体服务器", systemImage: "plus.circle.fill")
                                .font(.headline)
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                #if !os(tvOS)
                .scrollContentBackground(.hidden)
                #endif
            }
        }
        .cinemaBackground()
        .navigationTitle("媒体库")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    addKind = .jellyfin
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加媒体服务器")
            }
        }
        .sheet(isPresented: $showingAdd) { AddMediaServerView(initialKind: addKind).blurredMenuBackground() }
    }

    /// 空页面直接给大按钮：右上角「+」太小、没写字，
    /// 用户看不出这里能添加服务器。
    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Theme.amberGradient)
                    .frame(width: 72, height: 72)
                    .shadow(color: Theme.amber.opacity(0.5), radius: 16)
                Image(systemName: "server.rack")
                    .font(.title.bold())
                    .foregroundStyle(Theme.onAmber)
            }
            Text("还没有媒体服务器").font(.title3.bold())
            Text("添加你自己的 Emby、Jellyfin 或 Plex 服务器，就能浏览并播放里面的电影电视剧。")
                .font(.body).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineSpacing(3)
            Button {
                addKind = .jellyfin
                showingAdd = true
            } label: {
                Label("添加媒体服务器", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: 320)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            HStack(spacing: 10) {
                ForEach(MediaServerKind.allCases, id: \.self) { kind in
                    Button {
                        addKind = kind
                        showingAdd = true
                    } label: {
                        Label(kind.rawValue, systemImage: kind.symbol)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AddMediaServerView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var kind: MediaServerKind

    init(initialKind: MediaServerKind = .jellyfin) {
        _kind = State(initialValue: initialKind)
    }
    @State private var name = ""
    @State private var baseURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var token = ""
    @State private var errorText: String?
    @State private var saving = false
    @State private var savedStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("类型") {
                    Picker("类型", selection: $kind) {
                        ForEach(MediaServerKind.allCases, id: \.self) {
                            Text($0.rawValue).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("服务器") {
                    TextField("名称（可选）", text: $name)
                    TextField("地址，如 \(kind.defaultPortHint)", text: $baseURL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                }
                if kind == .plex {
                    Section("Plex 令牌") {
                        SecureField("X-Plex-Token", text: $token)
                        Text("在 Plex 网页版打开任意影片 → … → 查看 XML，地址里的 X-Plex-Token 就是它。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Section("账号（二选一）") {
                        TextField("用户名", text: $username)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        SecureField("密码", text: $password)
                        SecureField("或填 API Key", text: $token)
                    }
                }
                if saving {
                    Section {
                        InlineConfirmStatus(
                            text: "正在连接媒体服务器…", busy: true)
                    }
                } else if let savedStatus {
                    Section {
                        InlineConfirmStatus(text: savedStatus,
                                            succeeded: true)
                    }
                } else if let errorText {
                    Section {
                        InlineConfirmStatus(text: errorText,
                                            succeeded: false)
                    }
                }
                Section {
                    Text("凭据只保存在本机。服务器在家里时，手机/电视要和它连同一个 Wi-Fi；外网访问请用你自己的域名或内网穿透。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加媒体服务器")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(savedStatus != nil ? "已保存 ✓"
                           : (saving ? "连接中…" : "确定连接并保存")) {
                        Task { await save() }
                    }
                    .disabled(baseURL.isEmpty || saving
                              || savedStatus != nil)
                }
            }
        }
    }

    private func save() async {
        guard !saving, savedStatus == nil else { return }
        saving = true
        errorText = nil
        defer { saving = false }
        let record = MediaServerRecord(
            name: name.isEmpty
                ? "\(kind.rawValue) · \(URL(string: MediaServerClient.normalizedBase(baseURL, kind: kind))?.host ?? "")"
                : name,
            kind: kind, baseURL: baseURL,
            username: username, password: password, token: token)
        do {
            let connected = try await MediaServerClient.connect(record)
            _ = try await MediaServerClient.libraries(connected)
            store.mediaServers.append(connected)
            // 先在原页给回馈，停一下再关，不直接跳走。
            savedStatus = "已保存「\(connected.name)」，连接成功。"
            saving = false
            try? await Task.sleep(nanoseconds: 900_000_000)
            dismiss()
        } catch {
            errorText = "连接失败：\(error.localizedDescription)"
        }
    }
}

struct MediaBrowseView: View {
    let server: MediaServerRecord
    /// nil = library list.
    let parent: MediaItem?
    @State private var items: [MediaItem] = []
    @State private var errorText: String?
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ProgressView("正在读取媒体库…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorText {
                EmptyHint(title: "读取失败", message: errorText)
            } else if items.isEmpty {
                EmptyHint(title: "这里是空的", message: "这个库里还没有内容，或服务器没给这个账号权限。")
            } else {
                ScrollView {
                    LazyVGrid(columns: mediaColumns, spacing: 20) {
                        ForEach(items) { item in
                            if item.isFolder {
                                NavigationLink {
                                    MediaBrowseView(server: server, parent: item)
                                } label: { card(item) }
                                .buttonStyle(.droplet)
                            } else {
                                NavigationLink {
                                    PlayerView(
                                        title: item.title,
                                        urlString: MediaServerClient.playURL(server, item: item))
                                } label: { card(item) }
                                .buttonStyle(.droplet)
                            }
                        }
                    }
                    .padding()
                }
            }
        }
        .cinemaBackground()
        .navigationTitle(parent?.title ?? server.name)
        .task { await load() }
    }

    private var mediaColumns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 200), spacing: 32)]
        #else
        [GridItem(.adaptive(minimum: 110), spacing: 16)]
        #endif
    }

    private func card(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CachedPosterImage(url: item.posterURL.flatMap(URL.init(string:))) { image in
                // 容器定 2:3，图片原比例填满裁边，
                // 不把非 2:3 海报硬拉变形。
                Color.clear.overlay {
                    image.resizable().scaledToFill()
                }
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipped()
            } placeholder: {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: item.isFolder ? "folder" : "film")
                        .foregroundStyle(.secondary)
                }
                .aspectRatio(2 / 3, contentMode: .fill)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Theme.amber.opacity(0.45)))
            Text(item.title)
                .font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(item.subtitle.isEmpty ? item.kind : item.subtitle)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func load() async {
        do {
            items = try await (parent == nil
                ? MediaServerClient.libraries(server)
                : MediaServerClient.children(server, parent: parent!))
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }
}
