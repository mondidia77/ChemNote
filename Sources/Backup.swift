import AuthenticationServices
import CryptoKit
import SwiftUI

private func post(_ form: [String: String], to url: String) -> URLRequest {
    var parts = URLComponents()
    parts.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
    var request = URLRequest(url: URL(string: url)!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    // In a form a plus sign means a space.
    request.httpBody = Data((parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
    return request
}

/// The sign-in for Google Drive, made in the browser sheet of the system. The app never sees the password.
enum GoogleAccount {
    /// Names this app to Google. It is not a secret.
    static let clientID = "1066090435015-oltckj57p7l8j7ujpsouirg0qg1651ik.apps.googleusercontent.com"
    private static let keychainName = "ChemNote.GoogleRefreshToken"
    private static var scheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
    private static var redirect: String { scheme + ":/oauth2redirect" }
    private static var access: (token: String, until: Date)?

    static var isSignedIn: Bool { Keychain.load(keychainName) != nil }

    static func signOut() {
        Keychain.delete(keychainName)
        access = nil
    }

    static func signIn(with browser: WebAuthenticationSession) async throws {
        let verifier = base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        page.queryItems = [
            "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
            // Only the files that this app made.
            "scope": "https://www.googleapis.com/auth/drive.file",
            "code_challenge": base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))), "code_challenge_method": "S256"
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        let reply = try await browser.authenticate(using: page.url!, callbackURLScheme: scheme)
        let code = URLComponents(url: reply, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        guard let code else { throw AppError(errorDescription: "Google 로그인이 허용되지 않았습니다.") }
        try await fetchToken(["grant_type": "authorization_code", "code": code, "code_verifier": verifier, "redirect_uri": redirect])
    }

    /// A token that is valid now.
    static func token() async throws -> String {
        if let access, access.until > .now { return access.token }
        guard let refresh = Keychain.load(keychainName) else {
            throw AppError(errorDescription: "Google 계정으로 로그인하세요.")
        }
        return try await fetchToken(["grant_type": "refresh_token", "refresh_token": refresh])
    }

    @discardableResult
    private static func fetchToken(_ form: [String: String]) async throws -> String {
        struct Reply: Decodable {
            let access_token: String?
            let refresh_token: String?
            let expires_in: Double?
            let error: String?
        }
        let request = post(form.merging(["client_id": clientID]) { old, _ in old }, to: "https://oauth2.googleapis.com/token")
        let reply = try JSONDecoder().decode(Reply.self, from: await URLSession.shared.data(for: request).0)
        guard let token = reply.access_token else {
            guard reply.error == "invalid_grant" else {
                throw AppError(errorDescription: "Google 로그인에 실패했습니다 (\(reply.error ?? "응답 없음")).")
            }
            signOut()
            throw AppError(errorDescription: "Google 로그인이 만료되었습니다. 다시 로그인하세요.")
        }
        if let refresh = reply.refresh_token { try Keychain.save(refresh, as: keychainName) }
        access = (token, .now + (reply.expires_in ?? 0) - 60)
        return token
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// The few calls of Google Drive that a backup needs.
struct Drive {
    struct File: Decodable {
        let id: String
        let name: String
        let md5Checksum: String?
    }

    var session = URLSession.shared
    var token = GoogleAccount.token

    private static let files = "https://www.googleapis.com/drive/v3/files"
    private static let folderName = "케미노트 백업"
    private static let folderType = "application/vnd.google-apps.folder"

    /// The folder with the backup. Someone may have put it in the trash.
    func folder() async throws -> String? {
        try await list("name = '\(Self.folderName)' and mimeType = '\(Self.folderType)'").first?.id
    }

    func makeFolder() async throws -> String {
        let create = try await request(Self.files, method: "POST", json: ["name": Self.folderName, "mimeType": Self.folderType])
        return try await JSONDecoder().decode(File.self, from: send(create).0).id
    }

    /// By name. When an upload was repeated the newest one counts.
    func contents(of folder: String) async throws -> [String: File] {
        Dictionary(try await list("'\(folder)' in parents").map { ($0.name, $0) }) { first, _ in first }
    }

    private func list(_ condition: String) async throws -> [File] {
        struct Page: Decodable {
            let files: [File]
            let nextPageToken: String?
        }
        var (found, next) = ([File](), String?.none)
        repeat {
            var query = [
                "q": condition + " and trashed = false", "orderBy": "modifiedTime desc", "pageSize": "1000",
                "fields": "nextPageToken,files(id,name,md5Checksum)"
            ]
            query["pageToken"] = next
            let page = try JSONDecoder().decode(Page.self, from: await send(request(Self.files, query)).0)
            found += page.files
            next = page.nextPageToken
        } while next != nil
        return found
    }

    /// Adds a file to the folder, or replaces what an older one contains.
    func upload(_ data: Data, as name: String, over old: File?, in folder: String) async throws {
        let url = "https://www.googleapis.com/upload/drive/v3/files" + (old.map { "/" + $0.id } ?? "")
        let about: [String: Any] = old == nil ? ["name": name, "parents": [folder]] : [:]
        let start = try await request(url, ["uploadType": "resumable"], method: old == nil ? "POST" : "PATCH", json: about)
        guard let place = try await send(start).1.value(forHTTPHeaderField: "Location").flatMap(URL.init) else {
            throw AppError(errorDescription: "Google Drive가 업로드를 받지 않았습니다.")
        }
        var put = URLRequest(url: place)
        put.httpMethod = "PUT"
        try Self.check(await session.upload(for: put, from: data))
    }

    func download(_ file: File) async throws -> Data {
        try await send(request(Self.files + "/" + file.id, ["alt": "media"])).0
    }

    func account() async throws -> String {
        struct About: Decodable {
            struct User: Decodable { let emailAddress: String }
            let user: User
        }
        let about = try await request("https://www.googleapis.com/drive/v3/about", ["fields": "user(emailAddress)"])
        return try await JSONDecoder().decode(About.self, from: send(about).0).user.emailAddress
    }

    private func request(
        _ url: String, _ query: [String: String] = [:], method: String = "GET", json: [String: Any]? = nil
    ) async throws -> URLRequest {
        var parts = URLComponents(string: url)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Self.check(await session.data(for: request))
    }

    @discardableResult
    private static func check(_ reply: (Data, URLResponse)) throws -> (Data, HTTPURLResponse) {
        struct Failure: Decodable {
            struct Detail: Decodable { let message: String }
            let error: Detail
        }
        guard let response = reply.1 as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard 200..<300 ~= response.statusCode else {
            let message = (try? JSONDecoder().decode(Failure.self, from: reply.0))?.error.message ?? "알 수 없는 오류"
            throw AppError(errorDescription: "Google Drive 오류 \(response.statusCode): \(message)")
        }
        return (reply.0, response)
    }
}

/// Copies the notes to Google Drive and back. Nothing is ever deleted there, and no note on this iPad is replaced.
@MainActor @Observable
final class Backup {
    static let shared = Backup()

    private(set) var progress: String?
    private(set) var message: String?
    private(set) var error: String?
    private(set) var isSignedIn = GoogleAccount.isSignedIn
    private let drive: Drive
    private static let foldersName = "Folders.plist"

    init(drive: Drive = Drive()) { self.drive = drive }

    func signIn(with browser: WebAuthenticationSession) async {
        await run("로그인 중") {
            do {
                try await GoogleAccount.signIn(with: browser)
            } catch ASWebAuthenticationSessionError.canceledLogin {
                return nil
            }
            UserDefaults.standard.set(try await self.drive.account(), forKey: "backupAccount")
            return nil
        }
    }

    func signOut() {
        GoogleAccount.signOut()
        for key in ["backupAccount", "backupDate"] { UserDefaults.standard.removeObject(forKey: key) }
        (isSignedIn, message, error) = (false, nil, nil)
    }

    func backUp(_ store: NoteStore) async {
        await run("백업 준비 중") { try await self.copy(from: store) }
    }

    func restore(to store: NoteStore) async {
        await run("백업 확인 중") { try await self.copy(to: store) }
    }

    private func run(_ start: String, _ work: () async throws -> String?) async {
        guard progress == nil else { return }
        (progress, message, error) = (start, nil, nil)
        // A sleeping iPad would stop the transfer.
        UIApplication.shared.isIdleTimerDisabled = true
        do { message = try await work() } catch { self.error = error.localizedDescription }
        UIApplication.shared.isIdleTimerDisabled = false
        progress = nil
        isSignedIn = GoogleAccount.isSignedIn
    }

    // shortcut: one file after the other, send several at once if the first backup takes too long
    private func copy(from store: NoteStore) async throws -> String {
        var folder = try await drive.folder()
        if folder == nil { folder = try await drive.makeFolder() }
        guard let folder else { return "" }
        let old = try await drive.contents(of: folder)
        func upload(_ data: Data, as name: String) async throws {
            let sum = await Task.detached { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }.value
            guard old[name]?.md5Checksum != sum else { return }
            try await drive.upload(data, as: name, over: old[name], in: folder)
        }

        // The folders of a backup that is not restored yet are kept.
        let folders = store.folders + (try await self.folders(in: old)).filter { other in !store.folders.contains { $0.id == other.id } }
        if !folders.isEmpty { try await upload(PropertyListEncoder().encode(folders), as: Self.foldersName) }
        let files = store.notes.flatMap(store.files(of:))
        for (index, file) in files.enumerated() {
            progress = "백업 중 \(index + 1) / \(files.count)"
            // A note can be deleted meanwhile.
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try await upload(Data(contentsOf: file, options: .mappedIfSafe), as: file.lastPathComponent)
        }
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "backupDate")
        return "노트 \(store.notes.count)개를 백업했습니다."
    }

    private func copy(to store: NoteStore) async throws -> String {
        guard let folder = try await drive.folder() else {
            throw AppError(errorDescription: "이 계정의 Google Drive에 백업이 없습니다.")
        }
        let files = try await drive.contents(of: folder)
        let missing = files.values.filter { file in
            guard file.name.hasSuffix(".json"), let id = UUID(uuidString: String(file.name.dropLast(5))) else { return false }
            return !store.notes.contains { $0.id == id }
        }
        var unreadable = 0
        for (index, file) in missing.enumerated() {
            progress = "가져오는 중 \(index + 1) / \(missing.count)"
            let data = try await drive.download(file)
            guard let note = try? JSONDecoder().decode(Note.self, from: data) else {
                unreadable += 1
                continue
            }
            // The note comes last, so that an interrupted restore brings it again.
            for part in store.files(of: note).dropLast() where !FileManager.default.fileExists(atPath: part.path) {
                guard let copy = files[part.lastPathComponent] else { continue }
                try await drive.download(copy).write(to: part, options: .atomic)
            }
            try store.restore(note, from: data)
        }
        for other in try await folders(in: files) where !store.folders.contains(where: { $0.id == other.id }) { store.save(other) }
        return "노트 \(missing.count - unreadable)개를 가져왔습니다."
            + (unreadable == 0 ? "" : " \(unreadable)개는 이 버전의 앱에서 읽을 수 없습니다.")
    }

    private func folders(in files: [String: Drive.File]) async throws -> [Folder] {
        guard let file = files[Self.foldersName] else { return [] }
        return try await PropertyListDecoder().decode([Folder].self, from: drive.download(file))
    }
}

/// The part of the settings about the backup.
struct BackupSection: View {
    @Environment(NoteStore.self) private var store
    @Environment(\.webAuthenticationSession) private var browser
    @AppStorage("backupAccount") private var account = ""
    @AppStorage("backupDate") private var date = 0.0
    private let backup = Backup.shared

    var body: some View {
        Section {
            if backup.isSignedIn {
                LabeledContent("계정", value: account)
                if date > 0 {
                    LabeledContent("마지막 백업", value: Date(timeIntervalSince1970: date).formatted(date: .abbreviated, time: .shortened))
                }
                Button("지금 백업") { Task { await backup.backUp(store) } }
                Button("백업에서 노트 가져오기") { Task { await backup.restore(to: store) } }
                Button("로그아웃", role: .destructive) { backup.signOut() }
            } else {
                Button("Google 계정으로 로그인") { Task { await backup.signIn(with: browser) } }
            }
            if let progress = backup.progress {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(progress).monospacedDigit()
                }
            }
            if let message = backup.message { Text(message).foregroundStyle(.secondary) }
            if let error = backup.error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Google Drive 백업")
        } footer: {
            Text("내 드라이브의 \"케미노트 백업\" 폴더에 저장합니다. 가져오기는 이 iPad에 없는 노트만 추가하고, 있는 노트는 바꾸지 않습니다.")
        }
        .disabled(backup.progress != nil)
    }
}
