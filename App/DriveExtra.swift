import Foundation

// MARK: - 更多网盘（百度 / 123 / 天翼 / 移动）
//
// 这几家没有可直接用的扫码开放接口，登录方式各不相同：
// - 百度网盘：粘贴网页版 Cookie（BDUSS + STOKEN）
// - 123云盘：账号密码登录（网页端接口，带 CRC 签名）
// - 天翼云盘：粘贴网页版 Cookie
// - 移动云盘：粘贴网页版 Authorization（Basic 后面的内容）
// 均为各网盘网页端接口（非官方开放平台），凭据只保存在本机，
// 接口可能随官方调整失效，失效时界面显示具体错误，可改用 AList/WebDAV。

enum ExtraDriveClient {
    static func list(_ drive: DriveRecord, path: String) async throws -> [DriveItem] {
        let drive = QRDriveClient.latest(drive)
        switch drive.kind {
        case .baidu: return try await baiduList(drive, dir: path)
        case .pan123: return try await pan123List(drive, parent: path)
        case .tianyi: return try await tianyiList(drive, folder: path)
        case .yun139: return try await yun139List(drive, parent: path)
        default: throw PlayerError.message("该网盘不支持此登录方式浏览")
        }
    }

    static func playInfo(_ drive: DriveRecord,
                         item: DriveItem) async throws -> (String, [String: String]) {
        let drive = QRDriveClient.latest(drive)
        switch drive.kind {
        case .baidu: return baiduPlay(drive, item: item)
        case .pan123: return try await pan123Play(drive, item: item)
        case .tianyi: return try await tianyiPlay(drive, item: item)
        case .yun139: return try await yun139Play(drive, item: item)
        default: throw PlayerError.message("该网盘不支持此登录方式播放")
        }
    }

    // MARK: 百度网盘

    /// 用户可能只粘 BDUSS 值，也可能粘整串 Cookie，统一成 Cookie 头。
    static func baiduCookie(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains("BDUSS=") || value.contains("=") { return value }
        return value.isEmpty ? "" : "BDUSS=\(value)"
    }

    static func baiduItems(_ json: [String: Any]) -> [DriveItem] {
        ((json["list"] as? [[String: Any]]) ?? []).compactMap { entry in
            let name = QRDriveClient.str(entry["server_filename"])
            let path = QRDriveClient.str(entry["path"])
            guard !name.isEmpty, !path.isEmpty else { return nil }
            return DriveItem(
                name: name, path: path,
                isDirectory: QRDriveClient.int64(entry["isdir"]) == 1,
                size: QRDriveClient.int64(entry["size"]))
        }
    }

    private static func baiduHeaders(_ drive: DriveRecord) -> [String: String] {
        ["Cookie": baiduCookie(drive.cookie ?? ""),
         "Referer": "https://pan.baidu.com/"]
    }

    private static func baiduList(_ drive: DriveRecord,
                                  dir: String) async throws -> [DriveItem] {
        var items: [DriveItem] = []
        var page = 1
        while true {
            let (json, _) = try await QRDriveClient.requestJSON(
                QRDriveClient.makeSession(), "https://pan.baidu.com/api/list",
                query: ["clienttype": "0", "app_id": "250528", "web": "1",
                        "channel": "chunlei", "dir": dir,
                        "order": "name", "desc": "0", "showempty": "0",
                        "page": String(page), "num": "1000", "folder": "0"],
                headers: baiduHeaders(drive))
            let errno = QRDriveClient.int64(json["errno"])
            guard errno == 0 else {
                throw PlayerError.message(
                    "百度网盘请求失败（errno \(errno)），Cookie 可能已过期，"
                    + "请重新粘贴 BDUSS + STOKEN")
            }
            let batch = baiduItems(json)
            items.append(contentsOf: batch)
            if batch.count < 1000 { break }
            page += 1
        }
        return items
    }

    private static func baiduPlay(_ drive: DriveRecord,
                                  item: DriveItem) -> (String, [String: String]) {
        // 上古 PCS 下载端点：带 BDUSS Cookie + pan.baidu.com UA，支持 Range。
        // 非会员账号会被百度限速，这是百度侧限制，不是播放器问题。
        var components = URLComponents(
            string: "https://d.pcs.baidu.com/rest/2.0/pcs/file")!
        components.queryItems = [
            URLQueryItem(name: "method", value: "download"),
            URLQueryItem(name: "app_id", value: "250528"),
            URLQueryItem(name: "path", value: item.path),
        ]
        return (components.url?.absoluteString ?? "",
                ["Cookie": baiduCookie(drive.cookie ?? ""),
                 "User-Agent": "pan.baidu.com",
                 "Referer": "https://pan.baidu.com/"])
    }

    // MARK: 123云盘

    /// CRC32（IEEE），123 网页接口 URL 签名用。
    static func crc32(_ string: String) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in string.utf8 {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1)))
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    /// 123 URL 签名：返回要拼到 URL 上的 (参数名, 参数值)。
    /// timestamp/nowStr 均为东八区口径（与网页端一致）。
    static func pan123Sign(path: String, timestamp: Int, random: Int,
                           nowStr: String) -> (String, String) {
        let table = ["a", "d", "e", "f", "g", "h", "l", "m", "y", "i",
                     "j", "n", "o", "p", "k", "q", "r", "s", "t", "u",
                     "b", "c", "v", "w", "s", "z"]
        let mapped = nowStr.compactMap { ch -> String? in
            guard let digit = ch.wholeNumberValue, digit < table.count
            else { return nil }
            return table[digit]
        }.joined()
        let timeSign = String(crc32(mapped))
        let data = "\(timestamp)|\(random)|\(path)|web|3|\(timeSign)"
        return (timeSign, "\(timestamp)-\(random)-\(crc32(data))")
    }

    private static func pan123SignedURL(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else { return urlString }
        let shifted = Date().addingTimeInterval(8 * 3600)
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmm"
        let (key, value) = pan123Sign(
            path: url.path,
            timestamp: Int(shifted.timeIntervalSince1970),
            random: Int.random(in: 0...10_000_000),
            nowStr: formatter.string(from: shifted))
        let separator = urlString.contains("?") ? "&" : "?"
        return urlString + separator + key + "=" + value
    }

    private static func pan123Headers(token: String) -> [String: String] {
        var headers = ["Origin": "https://yun.123pan.com",
                       "Referer": "https://yun.123pan.com/",
                       "platform": "web", "app-version": "3"]
        if !token.isEmpty { headers["Authorization"] = "Bearer \(token)" }
        return headers
    }

    /// 账号密码登录，返回 token。可能触发风控验证，此时需先在网页登录一次。
    static func pan123Login(_ drive: DriveRecord) async throws -> String {
        let body: [String: Any] = drive.username.contains("@")
            ? ["mail": drive.username, "password": drive.password, "type": 2]
            : ["passport": drive.username, "password": drive.password,
               "remember": true]
        let (json, _) = try await QRDriveClient.requestJSON(
            QRDriveClient.makeSession(),
            pan123SignedURL("https://login.123pan.com/api/user/sign_in"),
            method: "POST", jsonBody: body, headers: pan123Headers(token: ""))
        let data = (json["data"] as? [String: Any]) ?? [:]
        let token = QRDriveClient.str(data["token"])
        guard !token.isEmpty else {
            let message = QRDriveClient.str(json["message"])
            throw PlayerError.message(message.isEmpty
                ? "123云盘登录失败，请检查账号密码；若提示验证，"
                    + "先在 123云盘网页登录一次再试"
                : "123云盘登录失败：\(message)")
        }
        return token
    }

    private static func pan123Request(
        _ drive: DriveRecord, path: String, method: String = "GET",
        query: [String: String] = [:], body: [String: Any]? = nil,
        retry: Bool = true
    ) async throws -> [String: Any] {
        var drive = drive
        if drive.token.isEmpty {
            drive.token = try await pan123Login(drive)
            QRDriveClient.persist(drive)
        }
        let (json, _) = try await QRDriveClient.requestJSON(
            QRDriveClient.makeSession(),
            pan123SignedURL("https://yun.123pan.com/b/api" + path),
            method: method, query: query, jsonBody: body,
            headers: pan123Headers(token: drive.token))
        let code = QRDriveClient.int64(json["code"])
        if code == 401, retry, !drive.password.isEmpty {
            drive.token = try await pan123Login(drive)
            QRDriveClient.persist(drive)
            return try await pan123Request(
                drive, path: path, method: method, query: query,
                body: body, retry: false)
        }
        guard code == 0 else {
            let message = QRDriveClient.str(json["message"])
            throw PlayerError.message(message.isEmpty
                ? "123云盘请求失败（\(code)），可能登录已过期"
                : "123云盘：\(message)")
        }
        return json
    }

    static func pan123Items(_ json: [String: Any]) -> [DriveItem] {
        let data = (json["data"] as? [String: Any]) ?? [:]
        return ((data["InfoList"] as? [[String: Any]]) ?? []).compactMap {
            entry in
            let name = QRDriveClient.str(entry["FileName"])
            guard !name.isEmpty else { return nil }
            let isDir = QRDriveClient.int64(entry["Type"]) == 1
            let etag = QRDriveClient.str(entry["Etag"])
            let s3 = QRDriveClient.str(entry["S3KeyFlag"])
            return DriveItem(
                name: name,
                path: QRDriveClient.str(entry["FileId"]),
                isDirectory: isDir,
                size: QRDriveClient.int64(entry["Size"]),
                pickCode: isDir ? nil : etag + "|" + s3)
        }
    }

    private static func pan123List(_ drive: DriveRecord,
                                   parent: String) async throws -> [DriveItem] {
        var items: [DriveItem] = []
        var page = 1
        while true {
            let json = try await pan123Request(
                drive, path: "/file/list/new",
                query: ["driveId": "0", "limit": "100", "next": "0",
                        "orderBy": "file_id", "orderDirection": "desc",
                        "parentFileId": parent == "/" ? "0" : parent,
                        "trashed": "false", "SearchData": "",
                        "Page": String(page),
                        "OnlyLookAbnormalFile": "0",
                        "event": "homeListFile", "operateType": "4",
                        "inDirectSpace": "false"])
            let batch = pan123Items(json)
            items.append(contentsOf: batch)
            let data = (json["data"] as? [String: Any]) ?? [:]
            if batch.isEmpty || QRDriveClient.str(data["Next"]) == "-1" {
                break
            }
            page += 1
        }
        return items
    }

    /// download_info 返回的地址可能把真实地址 base64 放在 params 里。
    static func pan123DownloadURL(_ json: [String: Any]) -> String {
        let data = (json["data"] as? [String: Any]) ?? [:]
        var url = QRDriveClient.str(data["DownloadUrl"])
        if url.isEmpty { url = QRDriveClient.str(data["downloadUrl"]) }
        if let components = URLComponents(string: url),
           let params = components.queryItems?
               .first(where: { $0.name == "params" })?.value,
           let decoded = Data(base64Encoded: params),
           let text = String(data: decoded, encoding: .utf8),
           text.hasPrefix("http") {
            url = text
        }
        return url
    }

    private static func pan123Play(
        _ drive: DriveRecord, item: DriveItem
    ) async throws -> (String, [String: String]) {
        let parts = (item.pickCode ?? "").split(
            separator: "|", maxSplits: 1).map(String.init)
        let json = try await pan123Request(
            drive, path: "/file/download_info", method: "POST",
            body: ["driveId": 0,
                   "etag": parts.first ?? "",
                   "fileId": Int64(item.path) ?? 0,
                   "fileName": item.name,
                   "s3keyFlag": parts.count > 1 ? parts[1] : "",
                   "size": item.size, "type": 2])
        let url = pan123DownloadURL(json)
        guard !url.isEmpty else { throw PlayerError.emptyResponse }
        return (url, ["Referer": "https://yun.123pan.com/",
                      "User-Agent": QRDriveClient.userAgent])
    }

    // MARK: 天翼云盘

    static func tianyiItems(_ json: [String: Any]) -> [DriveItem] {
        let ao = (json["fileListAO"] as? [String: Any]) ?? [:]
        var items: [DriveItem] = []
        for entry in (ao["folderList"] as? [[String: Any]]) ?? [] {
            let name = QRDriveClient.str(entry["name"])
            guard !name.isEmpty else { continue }
            items.append(DriveItem(
                name: name, path: QRDriveClient.str(entry["id"]),
                isDirectory: true))
        }
        for entry in (ao["fileList"] as? [[String: Any]]) ?? [] {
            let name = QRDriveClient.str(entry["name"])
            guard !name.isEmpty else { continue }
            items.append(DriveItem(
                name: name, path: QRDriveClient.str(entry["id"]),
                isDirectory: false,
                size: QRDriveClient.int64(entry["size"])))
        }
        return items
    }

    private static func tianyiHeaders(_ drive: DriveRecord) -> [String: String] {
        ["Cookie": drive.cookie ?? "",
         "Referer": "https://cloud.189.cn/"]
    }

    private static func tianyiList(_ drive: DriveRecord,
                                   folder: String) async throws -> [DriveItem] {
        var items: [DriveItem] = []
        var page = 1
        while true {
            let (json, _) = try await QRDriveClient.requestJSON(
                QRDriveClient.makeSession(),
                "https://cloud.189.cn/api/open/file/listFiles.action",
                query: ["descending": "true",
                        "folderId": folder == "/" ? "-11" : folder,
                        "iconOption": "5", "mediaType": "0",
                        "noCache": String(Double.random(in: 0..<1)),
                        "orderBy": "lastOpTime",
                        "pageNum": String(page), "pageSize": "200"],
                headers: tianyiHeaders(drive))
            let code = QRDriveClient.int64(json["res_code"])
            if json["res_code"] != nil, code != 0 {
                let message = QRDriveClient.str(json["res_message"])
                throw PlayerError.message(message.isEmpty
                    ? "天翼云盘请求失败（\(code)），Cookie 可能已过期，请重新粘贴"
                    : "天翼云盘：\(message)")
            }
            let batch = tianyiItems(json)
            items.append(contentsOf: batch)
            let ao = (json["fileListAO"] as? [String: Any]) ?? [:]
            let total = QRDriveClient.int64(ao["count"])
            if batch.isEmpty || Int64(items.count) >= total { break }
            page += 1
        }
        return items
    }

    private static func tianyiPlay(
        _ drive: DriveRecord, item: DriveItem
    ) async throws -> (String, [String: String]) {
        let (json, _) = try await QRDriveClient.requestJSON(
            QRDriveClient.makeSession(),
            "https://cloud.189.cn/api/open/file/getFileDownloadUrl.action",
            query: ["fileId": item.path, "dt": "3", "flag": "1",
                    "shareId": ""],
            headers: tianyiHeaders(drive))
        let url = [QRDriveClient.str(json["fileDownloadUrl"]),
                   QRDriveClient.str(json["downloadUrl"])]
            .first { !$0.isEmpty } ?? ""
        guard !url.isEmpty else {
            let message = QRDriveClient.str(json["res_message"])
            throw PlayerError.message(message.isEmpty
                ? "天翼云盘未返回下载地址，Cookie 可能已过期"
                : "天翼云盘：\(message)")
        }
        return (url, ["Cookie": drive.cookie ?? "",
                      "Referer": "https://cloud.189.cn/",
                      "User-Agent": QRDriveClient.userAgent])
    }

    // MARK: 移动云盘

    /// 用户可能连 "Basic " 一起粘，统一去掉。
    static func yun139Auth(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("basic ") {
            value = String(value.dropFirst(6))
                .trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    static func yun139Items(_ json: [String: Any]) -> [DriveItem] {
        let data = (json["data"] as? [String: Any]) ?? [:]
        let list = (data["items"] as? [[String: Any]])
            ?? (data["fileList"] as? [[String: Any]]) ?? []
        return list.compactMap { entry in
            let name = [QRDriveClient.str(entry["name"]),
                        QRDriveClient.str(entry["fileName"])]
                .first { !$0.isEmpty } ?? ""
            let id = [QRDriveClient.str(entry["fileId"]),
                      QRDriveClient.str(entry["id"])]
                .first { !$0.isEmpty } ?? ""
            guard !name.isEmpty, !id.isEmpty else { return nil }
            let type = QRDriveClient.str(entry["type"]).lowercased()
            let isDir = type == "folder" || type == "1"
                || (entry["isFolder"] as? NSNumber)?.boolValue == true
            return DriveItem(
                name: name, path: id, isDirectory: isDir,
                size: max(QRDriveClient.int64(entry["size"]),
                          QRDriveClient.int64(entry["fileSize"])))
        }
    }

    private static func yun139Headers(_ drive: DriveRecord) -> [String: String] {
        ["Authorization": "Basic \(yun139Auth(drive.token))",
         "Referer": "https://yun.139.com/",
         "Origin": "https://yun.139.com",
         "Caller": "web",
         "x-hcy-router-flag": "1",
         "x-SvcType": "1",
         "x-yun-api-version": "v1",
         "x-yun-app-channel": "10000034",
         "x-yun-channel-source": "10000034",
         "x-yun-module-type": "100",
         "x-yun-svc-type": "1"]
    }

    private static func yun139Request(
        _ drive: DriveRecord, path: String, body: [String: Any]
    ) async throws -> [String: Any] {
        let (json, response) = try await QRDriveClient.requestJSON(
            QRDriveClient.makeSession(),
            "https://personal-kd-njs.yun.139.com" + path,
            method: "POST", jsonBody: body, headers: yun139Headers(drive))
        let code = QRDriveClient.str(json["code"])
        let success = (json["success"] as? NSNumber)?.boolValue
        if response?.statusCode == 401 || success == false
            || (!code.isEmpty && code != "0" && code != "0000") {
            let message = [QRDriveClient.str(json["message"]),
                           QRDriveClient.str(json["msg"])]
                .first { !$0.isEmpty } ?? ""
            throw PlayerError.message(message.isEmpty
                ? "移动云盘请求失败，Authorization 可能已过期，请重新粘贴"
                : "移动云盘：\(message)")
        }
        return json
    }

    private static func yun139List(_ drive: DriveRecord,
                                   parent: String) async throws -> [DriveItem] {
        var items: [DriveItem] = []
        var cursor = ""
        while true {
            let json = try await yun139Request(
                drive, path: "/hcy/file/list",
                body: ["imageThumbnailStyleList": ["Small", "Large"],
                       "orderBy": "updated_at",
                       "orderDirection": "DESC",
                       "pageInfo": ["pageCursor": cursor, "pageSize": 100],
                       "parentFileId": parent])
            let batch = yun139Items(json)
            items.append(contentsOf: batch)
            let data = (json["data"] as? [String: Any]) ?? [:]
            cursor = QRDriveClient.str(data["nextPageCursor"])
            if batch.isEmpty || cursor.isEmpty { break }
        }
        return items
    }

    static func yun139DownloadURL(_ json: [String: Any]) -> String {
        let data = (json["data"] as? [String: Any]) ?? [:]
        return [QRDriveClient.str(data["downloadUrl"]),
                QRDriveClient.str(data["cdnUrl"]),
                QRDriveClient.str(data["url"]),
                QRDriveClient.str(json["downloadUrl"])]
            .first { !$0.isEmpty } ?? ""
    }

    private static func yun139Play(
        _ drive: DriveRecord, item: DriveItem
    ) async throws -> (String, [String: String]) {
        var url = ""
        for path in ["/hcy/file/getDownloadUrl",
                     "/hcy/file/getDownloadUrlV2"] {
            if let json = try? await yun139Request(
                drive, path: path, body: ["fileId": item.path]) {
                url = yun139DownloadURL(json)
                if !url.isEmpty { break }
            }
        }
        guard !url.isEmpty else {
            throw PlayerError.message(
                "移动云盘未返回下载地址，Authorization 可能已过期")
        }
        return (url, ["Referer": "https://yun.139.com/",
                      "User-Agent": QRDriveClient.userAgent])
    }
}

// MARK: - WebDAV 预设（坚果云 / Nextcloud / 群晖等）

struct WebDAVPreset: Identifiable, Hashable {
    var name: String
    var url: String
    var hint: String
    var id: String { name }

    static let all: [WebDAVPreset] = [
        WebDAVPreset(name: "自定义", url: "",
                     hint: "填你的 WebDAV 服务器地址"),
        WebDAVPreset(name: "坚果云",
                     url: "https://dav.jianguoyun.com/dav/",
                     hint: "账号填坚果云邮箱，密码填坚果云里生成的"
                         + "「第三方应用密码」，不是登录密码"),
        WebDAVPreset(name: "Nextcloud",
                     url: "https://你的域名/remote.php/dav/files/用户名/",
                     hint: "把域名和用户名换成你的；密码可用应用密码"),
        WebDAVPreset(name: "ownCloud",
                     url: "https://你的域名/remote.php/dav/files/用户名/",
                     hint: "把域名和用户名换成你的"),
        WebDAVPreset(name: "群晖 Synology",
                     url: "https://你的域名:5006/",
                     hint: "需在群晖里开启 WebDAV Server（HTTPS 5006）"),
        WebDAVPreset(name: "威联通 QNAP",
                     url: "https://你的域名:8081/",
                     hint: "需在 QNAP 里开启 WebDAV"),
        WebDAVPreset(name: "Seafile",
                     url: "https://你的域名/seafdav/",
                     hint: "需服务器开启 WebDAV（专业版）"),
    ]
}
