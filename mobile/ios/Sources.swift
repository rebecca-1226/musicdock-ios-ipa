import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

typealias Object = [String:Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String {
        for k in keys {
            if let s = self[k] as? String, !s.isEmpty { return s }
            if let n = self[k] as? NSNumber { return n.stringValue }
        }
        return ""
    }
    func obj(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
    func names(_ key: String) -> String { rows(key).map { $0.str("name") }.joined(separator: " / ") }
}

func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#039;", with: "'")
        .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "\\u0026", with: "&")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func clock(_ sec: Int) -> String { String(format: "%d:%02d", max(0,sec)/60,max(0,sec)%60) }
func seconds(_ s: String) -> Int {
    let v = s.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
    return v.isFinite && v > 0 && v < 10_000_000 ? Int(v) : 0
}
func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? ""
}

struct Track: Identifiable, Codable, Hashable {
    static let names = ["网易云","酷我","5sing","Audius","ccMixter","维基共享","Jamendo","FMA","互联网档案馆","QQ 音乐","本地","示例","汽水音乐"]
    let source: Int
    let sid: String
    var title: String
    var artist: String
    var duration = 0
    var cover = ""
    var link = ""
    var format = ""
    var file = ""
    var id: String { "\(source)-\(sid)" }
    var label: String { Self.names[source] }
    static let tide = Track(source: 11, sid: "tide", title: "潮汐来信", artist: "MusicDock", duration: 60,
        link: "https://raw.githubusercontent.com/HRuiCcc/RuiC-MusicDock/8d96ec794bc572bf80e8efccb98e344bb28c8be0/web/tide.mp3", format: "MP3")
}

struct Verse: Identifiable {
    var id: Int
    var text: String
    static func parse(_ lrc: String) -> [Verse] {
        let pattern = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let offset = lrc.range(of: #"(?i)\[offset:\s*[+-]?\d+\]"#, options: .regularExpression)
            .flatMap { Int(lrc[$0].dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) } ?? 0
        var entries: [Int:String] = [:]
        for raw in lrc.components(separatedBy: .newlines) {
            let span = NSRange(raw.startIndex..., in: raw)
            let words = pattern.stringByReplacingMatches(in: raw, range: span, withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            for match in pattern.matches(in: raw, range: span) {
                func part(_ i: Int) -> String { Range(match.range(at: i), in: raw).map { String(raw[$0]) } ?? "0" }
                let ms = (Int(part(1)) ?? 0)*60000 + (Int(part(2)) ?? 0)*1000
                let key = max(0, ms + (Int((part(3)+"000").prefix(3)) ?? 0) - max(-86400000,min(86400000,offset)))
                if let prev = entries[key], prev != words { entries[key] = prev + " / " + words }
                else { entries[key] = words }
            }
        }
        return entries.keys.sorted().map { Verse(id: $0, text: entries[$0]!) }
    }
}

enum API {
    static let net = "https://music.163.com/api/"
    static let five = "http://mobileapi.5sing.kugou.com/song/"
    static let jam = "https://www.jamendo.com/api/"
    static let archive = "https://archive.org/"
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 24
        c.httpMaximumConnectionsPerHost = 3
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func url(_ s: String) throws -> URL {
        let https = s.hasPrefix("http://") ? "https://" + String(s.dropFirst(7)) : s
        guard let u = URL(string: https), u.scheme == "https", u.host != nil, u.user == nil else { throw URLError(.badURL) }
        return u
    }
    static func bytes(_ s: String, _ form: String? = nil) async throws -> Data {
        let address: URL
        if s.hasPrefix(five) || s.hasPrefix("http://search.5sing.kugou.com/") {
            guard let u = URL(string: s) else { throw URLError(.badURL) }
            address = u
        } else { address = try url(s) }
        var r = URLRequest(url: address)
        if address.host == "ccmixter.org" { r.timeoutInterval = 24 }
        r.setValue("MusicDock/2.1 (https://github.com/HRuiCcc/RuiC-MusicDock)", forHTTPHeaderField: "User-Agent")
        if let body = form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(body.utf8)
        }
        let refs = ["music.163.com":"https://music.163.com/","search.kuwo.cn":"https://www.kuwo.cn/",
                    "search.5sing.kugou.com":"http://5sing.kugou.com/","c.y.qq.com":"https://y.qq.com/",
                    "u.y.qq.com":"https://y.qq.com/","ccmixter.org":"https://ccmixter.org/","freemusicarchive.org":"https://freemusicarchive.org/"]
        if let ref = refs[address.host ?? ""] { r.setValue(ref, forHTTPHeaderField: "Referer") }
        if address.host == "mobi.kuwo.cn" { r.setValue("okhttp/3.10.0", forHTTPHeaderField: "User-Agent") }
        #if canImport(CryptoKit)
        if s.hasPrefix(jam) {
            let nonce = "0.\(UInt64.random(in: 1...UInt64.max))"
            let hash = Insecure.SHA1.hash(data: Data((address.path+nonce).utf8)).map { String(format: "%02x",$0) }.joined()
            r.setValue("$\(hash)*\(nonce)~", forHTTPHeaderField: "x-jam-call")
            r.setValue("4rkl5f", forHTTPHeaderField: "x-jam-version")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "x-requested-with")
            r.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            r.setValue("https://www.jamendo.com/search", forHTTPHeaderField: "Referer")
        }
        #endif
        let (data,response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4*1024*1024 else { throw URLError(.badServerResponse) }
        return data
    }
    static func json(_ data: Data) throws -> Any {
        if let value = try? JSONSerialization.jsonObject(with: data) { return value }
        // Kuwo also sends single-quoted JSON with escaped apostrophes.
        var out = "", inside = false, escaped = false
        for ch in String(decoding: data, as: UTF8.self) {
            if escaped {
                if ch != "'" && ch != "&" { out.append("\\") }
                out.append(ch); escaped = false
            } else if ch == "\\" && inside { escaped = true }
            else if ch == "'" { out.append("\""); inside.toggle() }
            else if ch == "\"" && inside { out += "\\\"" }
            else { out.append(ch) }
        }
        return try JSONSerialization.jsonObject(with: Data(out.utf8))
    }
    static func get(_ s: String, _ form: String? = nil) async throws -> Object {
        try await json(bytes(s,form)) as? Object ?? [:]
    }
    static func array(_ s: String) async throws -> [Object] {
        try await json(bytes(s)) as? [Object] ?? []
    }
    static func fma(_ data: Data) -> [Object] {
        String(decoding: data, as: UTF8.self).components(separatedBy: "data-track-info='").dropFirst().compactMap { part in
            guard let end = part.firstIndex(of: "'") else { return nil }
            let text = part[..<end].replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
            return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object
        }
    }
    static func parse(_ source: Int, _ rows: [Object], _ high: Bool) -> [Track] {
        var seen = Set<String>()
        return rows.prefix(300).compactMap { r -> Track? in
            var id = r.str("id"), name = r.str("name","title"), artist = "", cover = "", link = "", format = ""
            var sec = seconds(r.str("duration"))
            switch source {
            case 0:
                artist = r.names(r["ar"] != nil ? "ar" : "artists")
                sec = seconds(r.str("dt","duration")) / 1000
                cover = r.obj(r["al"] != nil ? "al" : "album").str("picUrl")
                if !cover.isEmpty && !cover.contains("?") { cover += "?param=240y240" }
            case 1:
                id = r.str("DC_TARGETID","MUSICRID","rid","musicrid").replacingOccurrences(of: "MUSIC_", with: "")
                name = r.str("SONGNAME","NAME","name"); artist = r.str("ARTIST","artist")
                sec = seconds(r.str("DURATION","duration")); cover = r.str("web_albumpic_short","PICPATH","pic","albumpic")
                if !cover.isEmpty && !cover.hasPrefix("http") { cover = "https://img1.kuwo.cn/star/albumcover/" + cover }
            case 2:
                guard !r.str("songId").isEmpty else { return nil }
                id = r.str("songId")+":"+(r.str("typeEname").isEmpty ? "yc" : r.str("typeEname"))
                name = r.str("songName"); artist = r.str("singer")
            case 3:
                guard r["is_streamable"] as? Bool != false else { return nil }
                artist = r.obj("user").str("name"); cover = r.obj("artwork").str("150x150","480x480")
                link = "https://api.audius.co/v1/tracks/\(encoded(id))/stream?app_name=MusicDock"
            case 4:
                id = r.str("upload_id"); name = r.str("upload_name"); artist = r.str("user_name")
                for f in r.rows("files") {
                    let info = f.obj("file_format_info")
                    let ext = info.str("default-ext").isEmpty ? (f.str("file_name") as NSString).pathExtension : info.str("default-ext")
                    guard ["mp3","flac","m4a","wav"].contains(ext), f.str("download_url").hasPrefix("http") else { continue }
                    format = ext.uppercased(); link = f.str("download_url"); sec = seconds(info.str("ps"))
                    if ext == (high ? "flac" : "mp3") { break }
                }
                if link.isEmpty { return nil }
            case 5:
                guard let info = r.rows("imageinfo").first, info.str("mime").hasPrefix("audio/") else { return nil }
                link = info.str("url"); id = r.str("pageid")
                artist = info.obj("extmetadata").obj("Artist").str("value")
                format = (link as NSString).pathExtension.uppercased()
                guard ["MP3","WAV","FLAC","M4A","AIFF","AAC"].contains(format) else { return nil }
                name = (name as NSString).deletingPathExtension.replacingOccurrences(of: "File:", with: "").replacingOccurrences(of: "_", with: " ")
            case 6:
                artist = r.obj("artist").str("name"); cover = r.obj("cover").obj("small").str("size150","size200")
            case 7:
                artist = r.str("artistName"); link = r.str("url")
                guard link.hasPrefix("https://freemusicarchive.org/") else { return nil }
            case 9:
                id = r.str("songmid"); name = r.str("songname","name"); artist = r.names("singer"); sec = seconds(r.str("interval"))
                if !r.str("albummid").isEmpty { cover = "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(r.str("albummid")).jpg" }
            default: return nil
            }
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return Track(source: source, sid: id, title: clean(name.isEmpty ? "未知曲目" : name),
                         artist: clean(artist.isEmpty ? Track.names[source] : artist), duration: sec, cover: cover, link: link, format: format)
        }
    }

    static func search(_ src: Int, _ keyword: String, _ high: Bool) async throws -> [Track] {
        let q = encoded(keyword)
        let rows: [Object]
        switch src {
        case 0: rows = try await get(net+"cloudsearch/pc","s=\(q)&type=1&limit=20&offset=0").obj("result").rows("songs")
        case 1: rows = try await get("https://search.kuwo.cn/r.s?all=\(q)&ft=music&itemset=web_2013&client=kt&pn=0&rn=20&rformat=json&encoding=utf8").rows("abslist")
        case 2: rows = try await get("http://search.5sing.kugou.com/home/json?keyword=\(q)&sort=1&page=1&filter=0&type=0").rows("list")
        case 3: rows = try await get("https://api.audius.co/v1/tracks/search?query=\(q)&limit=20&app_name=MusicDock").rows("data")
        case 4: rows = try await array("https://ccmixter.org/api/query?f=json&search=\(q)&limit=5")
        case 5:
            let res = try await get("https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrsearch=filetype%3Aaudio%20\(q)&gsrnamespace=6&gsrlimit=20&prop=imageinfo&iiprop=url%7Cmime%7Cextmetadata&iiextmetadatafilter=Artist")
            if res["error"] != nil { throw URLError(.badServerResponse) }
            rows = res.obj("query").obj("pages").values.compactMap { $0 as? Object }
        case 6: rows = try await array(jam+"search?query=\(q)&type=track&limit=20&identities=www&offset=0")
        case 7: rows = try await fma(bytes("https://freemusicarchive.org/search?quicksearch=\(q)&pageSize=20&page=1"))
        case 8:
            let word = keyword.filter { $0.isLetter || $0.isNumber || $0 == " " }
            let query = encoded("title:(\(word)) AND mediatype:audio AND collection:(netlabels OR audio_music OR etree OR opensource_audio)")
            let docs = try await get(archive+"advancedsearch.php?q=\(query)&fl%5B%5D=identifier&rows=3&output=json&sort%5B%5D=downloads%20desc").obj("response").rows("docs")
            var items: [Track] = []
            for doc in docs.prefix(3) {
                let key = encoded(doc.str("identifier"))
                let data = try await get(archive+"metadata/"+key)
                var best: [String:Track] = [:]
                for file in data.rows("files") {
                    let name = file.str("name")
                    let ext = (name as NSString).pathExtension.lowercased()
                    let stem = (name as NSString).deletingPathExtension
                    guard ["mp3","flac","wav"].contains(ext), !stem.hasSuffix("_sample"), !stem.hasSuffix("_preview"),
                          best[stem] == nil || ext == (high ? "flac" : "mp3") else { continue }
                    let path = key+"/"+encoded(name).replacingOccurrences(of: "%2F", with: "/")
                    best[stem] = Track(source: 8, sid: path, title: file.str("title").isEmpty ? stem : file.str("title"),
                        artist: data.obj("metadata").str("creator"), duration: seconds(file.str("length")),
                        cover: archive+"services/img/"+key, link: archive+"download/"+path, format: ext.uppercased())
                }
                items += best.keys.sorted().compactMap { best[$0] }
                if items.count >= 20 { break }
            }
            return Array(items.prefix(20))
        default: return try await playlist(keyword)
        }
        return parse(src,rows,high)
    }

    static func detect(_ link: String) throws -> (Int,String) {
        guard let u = URLComponents(string: link), ["http","https"].contains(u.scheme ?? ""),
              u.user == nil, u.port == nil, let host = u.host?.lowercased() else { throw URLError(.badURL) }
        let src: Int, arg: String, path: String
        switch host {
        case "music.163.com","y.music.163.com": (src,arg,path) = (0,"id","playlist")
        case "www.kuwo.cn","kuwo.cn","m.kuwo.cn": (src,arg,path) = (1,"pid","playlist_detail")
        case "y.qq.com": (src,arg,path) = (9,"disstid","playlist")
        default: throw URLError(.badURL)
        }
        let route = u.fragment.flatMap { URLComponents(string: $0) } ?? u
        let parts = route.path.split(separator: "/").map(String.init)
        let index = parts.firstIndex(of: path)
        if src == 0 && index == nil { throw URLError(.badURL) }
        var id = route.queryItems?.first(where: { $0.name == arg })?.value ?? ""
        if id.isEmpty, let i = index, parts.indices.contains(i+1) { id = parts[i+1] }
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw URLError(.badURL) }
        return (src,id)
    }
    static func playlist(_ link: String) async throws -> [Track] {
        let (src,id) = try detect(link)
        if src == 0 {
            let p = try await get(net+"v6/playlist/detail?id=\(id)&n=300&s=0").obj("playlist")
            var rows = p.rows("tracks")
            let ids = p.rows("trackIds").prefix(300).map { $0.str("id") }
            if ids.count > rows.count, let more = try? await get(net+"song/detail","ids="+encoded("["+ids.joined(separator: ",")+"]")).rows("songs"), more.count > rows.count { rows = more }
            return parse(0,rows,false)
        }
        if src == 1 {
            let p = try await get("https://m.kuwo.cn/newh5app/wapi/api/www/playlist/playListInfo?pid=\(id)&pn=1&rn=300").obj("data")
            return parse(1,p.rows(p["musicList"] == nil ? "list" : "musicList"),false)
        }
        let p = try await get("https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&format=json&disstid=\(id)").rows("cdlist")
        return parse(9,p.first?.rows("songlist") ?? [],false)
    }
    static func fiveQuery(_ t: Track) -> String {
        let parts = t.sid.components(separatedBy: ":")
        return "?songid="+encoded(parts[0])+"&songtype="+encoded(parts.last ?? "yc")
    }
    static func resolveOriginal(_ t: Track, _ high: Bool) async throws -> URL {
        let id = encoded(t.sid)
        switch t.source {
        case 0:
            for level in high ? ["lossless","exhigh","standard"] : ["exhigh","standard"] {
                let body = "ids=%5B\(id)%5D&level=\(level)&encodeType="+(level == "lossless" ? "flac" : "mp3")
                if let row = try? await get(net+"song/enhance/player/url/v1?"+body,body).rows("data").first,
                   row["freeTrialInfo"] == nil || row["freeTrialInfo"] is NSNull, let target = try? url(row.str("url")) { return target }
                try Task.checkCancellation()
            }
            throw ResolveError("网易云未返回可播放地址（版权/会员限制）")
        case 1:
            for br in high ? ["2000kflac","320kmp3","128kmp3"] : ["320kmp3","128kmp3"] {
                guard let d = try? await get("https://mobi.kuwo.cn/mobi.s?f=web&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk&type=convert_url_with_sign&br=\(br)&rid=\(id)").obj("data") else { continue }
                let dur = Int(d.str("duration")) ?? 0
                // mobi 对付费曲返回 11 秒预览且 rid 不匹配，必须拒绝
                if d.str("rid") == t.sid, dur == 0 || t.duration == 0 || dur >= t.duration * 4 / 5,
                   let target = try? url(d.str("url")), (try? await probe(target, t.duration)) != nil { return target }
            }
            let anti = try url("https://antiserver.kuwo.cn/anti.s?format=mp3&rid=\(id)&type=convert_url&response=res")
            try await probe(anti, t.duration)
            return anti
        case 2: return try await url(get(five+"getSongUrl"+fiveQuery(t)).obj("data").str("squrl","squrl_backup","hqurl","hqurl_backup","lqurl"))
        case 6:
            let d = try await array(jam+"tracks?id%5B%5D="+id).first ?? [:]
            if let mp3 = try? url(d.obj("download").str("mp3")) { return mp3 }
            return try url(d.obj("stream").str("mp32","mp3"))
        case 7:
            let rows = try await fma(bytes(t.link))
            if let row = rows.first(where: { $0.str("id") == t.sid }) { return try url(row.str("fileUrl")) }
        case 9:
            for prefix in ["M800","M500","C400"] {
                let param: Object = ["guid":"10000","songmid":[t.sid],"songtype":[0],"uin":"0","loginflag":1,"platform":"20","filename":[prefix+t.sid+t.sid+(prefix == "C400" ? ".m4a" : ".mp3")]]
                let req: Object = ["req_0":["module":"vkey.GetVkeyServer","method":"CgiGetVkey","param":param] as Object]
                let payload = String(decoding: try JSONSerialization.data(withJSONObject:req), as: UTF8.self)
                let obj = try await get("https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data="+encoded(payload)).obj("req_0").obj("data")
                let path = obj.rows("midurlinfo").first?.str("purl") ?? ""
                let root = (obj["sip"] as? [String])?.first ?? ""
                if !path.isEmpty { return try url(path.hasPrefix("http") ? path : root+path) }
            }
        case 12: return try await sodaStream(t.sid, high)
        default: return try url(t.link)
        }
        throw URLError(.resourceUnavailable)
    }


    struct ResolveError: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }
    // Range 探活：拒绝 HTML、拒绝明显短于全曲的预览文件
    static func probe(_ target: URL, _ expected: Int) async throws {
        var r = URLRequest(url: target)
        r.timeoutInterval = 10
        r.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        r.setValue("AppleCoreMedia/1.0", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: r)
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
            throw ResolveError("音源返回异常状态")
        }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if type.contains("text/html") || type.contains("application/json") {
            throw ResolveError("音源返回的不是音频")
        }
        var total: Int64 = 0
        if let range = http.value(forHTTPHeaderField: "Content-Range"),
           let tail = range.split(separator: "/").last, let n = Int64(tail) { total = n }
        else if http.expectedContentLength > 0 { total = http.expectedContentLength }
        for try await _ in bytes { break }
        if expected >= 90 && total > 0 && total < Int64(expected) * 5000 {
            throw ResolveError("该源只有试听片段")
        }
    }
    static func normalized(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }
    static func matchScore(_ want: Track, _ got: Track) -> Int {
        let wt = normalized(want.title), gt = normalized(got.title)
        guard !wt.isEmpty, !gt.isEmpty else { return -100 }
        var score = 0
        if wt == gt { score += 50 }
        else if gt.contains(wt) || wt.contains(gt) { score += 30 }
        else { return -100 }
        let wa = normalized(want.artist), ga = normalized(got.artist)
        if !wa.isEmpty && !ga.isEmpty {
            if wa == ga || ga.contains(wa) || wa.contains(ga) { score += 30 }
            else if want.artist.split(separator: "/").contains(where: { ga.contains(normalized(String($0))) && normalized(String($0)).count > 1 }) { score += 20 }
        }
        if want.duration > 0 && got.duration > 0 {
            let diff = abs(want.duration - got.duration)
            if diff <= 5 { score += 20 } else if diff <= 15 { score += 10 } else if diff > 45 { score -= 30 }
        }
        for bad in ["伴奏", "片段", "dj", "remix", "翻唱", "cover", "live", "现场", "ktv"] {
            if gt.contains(bad) && !wt.contains(bad) { score -= 25 }
        }
        return score
    }
    // 单源失败自动跨源匹配同名歌曲；allowTrial 时汽水试听作为最后兜底（仅播放）
    static func resolve(_ t: Track, _ high: Bool, allowTrial: Bool = false) async throws -> URL {
        var reasons: [String] = []
        do {
            let target = try await resolveOriginal(t, high)
            if t.source != 10 && t.source != 11 { try await probe(target, t.duration) }
            return target
        } catch {
            reasons.append("\(t.label)：\((error as? ResolveError)?.text ?? "取流失败")")
        }
        if t.source != 10 && t.source != 11 {
            let keyword = t.title + " " + (t.artist.split(separator: "/").first.map(String.init) ?? "")
            for src in [1, 2, 0, 3] where src != t.source {
                guard let found = try? await search(src, src == 2 ? t.title : keyword, high) else { continue }
                let candidates = found.map { ($0, matchScore(t, $0)) }
                    .filter { $0.1 >= 40 }.sorted { $0.1 > $1.1 }.prefix(4)
                for (candidate, _) in candidates {
                    do {
                        let target = try await resolveOriginal(candidate, high)
                        try await probe(target, t.duration > 0 ? t.duration : candidate.duration)
                        return target
                    } catch { continue }
                }
                if !candidates.isEmpty { reasons.append("\(Track.names[src])：匹配到但无法播放") }
            }
        }
        if allowTrial && t.source == 12 {
            // 最后兜底：播汽水 60 秒试听也比直接报错强
            if let target = try? await sodaTrialStream(t.sid) { return target }
        }
        throw ResolveError("各音源都播不了（" + reasons.joined(separator: "；") + "），可换一首或稍后再试")
    }
    static func sodaTrialStream(_ id: String) async throws -> URL {
        let data = try await sodaDetail(id)
        guard let modelText = data.obj("track_player").str("video_model").isEmpty ? nil : data.obj("track_player").str("video_model"),
              let model = try json(Data(modelText.utf8)) as? Object else { throw URLError(.badServerResponse) }
        let rawList = model["video_list"]
        let variants: [Object] = (rawList as? [Object]) ?? ((rawList as? Object)?.values.compactMap { $0 as? Object } ?? [])
        guard let v = variants.first(where: { $0.obj("video_meta").str("codec_type") == "aac" && $0.str("main_url").contains(".douyinvod.com/") }) else {
            throw URLError(.resourceUnavailable)
        }
        return try url(v.str("main_url"))
    }

    static func sodaPost(_ path: String, _ body: Object) async throws -> Object {
        var r = URLRequest(url: URL(string: "https://beta-luna.douyin.com" + path)!)
        r.httpMethod = "POST"
        r.setValue("Luna/19.1.0 Android", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4*1024*1024,
              let obj = try json(data) as? Object else { throw URLError(.badServerResponse) }
        return obj
    }
    static func sodaImage(_ value: Any?) -> String {
        if let text = value as? String { return text.hasPrefix("https://") ? text : "" }
        guard let obj = value as? Object else { return "" }
        let base = (obj["urls"] as? [String])?.first(where: { $0.hasPrefix("https://") }) ?? obj.str("url")
        guard base.hasPrefix("https://") else { return "" }
        let uri = obj.str("uri")
        var url = uri.isEmpty || base.contains(uri) ? base : base + (base.hasSuffix("/") ? "" : "/") + uri
        let template = obj.str("template_prefix")
        if !template.isEmpty && !url.contains("~") { url += "~" + template + "-resize:240:240.png" }
        return url
    }
    static func sodaTrack(_ t: Object) -> Track? {
        let id = t.str("id")
        guard !id.isEmpty, id.allSatisfy({ $0.isNumber }) else { return nil }
        let album = t.obj("album")
        let cover = sodaImage(album["url_cover"] ?? album["cover_url"])
        let artist = t.rows("artists").map { $0.str("name", "simple_display_name") }.filter { !$0.isEmpty }.joined(separator: " / ")
        return Track(source: 12, sid: id, title: clean(t.str("name").isEmpty ? "未知曲目" : t.str("name")),
                     artist: clean(artist.isEmpty ? "汽水音乐" : artist),
                     duration: (Int(t.str("duration", "duration_ms")) ?? 0) / 1000, cover: cover, format: "AAC")
    }
    static func sodaPlaylistTracks(_ id: String, count: Int = 30) async throws -> [Track] {
        let data = try await sodaPost("/luna/playlist/detail", ["playlist_id": id, "count": count])
        var seen = Set<String>()
        return data.rows("media_resources").compactMap { resource in
            let entity = resource.obj("entity")
            let track = entity.obj("track_wrapper").obj("track").isEmpty ? entity.obj("track") : entity.obj("track_wrapper").obj("track")
            guard let item = sodaTrack(track.isEmpty ? resource.obj("track") : track), seen.insert(item.id).inserted else { return nil }
            return item
        }
    }
    static func sodaRecommend(limit: Int = 40) async throws -> [Track] {
        let data = try await sodaPost("/luna/discover/mix", ["count": 8])
        var ids: [String] = []
        for block in data.rows("inner_block") {
            for resource in block.rows("resources") {
                let playlist = resource.obj("entity").obj("playlist").isEmpty ? resource.obj("playlist") : resource.obj("entity").obj("playlist")
                let id = playlist.str("id")
                if !id.isEmpty && !ids.contains(id) { ids.append(id) }
            }
        }
        guard !ids.isEmpty else { throw URLError(.badServerResponse) }
        var lists: [[Track]] = []
        for id in ids.prefix(limit > 40 ? 6 : 4) {
            if let tracks = try? await sodaPlaylistTracks(id, count: limit > 40 ? 40 : 30), !tracks.isEmpty { lists.append(tracks) }
        }
        guard !lists.isEmpty else { throw URLError(.badServerResponse) }
        var out: [Track] = [], seen = Set<String>()
        for i in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where list.indices.contains(i) && seen.insert(list[i].id).inserted { out.append(list[i]) }
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }
    static func kuwoChart(_ bangId: Int = 16) async throws -> [Track] {
        let data = try await get("https://m.kuwo.cn/newh5app/wapi/api/www/bang/bang/musicList?bangId=\(bangId)&pn=1&rn=40")
        let tracks = parse(1, data.obj("data").rows("musicList"), false)
        guard !tracks.isEmpty else { throw URLError(.badServerResponse) }
        return tracks
    }
    static func recommend() async throws -> [Track] {
        let sodaOn = UserDefaults.standard.object(forKey: "sodaOn") as? Bool ?? true
        var a: [Track] = [], b: [Track] = []
        await withTaskGroup(of: (Int, [Track]).self) { group in
            group.addTask { (0, (try? await kuwoChart()) ?? []) }
            if sodaOn { group.addTask { (1, (try? await sodaRecommend()) ?? []) } }
            for await (kind, tracks) in group {
                if kind == 0 { a = tracks } else { b = tracks }
            }
        }
        guard !a.isEmpty || !b.isEmpty else { throw URLError(.cannotConnectToHost) }
        var out: [Track] = [], seen = Set<String>()
        for i in 0..<max(a.count, b.count) {
            if b.indices.contains(i), seen.insert(b[i].id).inserted { out.append(b[i]) }
            if a.indices.contains(i), seen.insert(a[i].id).inserted { out.append(a[i]) }
        }
        return out
    }
    static func qqChart(_ topId: Int) async throws -> [Track] {
        let data = try await get("https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg?tpl=3&page=detail&topid=\(topId)&type=top&song_begin=0&song_num=70&format=json&platform=yqq.json&needNewCode=0")
        let tracks = parse(9, data.rows("songlist").map { $0.obj("data") }, false)
        guard !tracks.isEmpty else { throw URLError(.badServerResponse) }
        return tracks
    }
    static func neteasePlaylist(_ id: Int) async throws -> [Track] {
        let data = try await get(net + "playlist/detail?id=\(id)")
        let tracks = parse(0, data.obj("result").rows("tracks"), false)
        guard !tracks.isEmpty else { throw URLError(.badServerResponse) }
        return tracks
    }
    static func interleave(_ lists: [[Track]], limit: Int) -> [Track] {
        var out: [Track] = [], seen = Set<String>()
        for i in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where list.indices.contains(i) && seen.insert(list[i].id).inserted { out.append(list[i]) }
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }
    // 抖音热歌：QQ 抖音热歌榜（周更）+ 酷我短视频榜（日更），任一失败用另一个
    static func douyinHot() async throws -> [Track] {
        var lists: [[Track]] = []
        if let qq = try? await qqChart(60) { lists.append(qq) }
        if let kw = try? await kuwoChart(158) { lists.append(kw) }
        guard !lists.isEmpty else { throw URLError(.cannotConnectToHost) }
        return interleave(lists, limit: 70)
    }
    // 汽水热门：汽水（抖音同源）推荐歌单曲目
    static func sodaHot() async throws -> [Track] { try await sodaRecommend(limit: 70) }
    // 热歌榜：酷我热歌榜 + 网易云热歌榜
    static func hotChart() async throws -> [Track] {
        var lists: [[Track]] = []
        if let kw = try? await kuwoChart(16) { lists.append(kw) }
        if let ne = try? await neteasePlaylist(3778678) { lists.append(ne) }
        guard !lists.isEmpty else { throw URLError(.cannotConnectToHost) }
        return interleave(lists, limit: 70)
    }
    static func feed(_ category: Int) async throws -> [Track] {
        switch category {
        case 1: return try await douyinHot()
        case 2: return try await sodaHot()
        case 3: return try await hotChart()
        default: return try await recommend()
        }
    }
    static func sodaDetail(_ id: String) async throws -> Object {
        if SodaSession.loggedIn,
           let obj = try? await SodaSession.account("/luna/track", "aid=386088&track_id=\(id)&media_type=track&device_platform=web"),
           obj.obj("track").str("id") == id {
            return obj
        }
        return try await get("https://beta-luna.douyin.com/luna/h5/seo_track?track_id=\(id)&device_platform=web")
    }
    static func sodaStream(_ id: String, _ high: Bool) async throws -> URL {
        let data = try await sodaDetail(id)
        guard let modelText = data.obj("track_player").str("video_model").isEmpty ? nil : data.obj("track_player").str("video_model"),
              let model = try json(Data(modelText.utf8)) as? Object else { throw URLError(.badServerResponse) }
        let full = Int(data.obj("track").str("duration")) ?? Int(data.obj("seo_track").obj("track").str("duration")) ?? 0
        let available = (Double(model.str("video_duration")) ?? 0) * 1000
        if full > 0 && available + 2000 < Double(full) { throw ResolveError("汽水仅提供试听片段") }
        let rawList = model["video_list"]
        let variants: [Object] = (rawList as? [Object]) ?? ((rawList as? Object)?.values.compactMap { $0 as? Object } ?? [])
        let usable = variants.filter { v in
            let meta = v.obj("video_meta")
            return meta.str("codec_type") == "aac" && v.str("main_url").contains(".douyinvod.com/")
                && v.obj("encrypt_info").str("encrypt") != "1" && (v.obj("encrypt_info")["encrypt"] as? Bool) != true
        }.sorted { (Int($0.obj("video_meta").str("bitrate")) ?? 0) < (Int($1.obj("video_meta").str("bitrate")) ?? 0) }
        guard let selected = high ? usable.last : usable.first else { throw ResolveError("汽水无可用整曲流（可能为会员加密）") }
        return try url(selected.str("main_url"))
    }

    static func lyrics(_ t: Track) async throws -> String {
        let id = encoded(t.sid)
        switch t.source {
        case 0: return try await get(net+"song/lyric?id=\(id)&lv=1&kv=1&tv=-1").obj("lrc").str("lyric")
        case 1:
            let lines = try await get("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId="+id).obj("data").rows("lrclist")
            return lines.compactMap { row -> String? in
                guard let sec = Double(row.str("time")), sec >= 0,sec < 60000 else { return nil }
                return String(format:"[%02d:%05.2f]",locale:Locale(identifier:"en_US_POSIX"),Int(sec)/60,sec.truncatingRemainder(dividingBy:60))+row.str("line")
            }.joined(separator:"\n")
        case 2: return try await get(five+"newget"+fiveQuery(t)).obj("data").str("dynamicWords")
        case 9: return try await get("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(id)&format=json&nobase64=1&g_tk=5381").str("lyric")
        case 12:
            let content = try await sodaDetail(id).obj("lyric").str("content")
            return content.components(separatedBy: "\n").compactMap { raw -> String? in
                guard raw.hasPrefix("["), let close = raw.firstIndex(of: "]") else { return nil }
                let head = raw[raw.index(after: raw.startIndex)..<close].split(separator: ",")
                guard let start = Int(head.first ?? "") else { return nil }
                let text = String(raw[raw.index(after: close)...])
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                if text.isEmpty { return nil }
                return String(format: "[%02d:%05.2f]", start / 60000, Double(start % 60000) / 1000) + text
            }.joined(separator: "\n")
        case 11:
            if let u = Bundle.main.url(forResource:"tide",withExtension:"lrc") { return try String(contentsOf:u,encoding:.utf8) }
            return ""
        default: return ""
        }
    }
}
