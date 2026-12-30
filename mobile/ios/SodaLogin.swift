import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins

// 汽水音乐扫码登录：匿名设备注册 + 官方安全 SDK 网页取码/轮询，
// 登录 Cookie 只保存在本机 UserDefaults，仅用于本人账号的歌单与取流。
enum SodaSession {
    static var cookies: String {
        get { UserDefaults.standard.string(forKey: "sodaCookies") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "sodaCookies") }
    }
    static var name: String {
        get { UserDefaults.standard.string(forKey: "sodaName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "sodaName") }
    }
    static var loggedIn: Bool { cookies.contains("sessionid") }
    static func clear() { cookies = ""; name = "" }

    static func device() async throws -> (String, String) {
        let savedID = UserDefaults.standard.string(forKey: "sodaDeviceID") ?? ""
        let savedInstall = UserDefaults.standard.string(forKey: "sodaInstallID") ?? ""
        if !savedID.isEmpty && !savedInstall.isEmpty { return (savedID, savedInstall) }
        let header: Object = ["aid": 386088, "channel": "official", "os": "Windows", "os_version": "Windows 10: 10.0",
            "device_platform": "PC", "app_version": "3.7.0", "device_id": "", "install_id": "",
            "sdk_version": "1.0", "sdk_version_code": 1, "mc": "00:00:00:00:00:00", "package": "com.soda.music",
            "language": "zh-CN", "device_model": "no detected", "time_zone": "Asia/Shanghai", "tz_name": "Asia/Shanghai",
            "tz_offset": 0, "resolution": "no detected", "app_region": "cn", "app_language": "zh-CN",
            "display_name": "汽水音乐", "pc_uuid": UUID().uuidString.lowercased(), "pc_serial": ""]
        let body: Object = ["header": header, "gen_time": Int(Date().timeIntervalSince1970 * 1000), "magic_tag": "ss_app_log"]
        let query = "aid=386088&channel=official&os=Windows&os_version=Windows%2010%3A%2010.0&device_platform=PC&app_version=3.7.0"
        var r = URLRequest(url: URL(string: "https://api.qishui.com/service/2/desktop/device_register/?" + query)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("LunaPC/3.7.0(official)", forHTTPHeaderField: "User-Agent")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await API.session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try API.json(data) as? Object else { throw URLError(.badServerResponse) }
        let id = obj.str("device_id_str", "device_id"), install = obj.str("install_id_str", "install_id")
        guard !id.isEmpty && !install.isEmpty else { throw URLError(.badServerResponse) }
        UserDefaults.standard.set(id, forKey: "sodaDeviceID")
        UserDefaults.standard.set(install, forKey: "sodaInstallID")
        return (id, install)
    }

    static func account(_ path: String, _ query: String) async throws -> Object {
        var r = URLRequest(url: URL(string: "https://api.qishui.com" + path + "?" + query)!)
        r.setValue("LunaPC/3.0.0(290101097)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if !cookies.isEmpty { r.setValue(cookies, forHTTPHeaderField: "Cookie") }
        let (data, response) = try await API.session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try API.json(data) as? Object else { throw URLError(.badServerResponse) }
        return obj
    }

    static func profile() async throws -> String {
        let obj = try await account("/luna/pc/me", "aid=386088")
        let raw = obj["my_info"] as? Object ?? obj.obj("user")
        let nickname = raw.str("nickname", "public_name")
        guard !raw.str("id").isEmpty else { throw URLError(.userAuthenticationRequired) }
        return nickname.isEmpty ? "汽水音乐用户" : nickname
    }

    static func myPlaylists() async throws -> [(String, String, Int)] {
        let obj = try await account("/luna/pc/me/playlist", "aid=386088&version_code=30020100&count=50&cursor=")
        return obj.rows("playlists").compactMap { row in
            let id = row.str("id")
            guard !id.isEmpty else { return nil }
            let count = Int(row.str("count_tracks")) ?? (row.obj("resource_cnt").str("track_cnt").isEmpty ? 0 : Int(row.obj("resource_cnt").str("track_cnt")) ?? 0)
            return (id, row.str("title", "public_title").isEmpty ? "歌单" : row.str("title", "public_title"), count)
        }
    }

    static func playlistTracks(_ id: String) async throws -> [Track] {
        let obj = try await account("/luna/pc/playlist/detail", "aid=386088&playlist_id=\(id)&count=100&cursor=")
        return obj.rows("media_resources").compactMap { resource in
            let entity = resource.obj("entity")
            let track = entity.obj("track_wrapper").obj("track").isEmpty ? entity.obj("track") : entity.obj("track_wrapper").obj("track")
            return API.sodaTrack(track.isEmpty ? resource.obj("track") : track)
        }
    }
}

struct SodaLoginView: View {
    @ObservedObject var p: Player
    @State private var showingLogin = false
    @State private var status = ""
    @State private var playlists: [(String, String, Int)] = []
    @State private var tracks: [Track] = []
    @State private var title = ""

    var body: some View {
        List {
            if SodaSession.loggedIn {
                Section("汽水音乐账号") {
                    Label(SodaSession.name.isEmpty ? "已登录" : SodaSession.name, systemImage: "checkmark.circle.fill")
                    Button("退出登录", role: .destructive) {
                        SodaSession.clear(); playlists = []; tracks = []; status = "已退出"
                    }
                }
                Section("我的歌单") {
                    if playlists.isEmpty { Text(status.isEmpty ? "正在加载…" : status).foregroundColor(.secondary) }
                    ForEach(playlists, id: \.0) { item in
                        Button { loadTracks(item) } label: {
                            HStack { Text(item.1); Spacer(); Text("\(item.2) 首").foregroundColor(.secondary) }
                        }
                    }
                }
                if !tracks.isEmpty {
                    Section(title) {
                        ForEach(tracks.indices, id: \.self) { i in
                            Button { p.play(tracks, i); p.tab = 0 } label: {
                                HStack {
                                    Artwork(song: tracks[i])
                                    VStack(alignment: .leading) {
                                        Text(tracks[i].title).lineLimit(1)
                                        Text(tracks[i].artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Button { p.enqueue([tracks[i]]) } label: { Image(systemName: "arrow.down.to.line") }
                                }
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text("用汽水音乐 App 扫码登录本人账号，可读取自己的歌单；整曲播放以平台授权为准，会员内容不绕过。")
                        .font(.footnote).foregroundColor(.secondary)
                    Button("扫码登录汽水音乐") { showingLogin = true }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
                }
            }
        }
        .navigationTitle("汽水音乐")
        .task { if SodaSession.loggedIn { await loadPlaylists() } }
        .sheet(isPresented: $showingLogin) {
            SodaWebLogin { result in
                showingLogin = false
                switch result {
                case .success(let nickname):
                    status = "登录成功：\(nickname)"
                    Task { await loadPlaylists() }
                case .failure(let error):
                    status = error.localizedDescription
                }
            }
        }
    }
    private func loadPlaylists() async {
        do { playlists = try await SodaSession.myPlaylists(); status = playlists.isEmpty ? "账号里没有歌单" : "" }
        catch { status = "歌单加载失败，登录可能已过期，请退出后重新扫码" }
    }
    private func loadTracks(_ item: (String, String, Int)) {
        title = item.1
        Task {
            do { tracks = try await SodaSession.playlistTracks(item.0) }
            catch { status = "歌单歌曲加载失败" }
        }
    }
}

struct SodaWebLogin: View {
    var done: (Result<String, Error>) -> Void
    @State private var qrURL = ""
    @State private var status = "正在连接汽水官方登录组件…"
    @State private var device: (String, String)?

    var body: some View {
        VStack(spacing: 16) {
            Text("扫码登录汽水音乐").font(.headline)
            if let image = qrImage {
                Image(uiImage: image).interpolation(.none).resizable().frame(width: 240, height: 240)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 16))
            } else {
                ProgressView().frame(width: 240, height: 240)
            }
            Text(status).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button("取消") { done(.failure(URLError(.cancelled))) }
            if let device {
                SodaWebView(device: device) { type, value in
                    if type == "qr" { qrURL = value; status = "请用汽水音乐 App 扫码并确认" }
                    else if type == "status" { status = value }
                    else if type == "error" { done(.failure(NSError(domain: "Soda", code: 1, userInfo: [NSLocalizedDescriptionKey: value]))) }
                    else if type == "done" { finish(cookies: value) }
                }.frame(height: 1).opacity(0.01)
            }
        }.padding()
        .task {
            do { device = try await SodaSession.device() }
            catch { done(.failure(NSError(domain: "Soda", code: 2, userInfo: [NSLocalizedDescriptionKey: "汽水设备初始化失败，请检查网络后重试"]))) }
        }
    }
    private var qrImage: UIImage? {
        guard !qrURL.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(qrURL.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
    private func finish(cookies: String) {
        SodaSession.cookies = cookies
        Task {
            do {
                let nickname = try await SodaSession.profile()
                SodaSession.name = nickname
                done(.success(nickname))
            } catch {
                SodaSession.clear()
                done(.failure(NSError(domain: "Soda", code: 3, userInfo: [NSLocalizedDescriptionKey: "扫码已确认但账号验证失败，请重新登录"])))
            }
        }
    }
}

struct SodaWebView: UIViewRepresentable {
    var device: (String, String)
    var event: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(event: event) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "soda")
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36"
        context.coordinator.web = web
        web.loadHTMLString(Self.html(device), baseURL: URL(string: "https://api.qishui.com/passport/"))
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var event: (String, String) -> Void
        weak var web: WKWebView?
        init(event: @escaping (String, String) -> Void) { self.event = event }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            let value = body["value"] as? String ?? ""
            if type == "done" {
                web?.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                    let jar = cookies.filter { $0.domain.contains("qishui.com") }
                        .map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                    DispatchQueue.main.async { self?.event("done", jar) }
                }
            } else {
                DispatchQueue.main.async { self.event(type, value) }
            }
        }
    }

    static func html(_ device: (String, String)) -> String {
        let script = #"""
        const post=(type,value)=>window.webkit.messageHandlers.soda.postMessage({type,value:String(value||'')});
        const delay=ms=>new Promise(r=>setTimeout(r,ms));
        const trace=Array.from(crypto.getRandomValues(new Uint8Array(4)),v=>v.toString(16).padStart(2,'0')).join('');
        const portrait=crypto.randomUUID()+'.login';
        document.cookie='biz_trace_id='+trace+';path=/;Secure;SameSite=Lax';
        let sourceInfo='';
        const cookie=n=>document.cookie.split(';').map(v=>v.trim()).find(v=>v.startsWith(n+'='))?.slice(n.length+1)||'';
        async function request(path,fields,body,json){
          const url=new URL(path,'https://api.qishui.com');
          if(fields)for(const[k,v]of Object.entries(fields))url.searchParams.set(k,v);
          const headers={Accept:'application/json, text/javascript'};
          if(path.startsWith('/passport/')){
            url.searchParams.set('p_zt',window.$SECURE_VERSION||'0');
            url.searchParams.set('p_bd',window._sdkGlueVersionMap?.bdmsVersion||'0');
            url.searchParams.set('request_host',encodeURIComponent(location.origin));
            url.searchParams.set('account_sdk_source_info',sourceInfo);
            headers['x-tt-passport-csrf-token']=cookie('passport_csrf_token')||cookie('passport_csrf_token_default');
            headers['x-tt-passport-verify-portrait']=portrait;
            headers['x-tt-passport-trace-id']=trace;
          }
          if(body!=null)headers['Content-Type']=json?'application/json':'application/x-www-form-urlencoded';
          const c=new AbortController();const t=setTimeout(()=>c.abort(),15000);
          try{
            const r=await fetch(url.href,{method:body==null?'GET':'POST',credentials:'include',redirect:'error',headers,body,signal:c.signal});
            if(!r.ok)throw new Error('汽水登录接口暂时不可用（HTTP '+r.status+'）');
            return JSON.parse(await r.text());
          }finally{clearTimeout(t)}
        }
        function checked(v,stage){
          const code=[v?.data?.error_code,v?.error_code,v?.status_code].map(Number).find(x=>Number.isFinite(x)&&x!==0);
          if(code||v?.message!=='success')throw new Error('汽水'+stage+'失败（错误码：'+(code||'未提供')+'）'+(code===2046?'，请先在汽水 App 完成安全验证后重试':''));
          return v.data;
        }
        async function loadSDK(){
          await new Promise((resolve,reject)=>{
            const s=document.createElement('script');s.charset='utf-8';
            s.src='https://lf-headquarters-speed.yhgfb-cn-static.com/obj/rc-client-security/web/glue/1.0.0.36/sdk-glue.js';
            const t=setTimeout(()=>reject(new Error('汽水官方登录组件加载超时')),20000);
            s.onload=()=>{clearTimeout(t);resolve()};s.onerror=()=>{clearTimeout(t);reject(new Error('汽水官方登录组件无法加载'))};
            document.head.appendChild(s);
          });
          window._SdkGlueInit({self:{aid:386088,pageId:24554},bdms:{aid:386088,paths:['/passport']}});
          const deadline=Date.now()+20000;
          while(typeof window.bdms?.init!=='function'||window._SdkGlueLoadingMap?.bdms){
            if(Date.now()>deadline)throw new Error('汽水官方登录组件初始化超时');
            await delay(100);
          }
          const info={hardwareConcurrency:navigator.hardwareConcurrency,webdriver:navigator.webdriver===true,plugins:navigator.plugins?.length,innerHeight,innerWidth,outerHeight,outerWidth,notificationPermission:window.Notification?.permission||'none',request_host:location.host,request_pathname:location.pathname,browser:{t:String(Date.now()).split('').reverse().join('')}};
          sourceInfo=Array.from(new TextEncoder().encode(JSON.stringify(info)),v=>(v^5).toString(16)).join('');
          const options={aid:386088,service:'api.qishui.com',host:'https://api.qishui.com',unionHost:'',union:false,needFid:false,fid:'',migrate_priority:0};
          const state=await request('/ttwid/check/',null,JSON.stringify(options),true);
          if(Number(state.status_code)>1001){
            const reg=await request('/ttwid/register/',null,JSON.stringify({...options,migrate_info:state.migrate_info}),true);
            if(Number(reg.status_code)!==0)throw new Error('汽水浏览器会话注册失败');
          }
        }
        async function login(){
          await loadSDK();
          const common={aid:'386088',passport_jssdk_version:'2.4.13',passport_jssdk_type:'normal',is_from_ttaccountsdk:'1',account_sdk_source:'web',language:'zh',is_new_login:'1',is_from_iesaccountsaas:'1',device_platform:'PC',version_code:'3.7.0',device_id:'__DID__',did:'__DID__',install_id:'__IID__',iid:'__IID__',biz_trace_id:trace,p_js_v:'2.4.13',p_js_t:'pro',p_ver:'1.0.29'};
          const extra={next:'https://api.qishui.com',need_logo:'false',need_short_url:'false',is_new_login:'1'};
          const data=checked(await request('/passport/web/get_qrcode/',{...common,...extra}),'取码');
          const original=new URL(data.qrcode_index_url);
          const token=original.searchParams.get('token');
          if(original.origin!=='https://bff-pc.qishui.com'||!token||typeof data.token!=='string')throw new Error('汽水返回的二维码无效');
          const scan=new URL('https://bff-pc.qishui.com/light/invoke/scan_login');
          scan.search=String(new URLSearchParams({token,os:'Windows',computer_name:'MusicDock iOS'})).replace(/\+/g,'%20');
          post('qr',scan.href);
          const body=String(new URLSearchParams({...extra,is_frontier:'true',token:data.token}));
          const deadline=Date.now()+210000;
          while(Date.now()<deadline){
            await delay(2000);
            const result=checked(await request('/passport/web/check_qrconnect/',common,body),'扫码确认');
            const state=String(result?.status);
            if(state==='confirmed'||state==='3'){post('status','登录已确认，正在读取账号…');post('done','');return}
            if(state==='scanned'||state==='2')post('status','已扫码，请在汽水音乐 App 确认');
            else if(state!=='new'&&state!=='1')throw new Error('汽水二维码已失效，请重新登录');
          }
          throw new Error('汽水二维码已过期，请重新登录');
        }
        login().catch(e=>post('error',/^汽水/.test(e.message)?e.message:'汽水登录连接中断，请检查网络后重试'));
        """#
        let filled = script.replacingOccurrences(of: "__DID__", with: device.0)
            .replacingOccurrences(of: "__IID__", with: device.1)
        return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body><script>" + filled + "</script></body></html>"
    }
}
