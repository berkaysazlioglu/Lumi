# 10 — Lumi araç sunucusu (Claude terminalleri için MCP)

Karar 155. Lumi terminallerinde koşan Claude Code, Lumi'nin kendisini araçlarla sürer: projeler, terminaller, ayarlar, model kayıtları ve yerel Ollama (karar 182) ve Mac'ten Mac'e remote. Task araçları ve task ajanının ayrı sunucusu karar 198'de Tasks'la birlikte kalktı.

## Sunucular

Lumi'de tek loopback MCP sunucusu vardır: `LumiToolsServer` (bu doküman) — her Lumi Claude terminaline gömülü `lumi` modu + terminal ortamıyla verilir, araçları `LumiTools.specs`'tir. Yönlendirici `MCPRequestRouter` ve `LoopbackHTTPListener` `LumiServices/Loopback`'tedir (dinleyiciyi hook sunucusu da kullanır). Orchestrator'ın `LumiMCPServer`'ı karar 162, task ajanının `TaskAgentMCPServer`'ı (karar 137) karar 198 ile kalktı. Karar 143'ün `lumi-remote` sunucusu ve modu buna katıldı.

## Teslim

- Gömülü mod `lumi` (`BundledClaudeMods.lumi`, karar 142 mekanizması) yalnız `.claude-plugin/plugin.json` + `.mcp.json` taşır. `.mcp.json` adresi ve token'ı `${LUMI_MCP_URL:-…}` / `${LUMI_MCP_TOKEN:-…}` ile terminalin ortamından açar; değişken yoksa kapalı bir porta düşer.
- `LumiToolsFeatureAssembly` (`.config` fazı) sunucuyu terminaller resume edilmeden önce başlatır ve `setLaunchEnvironment(endpoint.environment, for: .claude)` ile yazar. Token her açılışta yeniden üretilir.
- **Lumi dışındaki claude'lar kendiliğinden bağlanamaz:** adres + token Lumi'nin açtığı Claude terminallerinin ortamındadır; `TerminalEnvironment` miras gelen değerleri siler. Uç diske yazılmaz (karar 179'un uç dosyası karar 181'de geri alındı).
- Claude Code'da sunucu `plugin:lumi:lumi` adıyla, araçlar `mcp__plugin_lumi_lumi__<ad>` olarak görünür. Mod Settings ▸ Agent ▸ Claude Mods'tan kapatılabilir.
- Eski `lumi-remote` klasörü (`BundledClaudeMods.retiredIDs`) kurulumda silinir — yalnız Lumi'nin yazdığı (`.lumi-bundled` işaretli) klasör.
- **Onay kapısı Claude Code'un kendi araç izni sorusudur.** Lumi ayrıca sormaz ve hiçbir aracı önceden izinli saymaz.

## Yapı

- Sözleşme `LumiKit/LumiTools/`: `LumiTools` (sunucu adı, birleşik liste, `LumiToolsEndpoint`, `LumiToolsServing`) ve alan başına `LumiProjectTools` / `LumiTerminalTools` / `LumiSettingsTools` / `LumiModelTools` / `LumiOllamaTools`; remote grubu `LumiKit/Remote/RemoteMCPTools`.
- Yürütme `LumiState/LumiTools/`: `LumiToolRouter` çağrıyı adına göre alanın toolbox'ına verir (`LumiProjectToolbox`, `LumiTerminalToolbox`, `LumiSettingsToolbox`, `LumiModelToolbox`, `LumiOllamaToolbox`, `RemoteMCPToolbox`). Toolbox'lar `@MainActor`'dır ve store'ların canlı durumunu okur/yazar; view'a ya da `ShellContext`'e dokunmaz.
- Yeni araç = spec listesine bir giriş + toolbox'ta bir dal. Yeni alan = bir spec enum'u + bir toolbox + `LumiTools.specs` ve `LumiToolsFeatureAssembly.makeRouter`'a birer satır. `LumiToolsFeatureAssemblyTests` listelenen her aracın yürütücüsü olduğunu kilitler.

## Araçlar

**Projeler** — `list_projects` (ağaç + `roots` + panelde olmayan `available` klasörler), `add_project(path)` (taranmayan klasör önce `repo` yolu olarak kaydedilir — ⌘O kuralı), `remove_project(path, close_terminals?)`, `add_project_root(path)`, `remove_project_root(path)`.

**Terminaller** — `list_terminals(query?, view?)` (Claude satırlarında `session_id`; `view` bir Custom View'ın üyelerini view sırasıyla döner ve Claude satırlarına `conversation: empty|started` ekler — karar 179), `read_terminal(terminal_id, limit?)` (Claude'da transkript, diğerlerinde ekran), `start_terminal(path, kind?, prompt?, model?, view?)` (`claude` / `codex` / `deepseek` / `shell`; proje dışı klasörde serbest terminal; `view` verilirse terminal o Custom View'ın sonuna eklenir — karar 180), `send_to_terminal(terminal_id, text, submit?)` (meşgul ya da karar bekleyen ajana hiçbir şey yazmaz, durumu söyleyen hata döner — karar 198'de prompt kuyruğu kalktı), `press_key(terminal_id, key)`, `close_terminal(terminal_id)`. Orchestrator'ın araçlarından farkı: her sağlayıcıyla çalışır, izleme listesine dokunmaz.

**Ayarlar** — `get_settings`, `update_settings(settings)`, `get_usage(refresh?)`.

**Model kayıtları** (karar 177'nin formsuz hâli, karar 182) — `list_models` (anahtar yerine `hasKey`), `add_model(preset?, name?, base_url?, model?, fast_model?, api_key?)` (`custom` / `ollama` / `deepseek` şablonu; verilen alan şablonu ezer), `remove_model(name)`. Kayıt `start_terminal(kind: "custom", custom_model:)` ile açılır.

**Yerel Ollama** (karar 178'in formsuz hâli, karar 182) — `ollama_status` (durum + kullanılan kurulum, kurulum ilerlemesi, indirilmiş modeller + kayıtları, RAM, süren/başarısız indirmeler, bellek, Qwen kataloğu), `ollama_install` (karar 184: kurulu uygulama ya da CLI varsa onu söyler; yoksa resmi Ollama.app'i doğrulayarak kurar, hemen döner), `ollama_start` (uygulama ya da CLI `ollama serve`), `ollama_download(model)` (hemen döner; bitince kayıt doğar), `ollama_cancel_download(model)`, `ollama_unload(model)`, `ollama_delete(model)` (kayıtları da siler).

**Remote** — karar 143'ün yedi `remote_*` aracı + `remote_add_hub(address, name?)` (karar 216), `remote_press_key(hub, terminal_id, key)`, `remote_disconnect_hub(hub)` ve `remote_wait_for_terminal(hub, terminal_id, timeout_seconds?)` (karar 221: ajanın turu bitene, karar isteyene ya da kapanana kadar bekler; varsayılan 300 sn, en çok 600 sn). `remote_send_to_terminal` meşgul ya da karar bekleyen ajana yazmaz (yerel araçla aynı kural).

## Kurallar

- **Yıkıcı araçlar açık izin ister.** `remove_project` açık terminali olan projeyi `close_terminals: true` olmadan kaldırmaz; arayüzdeki onay dialogunun karşılığı budur.
- **Ayarlar izin listesidir** (`LumiSetting.all`). Listede olmayan anahtar ne okunur ne yazılır. Dışarıda kalanlar: sırlar ve hesaplar; bu Mac'i dışarı açanlar (remote, hub, relay adresi); kod çalıştıranlar (hızlı komut script'i, `sessionTrigger`, `claudeMods`, `agentHooksEnabled`); iç defterler. `update_settings` önce TÜM değerleri doğrular — biri geçersizse hiçbir şey değişmez. `config.json` değişiklikleri tek `SettingsStore.apply`'da toplanır, yan etkiler arayüzden yapılan değişiklikle aynı yoldan tetiklenir.
- **Token'lar tek yönlüdür.** `add_model` anahtarı kaydın env dosyasına (0600) yazar; hiçbir araç bir token'ı, şifreyi ya da anahtarı geri döndürmez.
- **Ollama sorulunca başlamaz.** `ollama_status` ve diğer okumalar sunucuyu başlatmaz; başlatan yalnız `ollama_start` ve `ollama_download`'dır. `start_terminal` yerel Ollama kaydında da sunucuyu başlatmaz. Kurulum yalnız Ollama bulunamazsa yapılır; var olan kurulum (uygulama ya da CLI) her zaman tercih edilir (karar 184).
- **Arka plan işi araçtan uzun yaşar.** `ollama_download` ve `ollama_install` store'da süren işi başlatıp döner; ilerleme ve hata `ollama_status`'tadır (`OllamaStore.failedDownloads`, `installFailure`).
- **Uzun süren çağrı.** Claude Code yanıtı gelmeyen MCP çağrısını 60 sn'de, akış açık olsa da 300 sn sessizlikte keser (2.1.358 ile ölçüldü). Modun `.mcp.json`'ındaki `timeout` (660 sn) ikisini de uzatır ve en uzun bekleyişten (`RemoteMCPTools.maxWaitSeconds`) büyük kalmalıdır; `LumiToolsServerTests` kilitler.
- **Tek tuş kümesi** (`TerminalKey`): `esc`, `enter`, `1`–`3`, `up`, `down`, `tab`, `ctrl_c` — turn'ü kesmek ve izin/soru menüsünü cevaplamak için; yerelde ve hub'da aynıdır.

## Kapsam dışı

Workspace oluşturma/silme, hızlı komutlar, FileViewer / gezinme / toast, custom view yönetimi (oluşturma/üyelik; `list_terminals(view:)` yalnız okur), Agent History, Git/Plastic araçları; hesap ekleme/değiştirme; model kaydı düzenleme (sil + ekle), Ollama kurulum yerini seçme; hub paylaşımı ve relay ayarları; Lumi dışı MCP istemcilerine özel araçlar (uç dosyasıyla bağlanan istemci aynı araçları görür).

## Testler

`LumiToolsServerTests` (gerçek loopback, token, şemalar, mod `.mcp.json`'ı), `LumiToolsFeatureAssemblyTests`, `LumiProjectToolboxTests`, `LumiTerminalToolboxTests`, `LumiSettingsToolboxTests` (izin listesi kilidi dahil), `LumiModelToolboxTests`, `LumiOllamaToolboxTests`, `LumiTaskToolboxTests`, `RemoteMCPToolboxTests`, `ClaudeModServiceTests` (kaldırılan mod).
