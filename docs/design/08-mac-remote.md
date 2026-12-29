# 08 — Mac'ten Mac'e Remote (Hub / Controller)

Durum: taslak, 2026-11-05. Kullanıcı isteği: "Build makinesi güncellenecekken masasına gitmeye üşeniyorum." Bir Lumi kendini relay'de **hub** olarak paylaşır. Aynı ağ token'ını kullanan başka bir Lumi (**controller**) o ağdaki tüm hub'ları görür, şifreyle birine girer ve orada telefondaki gibi terminal açar, yazar, okur. Sonraki fazda bir Claude terminali de aynı hub'ları MCP araçlarıyla kullanır.

## Kullanıcı kararları (2026-11-05)

1. **Ağ token'ı.** Hub'lar ve controller'lar relay'e bir **ağ token'ıyla** bağlanır. Aynı token'la bağlanan controller o token'daki bütün hub'ları görür; başka token'daki hub'ları göremez. (İlk taslaktaki "token yok, relay'deki herkes her hub'ı görür" kararı kullanıcı tarafından geri alındı.)
2. **Hub'a şifreyle girilir.** Her hub kendi şifresini koyar; hub olarak paylaşmak şifre ister. Token hub'ları *görmeyi*, şifre hub'a *girmeyi* sağlar.
3. **Mobil sistem değişmez.** Telefonun token'lı `mac`/`phone` odaları, QR eşleştirmesi ve protokolü aynen kalır. Ağ token'ı telefon token'ından ayrıdır: aynı token'ı iki Mac `mac` rolüyle kullansaydı relay birini odadan atardı.
4. **Önce arayüz, sonra Claude/MCP.**
5. **Settings ▸ Remote kalır.** Hub'a ve hub'lara bağlanmaya dair şeyler soldaki Remote route'una taşınır.

## Terimler

- **Hub:** Kendini relay'de paylaşan Lumi (örn. build makinesi).
- **Controller:** Hub'lara bağlanan Lumi. Bir Lumi aynı anda hem hub hem controller olabilir.
- **Ağ (network):** Aynı ağ token'ını kullanan hub'lar ve controller'lar.
- **Directory:** Relay'in bir ağdaki canlı hub listesi.

## Ağ token'ı

- 32 bayt rastgele, base64url (telefon token'ıyla aynı üretici, `generateToken`). Relay en az 16 karakter ister.
- `remote.json`'a additive `networkToken` olarak yazılır (karar 9). Boşsa Remote route'u `Create Network` (yeni token üretir) ve `Join Network…` (token yapıştırılır) sunar. Doluysa `Copy Token` ve `Leave Network` görünür.
- Token'ı ağdaki her Mac'e bir kez yapıştırmak yeterlidir. Hub da controller da aynı token'ı kullanır.

## Relay (RelayServer)

Telefonun `Registry`/`Room` yapısına dokunulmaz. Yanına token başına ayrı bir `HubDirectory` eklenir.

**Roller (yeni `hello` biçimleri, `v: 1` aynı):**

| hello | Anlamı |
|---|---|
| `{role:"hub", network, hubId, hubKey, name}` | Hub kaydı. `hubId` kurulum başına kalıcı UUID'dir, `hubKey` kurulum başına kalıcı gizli anahtardır (Keychain). Relay `hubId`'yi ilk kayıtta `sha256(hubKey)`'e bağlar: farklı anahtarla aynı kimliği isteyen bağlantı reddedilir (hub çevrimdışıyken de). Böylece token'ı bilen biri listede gördüğü bir hub'ın yerine geçip controller şifrelerini toplayamaz. Aynı anahtarla gelen ikinci bağlantı ilkini ve onun controller'larını `4000 replaced` ile kapatır. Relay yeniden başlarsa bağlama sıfırlanır ve ilk gelen hub kimliği yeniden alır. |
| `{role:"controller", network, controllerId, name}` | Yalnız directory. Relay hello'ya hemen o ağın `hubs` listesiyle cevap verir ve her değişiklikte yeniden yayınlar. |
| `{role:"controller", network, controllerId, name, attach:{hubId, password}}` | Bir hub'a bağlanma soketi. Hub başına ayrı soket açılır, böylece frame'ler telefon protokolüyle birebir aynı kalır ve 1 MB `maxPayload` bütçesi hub başına ayrı işler. |

**`hubs` frame'i:** `{hubs:[{hubId, name, online, lastSeenAt, controllerCount}]}`, yalnız o ağın hub'ları. Çevrimdışı hub relay belleğinde 24 saat `online:false` ile durur (relay yeniden başlarsa liste hub'lar yeniden bağlandıkça dolar).

**Bağlanma el sıkışması.** Şifreyi relay değil hub doğrular:
1. Controller `attach` ile hello gönderir. Relay soketi bekletir ve hub'a `attach_request{requestId, connectionId, controllerId, controllerName, password}` iletir. Hub o ağda çevrimdışıysa relay `4004 hub_offline` ile kapatır.
2. Hub `attach_result{requestId, ok, error?}` döner. 10 sn içinde cevap gelmezse relay `4005 attach_timeout` ile kapatır.
3. `ok` ise relay controller'ı hub'un yayın kümesine ekler ve telefon `welcome`'ının aynısını gönderir: hub'un cache'lenmiş `sessions`, `projects`, `usage` verisi, `hub:{hubId, name}` ve controller'ın bağlantı kimliği `connectionId` (hub'ın gördüğü `from`). Red gelirse `4003 unauthorized` ile kapatır ve IP başına başarısızlık sayacını artırır (mevcut `MAX_FAILED_HELLOS` kalıbı).

**Yönlendirme.** Hub → controller frame'leri (`sessions`, `projects`, `scrollback`, `data`, `chat*`, `prompt`, `command_result`, `usage`) telefon odasındaki `fromMac` mantığıyla o hub'a bağlı tüm controller'lara yayınlanır ve cache'lenir. Controller → hub frame'leri (`subscribe`, `unsubscribe`, `input`, `prompt_respond`, `chat_send`, `command`) hub'a iletilir. Relay her frame'e additive bir **`from`** (controller soket kimliği) ekler, çünkü hub aboneliği abone başına sayar (aşağıda). Hub'ın frame'i `to` taşıyorsa yalnız o controller'a gider (örn. `command_result`). Kabulden önce gönderilen frame'ler düşer. Hub düşünce bağlı ve bekleyen controller'lar `4004 hub_offline` ile kapatılır; controller yeniden bağlanırken şifre yeniden doğrulanır.

Sınırlar: ağ başına 50 hub, hub başına 20 controller, ad 64 karakter. Çevrimdışı hub'lar ve boş ağlar sunucu heartbeat'indeki `sweep` ile temizlenir. Kod: `RelayServer/src/hubs.ts` (`HubBridge`); telefon odasıyla ortak `welcomePayload` ve `relayMacFrame` `bridge.ts`'te.

**Hub'dan relay'e yönetim:** `hub_update{name}` directory'yi günceller. `revoke_controllers{}` o hub'a bağlı bütün controller soketlerini `4003` ile kapatır; hub bunu şifre değişince ve `Disconnect All` ile gönderir. Relay bir controller soketi kapanınca hub'a `controller_left{from}` gönderir.

## Hub tarafı (Mac, LumiRemote)

- **Config (karar 9, additive):** `remote.json`'a `networkToken`, `hubEnabled` (varsayılan `false`), `hubId` (ilk açılışta üretilir) ve `hubName` (varsayılan bilgisayar adı) eklenir. `hubKey` gizli olduğu için Keychain'de durur. Mevcut `enabled` anahtarı telefon kanalının anahtarı olarak anlamını korur. `relayUrl` iki kanal için ortaktır.
- **Şifre:** Hiçbir zaman düz yazılmaz. PBKDF2-HMAC-SHA256 (rastgele 16 bayt salt) hash'i Keychain'de `com.lumi.remote-hub` altında durur. Şifresi olmayan Mac hub olarak paylaşılamaz (`Share This Mac` önce şifre ister). Karşılaştırma sabit zamanlıdır. Aynı `controllerId` için dakikada 5 yanlış denemeden sonra 1 dk kilit uygulanır (relay'in IP sınırına ek).
- **İkinci kanal:** `RemoteService` bugün tek bir `RelayConnecting` üzerinden yayın yapıyor. Hub kanalı ikinci bir `RelayConnection`'dır. Yayınlar her iki açık kanala gider (telefon + controller'lar), gelen frame'ler aynı `handleInbound`'a akar. `attach_request` yalnız hub kanalında işlenir. Komut yüzeyi (`RemoteCommandHandler`) aynıdır: controller'ın yapabildiği her şeyi telefon zaten yapabiliyor.
- **Abonelik sayımı:** Bugün `unsubscribe` terminal aboneliğini küresel olarak iptal ediyor; iki telefon aynı terminale bakarken birinin çıkması diğerininkini de kesiyor. Abonelik `(terminal, from)` çiftleriyle sayılır, son abone çıkınca iptal edilir. Telefon kanalında `from` yoksa tek bir "phone" abonesi sayılır (bugünkü davranış).
- **Yayın ve cevap:** Anlık görüntüler ve akış frame'leri açık her kanala gider (`RemoteService.broadcast`). `command_result` yalnız isteğin geldiği kanala, hub kanalında `to` ile yalnız isteyen controller'a gider (`reply`). Hub'a özgü kod `RemoteService+Hub.swift`'tedir; şifre katmanı `RemoteHubAuth.swift` (`HubPasswordHash`, `RemoteHubSecrets`, `HubAttemptLimiter`), izleyici sayımı `RemoteSubscribers.swift`'tedir. Keychain registry'den gelir (`ServiceRegistry.remoteKeychain`).
- **Görünürlük:** Hub, bağlı controller adlarını tutar (`attach_result ok` ile eklenir, `controller_left` ile düşer) ve Remote route'unda gösterir.

## Controller tarafı (Mac)

- **Wire tipleri:** Controller'ın çözümleyicisi (`RemoteControllerWire`) LumiRemote'ta, hub'ın frame'lerini üreten `RemoteProtocol`'ün yanında durur; iki taraf aynı modülde gidiş-dönüş testleriyle kilitlenir. (İlk taslaktaki "telefonun tiplerini `LumiWire`'a taşı" planı bırakıldı: mobil koda dokunmadan aynı güvenceyi verir.) UI'ın gördüğü değer tipleri LumiKit'tedir (`RemoteHubInfo`, `RemoteHubSnapshot`, `RemoteSessionInfo`, `RemoteProjectNode`, `RemoteHubLinkState`, `RemoteTerminalChunk`), servis sınırı `RemoteControllerServicing`'dir.
- **Servis (LumiRemote):** `RemoteControllerService` directory soketini tutar ve `hubs` yayınlar. Hub başına bir `RemoteHubLink` vardır: kendi relay soketi, anlık görüntü (`welcome`/`sessions`/`projects`), terminal aynaları (`subscribe` mode `terminal`, `scrollback`/`data`), sırayla giden kuyruk (tuş vuruşları karışmaz) ve `commandId` ile eşlenen, 20 sn zaman aşımlı komutlar. Relay kapanış kodları `RelayInbound.closed(code:reason:)` ile gelir: `4003` → `rejected` (yeniden denenmez, `wrong_password` ise hatırlanan şifre silinir); `4000/4004/4005` → `waitingForHub` (directory hub'ı yeniden çevrimiçi gösterince bellekteki şifreyle yeniden açılır). Ağ kopması `RelayConnection`'ın kendi yeniden bağlanmasıyla çözülür. Kimlik: `controllerId` = bu kurulumun `hubId`'si, ad = hub adı ya da bilgisayar adı.
- **Yeni terminal:** Claude için `start_session{kind:"chat", model?}` (karar 89: hub'da bir claude terminali açar ve kimliğini döner), shell için additive `kind:"shell"` (hub düz shell açar ve kimliğini döner; telefon göndermez).
- **Store (LumiState):** `RemoteControllerStore` (`@Observable`) hub listesini, bağlantı durumlarını, anlık görüntüleri, seçili terminali (`RemoteSessionRef`), Remote route'unun sayfasını (`RemotePage`) ve son hatayı tutar; hatayı toast olarak da gösterir. Hangi hub'ın ağacının açık olduğu store'da değil `LayoutStore`'dadır (karar 219). Seçili terminal hub'da kapanınca seçim düşer. Kaydedilen şifreler Keychain'de `com.lumi.remote-controller` / `<hubId>` altında durur ve isteğe bağlıdır (`Remember password`).
- **Composition:** `RemoteFeatureAssembly` iki servisi de kurar; `RemoteService`'in additive `RemoteEvent.configChanged` olayıyla controller'ı (`configure(relayUrl:networkToken:identity:)`) yeniden yapılandırır.
- **Kendi hub'ı listede görünmez** (`hubId` eşleşmesi).

## Arayüz

Controller arayüzü iki yerdedir (karar 219): hub'lar ve terminalleri **Projects panelinde**, açılan terminal ve ayarlar **Remote route'unda** (`ContentRouteID("remote")`). İlk tasarımdaki ikinci sidebar (`RemoteSidebar`, HUBS listesi) ve ağ token'ı (`Create Network` / `Join Network…`, karar 146'da kalktı) yoktur.

**Projects ▸ `Remote`** (`LumiUI/Sidebar/Remote`, `RemoteTerminalsSection`). `Other`'ın altında, sürükle-bırak sırasının ve ⌃1–9'un dışında; hub yokken hiç çizilmez. Başlıktaki `+` `Add Hub by Address…` formunu açar.

- **Ağaç:** `Hub → Proje → Checkout → Ajan` + hub'ın `Other` grubu. Yerel projelerle aynı sunum satırlarıyla çizilir (`LumiUI/Sidebar/Rows` — değer + closure + menü alır, kabuğu okumaz): proje satırı rengi ve ikonu, kök checkout ev ikonunu ve `rootTitle`'ı (`RemoteProjectNode.title(of:)`), ajan satırı durum + sağlayıcı ikonu, başlık ve göreli zamanı gösterir. Checkout `+` menüsü telefon karar 133'ün aynısıdır (Claude, model kısayolları, Bash); ajan sağ tıkında `Close Terminal`, proje / checkout / dizin sağ tıkında `Copy Path`. Birden çok hub aynı anda bağlı ve açık kalabilir.
- **Hub satırı** (`RemoteHubRow`, `RemoteHubHeader`): cihaz ikonu, ad (adresle eklenende `LAN` etiketi), tek durum dili (`RemoteHubStatus`: `connected` / `online` / `connecting…` / `waiting…` / `refused` / `offline`; denenmemiş LAN hub'ı `not connected`). Tık (`RemoteHubActivation`): bağlıysa ağacı açar / kapatır; değilse hatırlanan şifreyle bağlanır, yoksa şifre sorar; reddedildiyse formu açar; çevrimdışı relay hub'ında bir şey yapmaz. Şifre formu (`Remember password`, ret nedeni, LAN hub'ında adres + anahtar parmak izi) ve yeniden adlandırma satırın tek popover'ındadır, ağacı aşağı itmez; kullanıcının bu satırdan başlattığı deneme reddedilince form kendiliğinden açılır (karar 216'nın anahtar onayı böyle görünür). Sağ tık / hover'daki `⋯`: `Connect` / `Disconnect`, yalnız LAN hub'ında `Rename Hub` / `Remove Hub`.
- **Bağlı değilken:** anlık görüntü duruyorsa (store onu yalnız `.disconnected`'da siler) ağaç soluk ve etkileşimsiz görünür.
- **Seçim ve dikkat:** ajana tık oturumu seçer ve Remote route'unun `Terminal` sayfasına geçer (`ShellContext.openRemoteSession`); satır yalnız terminal gerçekten ekrandayken seçili görünür. Karar bekleyen ajan yerel dikkat diliyle (sarı başlık + kenar çubuğu) vurgulanır; hub'ın `waitingUnseen`'i vurgulanmaz (bu Mac'te "görüldü" kaydı yoktur).
- **Daraltma ve arama:** bölüm, hub, proje, ajan listesi ve `Other` daraltmaları `LayoutStore+RemoteSidebar`'dadır ve `ui-state.json`'a additive `sidebarRemoteCollapsed` / `collapsedRemoteHubs` / `collapsedRemoteProjects` / `collapsedRemoteAgentLists` olarak iner; proje ve liste anahtarları `<hubId>|<yol>` biçimindedir (`RemoteSidebarKey`). Panelin arama kutusu uzak ağacı da süzer (`RemoteTreeSearch`).
- **Hatalar:** uzak eylemin hatası toast olarak gösterilir (başlık hub adı) — Remote route'u ekranda olmayabilir.

**Remote route'u** (`RemoteRouteView`) tek bölmedir. Üstte ince bir şerit: `Terminal | This Mac | Mobile` sayfa anahtarı (`RemoteControllerStore.page`; route'tan çıkıp dönünce korunur) ve sağında sunucu directory'sinin durumu (`Server connecting…` / `Server offline` / `Server refused`; bağlıyken görünmez).

- **`Mobile`:** telefon eşleştirmesi (Settings ▸ Remote ile ortak `RemoteMobilePane`: Mobile anahtarı, sunucu adresi, durum, QR, token yenileme).
- **`This Mac`:** sunucu (`RemoteServerSection`: Server URL + Server Token, karar 146), **Other Macs** (hub'ların Projects panelinde durduğunu söyler + `Add Hub by Address…`) ve **This Mac** (`Share This Mac` anahtarı, hub adı, şifre `Set Password…` / `Change…` / `Remove`, bağlı controller'lar ve `Disconnect All`; yerel ağ paylaşımı `Allow Direct Connections`, karar 216).
- **`Terminal`:** seçili uzak terminal (`RemoteSessionPane`). Seçim yokken sıradaki adımı söyleyen boş durum (bağlı hub varsa "Projects panelinde Remote altından terminal seç", hub varsa "önce bir hub'a bağlan", hub yoksa sunucu / adresle ekleme yönlendirmesi + `Add Hub by Address…`). Claude terminali varsayılan olarak **chat** görünümünde, diğerleri **ham PTY aynasında** açılır (2026-11-09 kullanıcı kararı — 11-06'daki ham ayna varsayılanı geri alındı); Claude terminalinde başlıktaki `Chat | Terminal` anahtarı ham aynaya geçirir (karar 143 ek, aşağıda). Ayna hub'un `cols×rows` boyutundadır (scrollback frame'i otoriterdir; controller kanalına giden snapshot düz metin değil, hub emülatörünün renkleri, imleci ve modlarıyla VT durumudur — `TerminalStateSnapshot`, telefon düz snapshot'ta kalır); controller pencereyi ölçekleyerek sığdırır; yazan controller ise hub'ı kendi boyutuna getirir (**yazan kazanır**, aşağıda). **Birebirlik kuralları:** (1) aynanın emülatörü yalnız snapshot'ta, boşken hub ızgarasına getirilir — yerleşim/font değişimi emülatöre dokunmaz (SwiftTerm font/frame değişiminde ızgarayı frame'den hesaplayıp reflow + `softReset` yapar; font, view frame'i sıfırken değiştirilir, hücre ölçümü ayrı bir ölçüm view'ındadır); (2) hub'da controller akışı `subscribeScreenMirror`'dır (`RemoteMirrorFeed`): snapshot abonelik anında ve baytlar emülatöre girdikleri main-actor adımında üretilir, arada kayıp/tekrar olmaz; (3) hub emülatörü boyut değiştirince bayt iletimi durur, boyut 150 ms sabit kalınca yeni ızgarada tek snapshot gider (ayna hub'ın reflow'unu taklit etmez — asciinema'nın akış içi resize olayının snapshot'lı karşılığı); (4) snapshot sonrası ve her yerleşimde tam yeniden çizim (`updateFullScreen`). Telefonun düz akışı değişmez. Doğal düzenleme tuşları (⌥⌫ → ^W, ⌘⌫ → ^U) aynada da geçerlidir. **Görsel yapıştırma:** aynada ⌘V (ve Claude'un görsel tuşu ⌃V) yerel panoda metin yoksa ve görsel varsa — ekran görüntüsü ya da Finder'dan kopyalanan görsel dosyaları (en çok 5) — görseli `paste_image` komutuyla hub'a yollar: controller `RemoteImageEncoder` ile uzun kenarı 1568 px'e, boyutu relay sınırına (700 KB ham; PNG, sığmazsa JPEG) indirir; hub içeriği imzasından doğrular (PNG/JPEG, ≤ 750 KB), geçici `lumi-remote-images/` klasörüne yazar (24 saatten eskiler silinir) ve yolunu yerel sürükle-bırakla aynı biçimde terminale yazar — Claude Code yolu `[Image #N]` eki yapar. Hub'ın panosuna dokunulmaz; Claude'un `…/images/` önbelleğine yazılmaz (orayı Claude kendisi doldurur). **Yazan kazanır:** aynada klavyeyle yazılınca, aynanın kendi fontuyla sığdığı ızgara hub'ınkinden farklıysa `input` frame'ine additive `cols`/`rows` eklenir (yeni frame tipi yok — relay'in izin listesi değişmez; boş `data` yalnız ızgara isteğidir, pane boyutu değişince yazar 200 ms sonra yeniden ister). Hub ızgarayı baytlardan önce uygular (`setRemoteGrid`, kabul 20–1000 × 5–500): emülatör + PTY o ızgaraya geçer, hub kartı ızgarayı fontu ölçekleyerek (6–28 pt) ortada gösterir (`TerminalGridOverriding` → `TerminalGridFit`; font frame sıfırken değişir, ölçüm `TerminalCellProbe`'da), ayna yeni boyutta snapshot alır. Hub'da o terminale tuşa basılınca ya da yazar controller aynayı bırakınca/ayrılınca terminal yerel boyutuna ve kullanıcı fontuna döner (Settings'ten font değişirse saklanır). Başka biri yazınca snapshot farklı ızgarayla gelir, controller'ın yazarlığı düşer. Telefonun `input`'u ızgara taşımaz. Aynanın emülatörünün akıştaki sorgulara (DA, imleç konumu…) verdiği otomatik yanıtlar hub'a gönderilmez — onları hub'ın emülatörü zaten yanıtlar. **Hub'da Claude modları:** bu Mac hub olarak paylaşılırken `image-preview` modu (karar 142) kapalı tutulur — Claude'un terminale bastığı kitty görsel verisi controller'lara relay üzerinden giderdi. Mod karar 204'ten beri varsayılan kapalıdır; kayıtsız modun saklanan önceki durumu da kapalıdır. Önceki durum `config.json`'un additive `hubSuspendedClaudeMods` anahtarında saklanır, paylaşım kapanınca geri yüklenir (`ClaudeMods.applyingHubSharing`, `RemoteFeatureAssembly` remote config değişiminde ve açılışta eşitler); paylaşım sürerken elle açmak serbesttir. Mod değişikliği yalnız sonraki Claude oturumlarına uygulanır. **⌘T:** Remote route'unda seçili uzak terminalin checkout'unda yeni Claude terminali açar (serbest terminalde no-op). **⌘W:** Remote route'unda seçili uzak terminali hub'da kapatır; seçim yoksa no-op (yerel terminale düşmez). **Trafik:** ayna (`scrollback`/`data`) ve chat (`chat`/`chat_append`/`chat_status`/`prompt`) frame'leri relay'in hedefli `to`'suyla yalnız o terminali o modda izleyen controller'lara gider; seçili olmayan terminallerin durumu (çalışıyor / bitti / karar bekliyor) herkese `sessions` ile gider. `usage`/`repos` hub kanalına çıkmaz; telefona terminal akışı yalnız telefon izliyorsa gider. Klavye girişi `input` olarak gider. Başlıkta `hub / proje / ajan` ve bağlantı durumu gösterilir.

**Settings ▸ Remote** telefonla ilgili ayarları ve ortak relay adresini tutmaya devam eder (Remote route'unun `Mobile` sekmesiyle aynı görünüm). Ağ ve hub ayarları Remote route'unun `This Mac` sekmesindedir.

**Aynı Mac'te deneme.** `Scripts/make-app.sh --slot N [--open]` ayrı kimlikli bir test kopyası üretir: `dist/slot-N/Lumi N.app`, bundle id `com.lumi.app.slotN`, Info.plist `LSEnvironment` ile `LUMI_CONFIG_DIR=~/.lumi-slotN` (`LumiPaths.app(mode:)` okur; terminallere miras geçmez) ve numaralı ikon (`Scripts/badge-icon.swift`; slot 1–2 `Assets/icon-variants/` karakterleri, sonrakiler tonu kaydırılmış Lumi). Applications'a kurulmayan ve notarize edilmeyen düz dist build'i "dev" rozetli ikon alır. Bundle'lı build'de Dock ikonu artık runtime'da ezilmez (yalnız `swift run`'da atanır). Kopyalar Keychain'i paylaşır (hub şifresi, `hubKey`, hatırlanan şifreler) — test için zararsızdır.

## Claude / MCP (Faz 5)

Araçlar Lumi'nin Claude terminallerine açtığı araç sunucusunun bir grubudur (`RemoteMCPTools`, LumiKit) — sunucu, mod ve teslim karar 155'te `docs/design/10-lumi-mcp.md`'ye taşındı (eski ayrı `lumi-remote` sunucusu ve modu kalktı; sunucu Claude Code'da `plugin:lumi:lumi` adıyla görünür). Araçlar: `remote_list_hubs`, `remote_connect_hub(hub, password?)`, `remote_list_terminals(hub)`, `remote_read_terminal(hub, terminal_id, limit?)`, `remote_send_to_terminal(hub, terminal_id, text, submit?)`, `remote_wait_for_terminal(hub, terminal_id, timeout_seconds?)` (karar 221), `remote_start_terminal(hub, checkout_path, kind?, prompt?, model?)`, `remote_close_terminal(hub, terminal_id)`, `remote_press_key(hub, terminal_id, key)` (aynanın klavye yoluyla ham bayt), `remote_disconnect_hub(hub)`. Yürütücü `RemoteMCPToolbox` (LumiState) controller servisini kullanır: hub adla (büyük/küçük harf duyarsız) ya da kimlikle, terminal tam kimlikle ya da 6+ karakterlik tekil önekle çözülür; yeni terminal yalnız hub'ın bildirdiği checkout yollarında açılır. Onay kapısı Claude Code'un kendi araç izni sorusudur.

**Okuma:** Claude terminalinde hub'ın chat aboneliğinden gelen yapılandırılmış transcript (karar 88), yoksa ya da başka terminalde ekranın düz metni: `read_screen` komutu (hub `getBufferAsData`'nın son 256 KB'ını yalnız isteyene döner; emülatör gerekmez). Komutu bilmeyen hub'da scrollback snapshot'ına düşülür. Okuma tek seferliktir ve aynayı koparmaz: hub'da izleyici anahtarı **bağlantı + mod**'dur (`hub:<from>#terminal|chat`), `unsubscribe`'a additive `mode` eklendi (yoksa o bağlantının iki modu da bırakılır; telefon tek izleyici kalır). Açık ayna varken ekran okuması aboneliği bırakmaz.

**Yazma ve bekleme (karar 221).** Ajana metin `input` ile bracketed paste olarak, Enter 500 ms sonra boş metinli `send_text` ile gider (hub onu yalnız `\r` yazar ve hükmünü döner; tel değişmedi). Çalışan ya da karar bekleyen ajana yazılmaz; shell'e satır tek `send_text` ile gider. Bekleme hub'a istek göndermez, `sessions` yayınını okur; yalnız `awaitingDecision` kalkıkken ekranı okur, çünkü bayrak izin verilince değil izin verilen araç bitince düşer: ekranda diyalog yoksa ajan çalışıyor sayılır. `read_screen` metnindeki NUL (hiç yazılmamış hücre) controller'da boşluğa çevrilir.

## Fazlar

1. **Relay:** token başına `HubDirectory`, hub/controller hello'ları, `hubs` yayını, attach el sıkışması, yönlendirme + `from`, `hub_update` / `revoke_controllers` / `controller_left`, IP sınırı. Testler `RelayServer/test`'te. Railway deploy'u kullanıcı onayıyla yapılır.
2. **Hub:** `remote.json` anahtarları, Keychain şifre hash'i, ikinci kanal, attach doğrulama + kilit, abonelik sayımı.
3. **Controller çekirdeği:** wire tiplerinin `LumiWire`'a taşınması, `RemoteDirectoryClient` / `RemoteHubClient`, `RemoteControllerStore`.
4. **Arayüz:** Remote route'u (Network + This Mac + Hubs + ağaç + terminal aynası), Settings ▸ Remote'un sadeleşmesi, karar kaydı.
5. **Claude/MCP:** `remote_*` araçları (karar 155'ten beri `lumi` modunda).

Her faz sonunda `swift build`, `swift test`, `swift build -c release --product Lumi` (relay için `npm test`) koşulur, durum özetlenir ve sonraki faza geçmek için onay beklenir.

## Kapsam dışı (şimdilik)

Doğrudan LAN/Tailscale bağlantısı, controller başına ayrı token, hub'dan dosya aktarımı, uzak oturumun kart olarak controller'ın grid'ine girmesi, telefonun hub directory'sini kullanması.

## Claude chat görünümü (karar 143 ek)

Ham ayna hub'ın `cols×rows` ızgarasına bağlıdır; farklı boyuttaki pencerede yazı ya çok küçülür ya da büyür. Claude terminali için controller bunun yerine telefonun chat hattını kullanır (karar 88/104/105/130); hub tarafında yeni bir şey yoktur, yayınlar zaten iki kanala gider.

- **Tel.** Controller `subscribe{mode:"chat", afterId?}` gönderir; hub'da izleyici anahtarı `hub:<from>#chat`'tir, aynı bağlantının aynası ve tek seferlik okumaları ondan bağımsızdır. Gelenler `chat` (tam liste, `hasEarlier`), `chat_append` (kuyruk; `afterId`'liyse fark cevabı), `chat_status` (turn, araç, canlı metin) ve `prompt` (izin / soru kartı). Gidenler `chat_send` (hub metni PTY'ye yazar, 500 ms sonra ayrı Enter), `prompt_respond` (`optionId` ya da `selections`) ve Stop için `input` Esc. `RemoteHubLink` chat akışlarını aynalarla aynı kimlik kuralıyla tutar, yeniden bağlanınca tam liste ister; açık chat varken `read_terminal`'ın transcript okuması `unsubscribe` göndermez.
- **Durum (LumiState).** `RemoteChatSession` terminal başına bir tanedir (`RemoteControllerStore.chatSession`), terminaller arasında gidip gelince liste kalır ve yeniden açılışta yalnız eksikler istenir. Liste kuralları telefonunkiyle aynı kaynaktan gelir: telefonun saf chat mantığı (`ChatFold`, `TUIItems`, `TUIMarkdown`, `ChatMarkdown`, `ChatTranscript` — iyimser gönderim + canlı metin kapısı, `ChatStreamingGate`, `ChatCopy`, `PromptDraft`) `LumiMobileKit`'ten `LumiWire/ChatRendering`'e taşındı; `LumiMobileKit` onu `@_exported import LumiWire` ile görmeye devam eder. Çapasız `chat_append` düşer; Stop yalnız turn koşarken Esc gönderir ve hub 5 sn içinde boşa dönmezse yerelde kapanır.
- **Arayüz (LumiUI).** `RemoteChatView`: Claude Code TUI dili (`> prompt` bantlı, `● metin`, `● Araç(arg)` + `⎿` katlı çıktı, tıklayınca açılır), Mac'in terminal fontu, metin seçilebilir, dipteyken yeni çıktıyı izler (`Jump to bottom`), `Load earlier messages`, `Syncing…`; altta turn şeridi (`Working Ns`, araç, `Stop`), bekleyen kart (`RemoteChatPromptCard` — onay seçenekleri, tek/çoklu seçim, serbest metin, gruplu sorular) ve mesaj kutusu (`RemoteChatComposer` — sarılmış `NSTextView`; ↩ gönderir, ⇧↩ / ⌥↩ yeni satır, ⌘A tümünü seçer, Esc keser; taslak oturumdaki `composerDraft`'tadır ve yalnız kutu okur — terminal değişince kaybolmaz, tuş vuruşu listeyi çizdirmez). Görünüm seçimi terminal başına `RemoteControllerStore.viewModes`'tadır (oturumluk).
- **Sınırlar.** Chat'te Claude'un TUI menüleri (trust ekranı, `/model` picker, slash komut listeleri) görünmez — onlar için `Terminal`. Düşünce blokları transcript decoder'ında atıldığı için chat'te yoktur (telefonla aynı).


## Tam chat (karar 215, 2026-12-28)

`sessions[*].chat` (`RemoteChatDescriptor`, `version`) hub'ın tam chat'i sunduğunu söyler. Controller `command{action:"chat_rpc", sessionId, body}` gönderir; `body` JSON kodlu `RemoteChatRequest`'tir (`follow`, `watchHooks`, `unfollow`, `write`, `isAgentInForeground`, `submitKey`, `codexModels`, `codexSkills`, `sideQuestion`, `files`, `image`, `attach`, `fork`). Cevap `command_result{commandId, ok, data:{part, parts, body}}`; akışlarda `commandId` = `chat:<streamID>`. `body` parçaları birleşince zlib + JSON `RemoteChatReply` / `RemoteChatPush` olur. Ekran mevcut `subscribe{mode:terminal}` akışından görünmez bir aynada okunur. Biçim uyumsuz değişirse `RemoteChatDescriptor.currentVersion` artırılır; sürümü tutmayan hub sade chat'le (`RemoteChatView`) gösterilir. Claude'un transkriptini hub okur ve oturum kimliğiyle bulur (`TranscriptFile`, karar 220): claude terminalin klasöründen başka yerde koşuyor olabilir. Kimliği olan ama claude'u doğrudan açmamış terminalde claude elle başlatılmıştır; model / effort seçici orada da çizilir.

## Doğrudan bağlantı — yerel ağ (karar 216)

Controller, relay sunucusu olmadan hub'ın kendi TCP dinleyicisine bağlanır. Uygulama protokolü relay'dekiyle aynıdır (`hello{attach}` → `welcome`, sonra aynı frame'ler), bu yüzden `RemoteHubLink` ve `RemoteService` iki yolu ayırt etmez; ikisi de `RelayConnecting` dikişinin arkasındadır.

**Çerçeve:** 4 bayt büyük uçlu uzunluk + gövde. El sıkışma:

1. Controller → hub: `"lumi-direct-v1"` + geçici X25519 açık anahtarı (32).
2. Hub → controller: geçici X25519 (32) + kalıcı Ed25519 açık anahtarı (32) + imza (64). İmza `SHA256("lumi-direct-v1" + 1. mesaj + iki anahtar)` üzerindedir.
3. Oturum anahtarları: HKDF-SHA256 (tuz = aynı özet), yön başına ayrı. Sonraki her çerçeve ChaCha20-Poly1305 ile mühürlüdür; nonce artan sayaçtır.
4. Hub (şifreli): `identity{hubId, name}`. Controller anahtarı sabitlenenle karşılaştırır; uymuyorsa ya da henüz sabitlenmemişse şifreyi göndermeden kapatır.
5. Controller (şifreli): `hello{role:"controller", controllerId, name, attach:{password}}`. Hub `attach_request` → `attach_result` yolundan doğrular ve `welcome` döner. Ret, `close{code, reason}` zarfıyla söylenir (kodlar relay'inkiler).

**Kimlikler.** Hub bağlantı kimlikleri `direct-` ile başlar (`RemoteChannel.owning`). Controller'da hub kimliği yereldir (`lan-<uuid>`): Keychain'deki şifre ve `remote.json` kaydı buna bağlıdır, adres hub'ın kimliği değildir.

**Yaşam döngüsü.** `DirectHubConnection` tek denemedir; kopunca `4004` yayınlar ve zamanlamayı `RemoteControllerService+Direct` yapar. TCP keepalive uyuyan karşı tarafı ~25 sn'de fark eder; 32 MB okunmamış veri biriken bağlantı kesilir.

**Yer.** `LumiRemote/Direct/*`, `LumiKit/Models/DirectHubModels`, `LumiState/Remote/RemoteControllerStore+Direct`, `LumiUI/Remote/RemoteDirectSection` (hub tarafı), `LumiUI/Remote/RemoteAddHub` (adresle ekleme formu).
