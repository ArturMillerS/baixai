// Baixaí — cola um link, mostra o que vai baixar e baixa com yt-dlp (vídeo/áudio)
// ou gallery-dl (fotos e carrosséis).

import SwiftUI
import AppKit

// MARK: - Execução das ferramentas

struct ToolResult {
    var status: Int32
    var out: String
    var err: String
    var ok: Bool { status == 0 }
}

/// Junta stdout/stderr e entrega cada linha completa assim que chega.
final class Collector {
    private let lock = NSLock()
    private var out = Data(), err = Data()
    private var pending: [Bool: Data] = [:]
    private let onLine: (String) -> Void

    init(onLine: @escaping (String) -> Void) { self.onLine = onLine }

    func add(_ data: Data, isErr: Bool) {
        guard !data.isEmpty else { return }
        lock.lock()
        if isErr { err.append(data) } else { out.append(data) }
        var buf = pending[isErr] ?? Data()
        buf.append(data)
        var lines: [String] = []
        while let i = buf.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            lines.append(String(decoding: buf.subdata(in: 0..<i), as: UTF8.self))
            buf = buf.subdata(in: (i + 1)..<buf.count)
        }
        pending[isErr] = buf
        lock.unlock()
        lines.filter { !$0.isEmpty }.forEach(onLine)
    }

    var outString: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
    var errString: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
}

final class Job {
    var process: Process?
    func cancel() { process?.terminate() }
}

enum Runner {
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    static func executable(_ name: String) -> String? {
        searchPaths.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ name: String, _ args: [String], job: Job, onLine: @escaping (String) -> Void) async -> ToolResult {
        guard let exe = executable(name) else {
            return ToolResult(status: -1, out: "", err: "\(name) não está instalado. Rode no Terminal: brew install \(name)")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":") + ":/usr/sbin:/sbin"
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        let collector = Collector(onLine: onLine)
        outPipe.fileHandleForReading.readabilityHandler = { collector.add($0.availableData, isErr: false) }
        errPipe.fileHandleForReading.readabilityHandler = { collector.add($0.availableData, isErr: true) }

        return await withCheckedContinuation { cont in
            p.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                collector.add(outPipe.fileHandleForReading.readDataToEndOfFile(), isErr: false)
                collector.add(errPipe.fileHandleForReading.readDataToEndOfFile(), isErr: true)
                cont.resume(returning: ToolResult(status: proc.terminationStatus, out: collector.outString, err: collector.errString))
            }
            do {
                try p.run()
                job.process = p
            } catch {
                cont.resume(returning: ToolResult(status: -1, out: "", err: error.localizedDescription))
            }
        }
    }
}

// MARK: - O que foi encontrado no link

enum Engine { case ytdlp, gallery }
enum Kind { case video, audio, playlist, gallery }

struct MediaInfo {
    var url: String
    var engine: Engine
    var kind: Kind
    var title = "Sem título"
    var uploader: String?
    var site = ""
    var duration: Double?
    var quality: String?
    var thumbnail: URL?
    var count = 1
    var videoCount = 0
    var imageCount = 0
    var folderName = "Baixaí"
    var isStory = false
    var expires: Date?

    var badge: String {
        if isStory {
            if count > 1 { return "Stories · \(count)" }
            return videoCount == 1 ? "Story · Vídeo" : "Story · Foto"
        }
        switch kind {
        case .video: return "Vídeo"
        case .audio: return "Áudio"
        case .playlist: return "Playlist · \(count) \(count == 1 ? "item" : "itens")"
        case .gallery:
            if count == 1 { return videoCount == 1 ? "Vídeo" : "Foto" }
            if videoCount == 0 { return "Carrossel · \(imageCount) fotos" }
            if imageCount == 0 { return "Carrossel · \(videoCount) vídeos" }
            return "Carrossel · \(imageCount) \(imageCount == 1 ? "foto" : "fotos") e \(videoCount) \(videoCount == 1 ? "vídeo" : "vídeos")"
        }
    }

    var symbol: String {
        switch kind {
        case .video: return "film"
        case .audio: return "music.note"
        case .playlist: return "list.bullet.rectangle"
        case .gallery: return count == 1 && videoCount == 0 ? "photo" : "photo.on.rectangle.angled"
        }
    }

    var details: String {
        var parts: [String] = []
        if !site.isEmpty { parts.append(site) }
        if let d = duration, d > 0 { parts.append(formatDuration(d)) }
        if let q = quality { parts.append(q) }
        if let e = expires, e > Date() {
            let h = Int(e.timeIntervalSinceNow / 3600)
            parts.append(h >= 1 ? "some em \(h) h" : "some em menos de 1 h")
        }
        return parts.joined(separator: " · ")
    }

    var isMultiple: Bool { kind == .playlist || (kind == .gallery && count > 1) }
}

func str(_ v: Any?) -> String? {
    if let s = v as? String, !s.isEmpty { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
}

func formatDuration(_ secs: Double) -> String {
    let s = Int(secs.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

func sanitizeFileName(_ s: String) -> String {
    let cleaned = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        .components(separatedBy: .newlines).joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
    return String(cleaned.prefix(80))
}

func thumbnailURL(_ j: [String: Any]) -> URL? {
    if let t = str(j["thumbnail"]), t.hasPrefix("http") { return URL(string: t) }
    if let ts = j["thumbnails"] as? [[String: Any]], let t = ts.last.flatMap({ str($0["url"]) }), t.hasPrefix("http") {
        return URL(string: t)
    }
    return nil
}

func parseYtdlp(_ json: String, url: String) -> MediaInfo? {
    guard let data = json.data(using: .utf8),
          let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    var info = MediaInfo(url: url, engine: .ytdlp, kind: .video)
    info.title = str(j["title"]) ?? str(j["id"]) ?? "Sem título"
    info.uploader = str(j["uploader"]) ?? str(j["channel"]) ?? str(j["playlist_uploader"])
    info.site = siteName(domain: str(j["webpage_url_domain"]), fallback: str(j["extractor_key"]))
    info.thumbnail = thumbnailURL(j)

    let type = str(j["_type"]) ?? "video"
    if type == "playlist" || type == "multi_video" {
        let entries = (j["entries"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        guard !entries.isEmpty else { return nil }
        info.kind = .playlist
        info.count = entries.count
        if info.thumbnail == nil { info.thumbnail = entries.lazy.compactMap(thumbnailURL).first }
        let total = entries.compactMap { ($0["duration"] as? NSNumber)?.doubleValue }.reduce(0, +)
        if total > 0 { info.duration = total }
        return info
    }

    let formats = (j["formats"] as? [[String: Any]]) ?? []
    let isVideo: ([String: Any]) -> Bool = { f in
        if let v = str(f["vcodec"]) { return v != "none" }
        return (f["height"] as? NSNumber) != nil
    }
    let hasVideo = formats.isEmpty ? isVideo(j) : formats.contains(where: isVideo)
    info.kind = hasVideo ? .video : .audio
    info.duration = (j["duration"] as? NSNumber)?.doubleValue
    if hasVideo {
        // "1080p" é o lado menor do vídeo, então um Reel 1080x1920 é 1080p
        let shortSide: ([String: Any]) -> Int? = { f in
            guard let w = (f["width"] as? NSNumber)?.intValue, let h = (f["height"] as? NSNumber)?.intValue else {
                return (f["height"] as? NSNumber)?.intValue
            }
            return min(w, h)
        }
        if let p = (formats.compactMap(shortSide).max() ?? shortSide(j)), p > 0 { info.quality = "até \(p)p" }
    }
    return info
}

func siteName(domain: String?, fallback: String?) -> String {
    let known = ["youtube.com": "YouTube", "youtu.be": "YouTube", "instagram.com": "Instagram", "tiktok.com": "TikTok",
                 "x.com": "X", "twitter.com": "X", "facebook.com": "Facebook", "vimeo.com": "Vimeo",
                 "soundcloud.com": "SoundCloud", "twitch.tv": "Twitch", "reddit.com": "Reddit", "pinterest.com": "Pinterest",
                 "threads.net": "Threads", "threads.com": "Threads", "bsky.app": "Bluesky", "linkedin.com": "LinkedIn"]
    if let d = domain?.replacingOccurrences(of: "www.", with: "") {
        return known[d] ?? d
    }
    return fallback ?? ""
}

func parseGallery(_ json: String, url: String) -> MediaInfo? {
    guard let data = json.data(using: .utf8),
          let messages = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
    var files: [(url: String, meta: [String: Any])] = []
    for case let m as [Any] in messages {
        guard let code = (m.first as? NSNumber)?.intValue, code == 3, m.count > 2, let u = m[1] as? String else { continue }
        files.append((u, m[2] as? [String: Any] ?? [:]))
    }
    guard let first = files.first else { return nil }
    let meta = first.meta
    let videoExts: Set<String> = ["mp4", "webm", "mov", "m4v", "mkv"]
    let videos = files.filter { videoExts.contains(str($0.meta["extension"])?.lowercased() ?? "") }.count

    var info = MediaInfo(url: url, engine: .gallery, kind: .gallery)
    info.count = files.count
    info.videoCount = videos
    info.imageCount = files.count - videos
    let category = str(meta["category"]) ?? ""
    info.site = category.prefix(1).uppercased() + category.dropFirst()
    info.uploader = str(meta["username"]) ?? str(meta["fullname"]) ?? str(meta["author"])
        ?? (meta["user"] as? [String: Any]).flatMap { str($0["name"]) ?? str($0["username"]) }
    let text = str(meta["description"]) ?? str(meta["title"]) ?? str(meta["content"])
    if let line = text?.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
        info.title = line.count > 120 ? String(line.prefix(117)) + "…" : line
    } else if let u = info.uploader {
        info.title = "Post de \(u)"
    }
    let imageFile = files.first { !videoExts.contains(str($0.meta["extension"])?.lowercased() ?? "") }
    info.thumbnail = [imageFile?.url, str(meta["display_url"]), str(meta["thumbnail"])]
        .compactMap { $0 }.first { $0.hasPrefix("http") }.flatMap(URL.init(string:))
    var postID = str(meta["post_shortcode"]) ?? str(meta["shortcode"]) ?? str(meta["post_id"]) ?? str(meta["id"])

    // Stories e destaques do Instagram: sem legenda, somem em 24 h, vão todos para a mesma pasta
    let sub = str(meta["subcategory"]) ?? ""
    if category == "instagram", sub == "stories" || sub == "highlights" {
        info.isStory = true
        if text == nil, let u = info.uploader {
            info.title = sub == "highlights" ? "Destaque de @\(u)" : (files.count > 1 ? "Stories de @\(u)" : "Story de @\(u)")
        }
        if sub == "stories", let e = str(meta["expires"]) {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            f.timeZone = TimeZone(identifier: "UTC")
            info.expires = f.date(from: e)
        }
        postID = "Stories"
    }
    info.folderName = sanitizeFileName([info.site, info.uploader, postID].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - "))
    if info.folderName.isEmpty { info.folderName = "Baixaí" }
    return info
}

// MARK: - Estado do app

enum Phase {
    case idle
    case analyzing
    case preview(MediaInfo)
    case downloading(MediaInfo)
    case done([URL], MediaInfo, partial: Bool)
    case failed(String)
}

@MainActor
final class Model: ObservableObject {
    @Published var url = ""
    @Published var phase: Phase = .idle
    @Published var audioOnly = false
    @Published var progress: Double?
    @Published var status = ""
    @Published var thumb: NSImage?
    @Published var safariBlocked = false

    var downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    private var job = Job()
    private var cancelled = false
    private var useCookies = true

    var isBusy: Bool {
        switch phase { case .analyzing, .downloading: return true; default: return false }
    }

    // Login do Safari: sem Acesso Total ao Disco o macOS bloqueia a leitura dos cookies.
    private static func cookiesDenied(_ err: String) -> Bool {
        err.contains("Operation not permitted") && err.contains("Cookies")
    }

    private func run(_ tool: String, _ args: [String], onLine: @escaping (String) -> Void = { _ in }) async -> ToolResult {
        job = Job()
        let cookieArgs = useCookies ? ["--cookies-from-browser", "safari"] : []
        var r = await Runner.run(tool, cookieArgs + args, job: job, onLine: onLine)
        if useCookies && Self.cookiesDenied(r.err) {
            useCookies = false
            safariBlocked = true
            if r.ok { return r }  // gallery-dl só avisa e segue sem login
            job = Job()
            r = await Runner.run(tool, args, job: job, onLine: onLine)
        }
        return r
    }

    func pasteClipboard(onlyIfEmpty: Bool = false) {
        guard !isBusy, !(onlyIfEmpty && !url.isEmpty),
              let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              s.hasPrefix("http"), !s.contains("\n") else { return }
        url = s
        if case .preview = phase { phase = .idle }
    }

    /// Enter no campo: analisa um link novo ou baixa o que já está no preview.
    func primaryAction() {
        if case .preview(let info) = phase, info.url == cleanURL { download() } else { analyze() }
    }

    private var cleanURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    func analyze() {
        let link = cleanURL
        guard !isBusy, !link.isEmpty else { return }
        guard link.hasPrefix("http") else {
            phase = .failed("Isso não parece um link. Cole um endereço que comece com https://")
            return
        }
        phase = .analyzing
        status = "Verificando o link…"
        cancelled = false
        thumb = nil
        Task {
            // Stories do Instagram: o yt-dlp não consegue lê-los, então vai direto ao gallery-dl
            let story = Self.isInstagramStory(link)
            var r = ToolResult(status: 1, out: "", err: "")
            if !story {
                r = await run("yt-dlp", ["-J", "--flat-playlist", "--no-playlist", "--no-warnings", link])
                if cancelled { phase = .idle; return }
                if r.ok, let info = parseYtdlp(r.out, url: link) { await showPreview(info); return }
            }

            status = story ? "Procurando o story…" : "Procurando fotos…"
            let g = await run("gallery-dl", ["-j", link])
            if cancelled { phase = .idle; return }
            if let info = parseGallery(g.out, url: link) { await showPreview(info); return }

            phase = .failed(explain(r.err, g.err, g.out))  // com -j o gallery-dl põe o erro no JSON
        }
    }

    static func isInstagramStory(_ link: String) -> Bool {
        guard let u = URL(string: link), let host = u.host?.lowercased(), host.hasSuffix("instagram.com") else { return false }
        return u.path.hasPrefix("/stories/")
    }

    private func showPreview(_ info: MediaInfo) async {
        audioOnly = info.kind == .audio
        phase = .preview(info)
        guard let t = info.thumbnail else { return }
        if let (data, _) = try? await URLSession.shared.data(from: t), let img = NSImage(data: data),
           case .preview(let current) = phase, current.url == info.url {
            thumb = img
        }
    }

    func download() {
        guard case .preview(let info) = phase else { return }
        phase = .downloading(info)
        progress = nil
        status = "Preparando…"
        cancelled = false
        Task {
            let dir = downloadsDir.path
            var files: [URL] = []
            let r: ToolResult
            switch info.engine {
            case .ytdlp:
                let template = info.kind == .playlist
                    ? "\(dir)/%(playlist_title,playlist_id)s/%(playlist_index)03d - %(title).70B [%(id)s].%(ext)s"
                    : "\(dir)/%(title).80B [%(id)s].%(ext)s"
                var args = ["--no-warnings", "--newline", "--progress",
                            "--progress-template", "download:BXP %(progress.downloaded_bytes)s %(progress.total_bytes,progress.total_bytes_estimate)s %(info.playlist_index)s",
                            "--print", "after_move:BXF %(filepath)s", "-o", template]
                if info.kind != .playlist { args.append("--no-playlist") }
                args += audioOnly || info.kind == .audio ? ["-x", "--audio-format", "mp3"]
                                  : ["-S", "res,vcodec:h264", "--merge-output-format", "mp4"]
                args.append(info.url)
                let total = info.count
                r = await run("yt-dlp", args) { line in
                    DispatchQueue.main.async { self.ytdlpProgress(line, total: total) }
                }
                files = r.out.components(separatedBy: .newlines)
                    .filter { $0.hasPrefix("BXF ") }.map { URL(fileURLWithPath: String($0.dropFirst(4))) }

            case .gallery:
                let folder = downloadsDir.appendingPathComponent(info.folderName).path
                let total = info.count
                var seen = 0
                r = await run("gallery-dl", ["-D", folder, info.url]) { line in
                    guard line.hasPrefix("/") || line.hasPrefix("# /") else { return }
                    DispatchQueue.main.async {
                        seen += 1
                        self.progress = Double(seen) / Double(max(total, 1))
                        self.status = total > 1 ? "Baixando \(seen) de \(total)…" : "Baixando…"
                    }
                }
                files = r.out.components(separatedBy: .newlines)
                    .map { $0.hasPrefix("# ") ? String($0.dropFirst(2)) : $0 }
                    .filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
            }

            if cancelled { phase = .preview(info); return }
            files = files.filter { FileManager.default.fileExists(atPath: $0.path) }
            if files.isEmpty {
                phase = .failed(explain(r.err))
            } else {
                phase = .done(files, info, partial: !r.ok)
                NSSound(named: "Glass")?.play()
            }
        }
    }

    private func ytdlpProgress(_ line: String, total: Int) {
        guard line.hasPrefix("BXP ") else { return }
        let parts = line.split(separator: " ").map(String.init)
        guard parts.count >= 3 else { return }
        let done = Double(parts[1]), size = Double(parts[2])
        if let d = done, let s = size, s > 0 {
            progress = min(d / s, 1)
        } else {
            progress = nil
        }
        if progress == 1 {
            status = "Finalizando…"
        } else if total > 1, parts.count > 3, let i = Int(parts[3]) {
            status = "Baixando item \(i) de \(total)…"
        } else {
            status = "Baixando…"
        }
    }

    func cancel() {
        cancelled = true
        job.cancel()
    }

    func reset() {
        phase = .idle
        url = ""
        thumb = nil
    }

    private func explain(_ errs: String...) -> String {
        let all = errs.joined(separator: "\n")
        let low = all.lowercased()
        if low.contains("story could not be found") {
            return "Esse story não está mais disponível. Stories somem 24 horas depois de postados, ou podem ter sido apagados."
        }
        if low.contains("login") || low.contains("log in") || low.contains("sign in") || low.contains("private") {
            return safariBlocked
                ? "Esse conteúdo exige login, mas o Baixaí ainda não tem permissão para usar o login do Safari. Use o botão abaixo para liberar."
                : "Esse conteúdo exige login. Entre na sua conta no Safari e tente de novo."
        }
        if low.contains("not a valid url") || low.contains("unsupported url") {
            return "Não encontrei nada para baixar nesse link. Confira se copiou o endereço completo."
        }
        if low.contains("404") || low.contains("unavailable") || low.contains("removed") {
            return "Esse conteúdo não está disponível. Pode ter sido apagado ou ser restrito à sua região."
        }
        let last = all.components(separatedBy: .newlines)
            .last { $0.contains("ERROR") || $0.contains("[error]") || $0.contains("não está instalado") }
        return "Não consegui baixar esse link." + (last.map { "\n\n" + $0 } ?? "")
    }
}

// MARK: - Interface

struct ContentView: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
                    .resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Baixaí").font(.title2.bold())
                    Text("Vídeos, áudios, fotos e playlists de quase qualquer site")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                TextField("Cole o link aqui", text: $m.url)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .onSubmit { m.primaryAction() }
                    .disabled(m.isBusy)
                Button("Colar") { m.pasteClipboard() }
                    .controlSize(.large)
                    .disabled(m.isBusy)
                Button("Analisar") { m.analyze() }
                    .controlSize(.large)
                    .disabled(m.isBusy || m.url.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            content

            if m.safariBlocked { SafariBanner() }
        }
        .padding(22)
        .frame(width: 580)
        .onAppear { m.pasteClipboard(onlyIfEmpty: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            m.pasteClipboard(onlyIfEmpty: true)
        }
    }

    @ViewBuilder private var content: some View {
        switch m.phase {
        case .idle:
            Text("Funciona com YouTube, Instagram, TikTok, X, Vimeo, SoundCloud e mais de mil outros sites. Os arquivos vão para a pasta Downloads.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

        case .analyzing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(m.status).foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar") { m.cancel() }.keyboardShortcut(.cancelAction)
            }

        case .preview(let info):
            VStack(alignment: .leading, spacing: 16) {
                PreviewCard(info: info, thumb: m.thumb)
                HStack {
                    if info.kind == .video || info.kind == .playlist {
                        Picker("", selection: $m.audioOnly) {
                            Text("Vídeo").tag(false)
                            Text("Só áudio (MP3)").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    }
                    Text(destination(info)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button { m.download() } label: {
                        Label("Baixar", systemImage: "arrow.down.circle.fill").padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
            }

        case .downloading(let info):
            VStack(alignment: .leading, spacing: 16) {
                PreviewCard(info: info, thumb: m.thumb)
                VStack(alignment: .leading, spacing: 6) {
                    if let p = m.progress {
                        ProgressView(value: p)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                    HStack {
                        Text(m.status).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        if let p = m.progress, p < 1 {
                            Text("\(Int(p * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Button("Cancelar") { m.cancel() }.keyboardShortcut(.cancelAction)
                    }
                }
            }

        case .done(let files, let info, let partial):
            DoneView(files: files, info: info, partial: partial, thumb: m.thumb) { m.reset() }

        case .failed(let message):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title3)
                Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
        }
    }

    private func destination(_ info: MediaInfo) -> String {
        info.isMultiple ? "Salva numa pasta em Downloads" : (info.kind == .audio ? "Salva em Downloads como MP3" : "Salva em Downloads")
    }
}

struct PreviewCard: View {
    let info: MediaInfo
    let thumb: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ZStack {
                Color.secondary.opacity(0.12)
                if let t = thumb {
                    Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: info.symbol).font(.system(size: 34)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 150, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                Label(info.badge, systemImage: info.symbol)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .foregroundStyle(Color.accentColor)
                Text(info.title).font(.headline).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let u = info.uploader {
                    Text(u).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                if !info.details.isEmpty {
                    Text(info.details).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct DoneView: View {
    let files: [URL]
    let info: MediaInfo
    let partial: Bool
    let thumb: NSImage?
    let again: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(files.count == 1 ? "Pronto! Arquivo salvo." : "Pronto! \(files.count) arquivos salvos.")
                        .font(.headline)
                    Text(files.count == 1 ? files[0].lastPathComponent : "Em Downloads/\(folder.lastPathComponent)")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                }
            }
            if partial {
                Text("Alguns itens não puderam ser baixados.").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button { NSWorkspace.shared.open(files.count == 1 ? files[0] : folder) } label: {
                    Label("Abrir", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                Button { NSWorkspace.shared.activateFileViewerSelecting(files) } label: {
                    Label("Mostrar no Finder", systemImage: "folder")
                }
                Spacer()
                Button("Baixar outro", action: again)
            }
            .controlSize(.large)
        }
    }

    private var folder: URL { files[0].deletingLastPathComponent() }
}

struct SafariBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Login do Safari indisponível").font(.callout.weight(.semibold))
                Text("Para baixar Stories, posts privados e carrosséis de fotos do Instagram, adicione o Baixaí em Acesso Total ao Disco e abra o app de novo.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Abrir Ajustes") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct BaixaiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("Baixaí", id: "main") {
            ContentView(m: model)
        }
        .windowResizability(.contentSize)
    }
}

// MARK: - Modo de teste (sem janela)
//   Baixai --test analyze <link>
//   Baixai --test download <link> <pasta> [audio]
//   Baixai --test render <link> <arquivo.png>

@MainActor
enum SelfTest {
    static func run(_ args: [String]) async {
        let m = Model()
        m.url = args[2]
        m.analyze()
        while case .analyzing = m.phase { try? await Task.sleep(nanoseconds: 200_000_000) }
        switch m.phase {
        case .preview(let i):
            print("PREVIEW kind=\(i.kind) engine=\(i.engine) badge=\(i.badge)")
            print("  title=\(i.title)\n  uploader=\(i.uploader ?? "-") details=\(i.details)\n  thumb=\(i.thumbnail?.absoluteString.prefix(80) ?? "-") folder=\(i.folderName)")
        case .failed(let msg): print("FAILED \(msg)")
        default: print("UNEXPECTED \(m.phase)")
        }
        print("safariBlocked=\(m.safariBlocked)")

        if args[1] == "render", case .preview = m.phase {
            for _ in 0..<50 where m.thumb == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            let r = ImageRenderer(content: ContentView(m: m).background(Color(nsColor: .windowBackgroundColor)))
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: args[3]))
                print("RENDERED \(args[3])")
            }
        }

        if args[1] == "download", case .preview = m.phase {
            m.downloadsDir = URL(fileURLWithPath: args[3])
            m.audioOnly = args.count > 4 && args[4] == "audio"
            m.download()
            var lastStatus = ""
            while case .downloading = m.phase {
                if m.status != lastStatus { lastStatus = m.status; print("  status: \(m.status) \(m.progress.map { "\(Int($0 * 100))%" } ?? "")") }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            switch m.phase {
            case .done(let files, _, let partial):
                print("DONE partial=\(partial)")
                files.forEach { print("  \($0.path)") }
            case .failed(let msg): print("FAILED \(msg)")
            default: print("UNEXPECTED \(m.phase)")
            }
        }
    }
}

@main
enum Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--test", args.count >= 3 {
            _ = NSApplication.shared
            Task { @MainActor in
                await SelfTest.run(args)
                exit(0)
            }
            RunLoop.main.run()
        } else {
            BaixaiApp.main()
        }
    }
}
