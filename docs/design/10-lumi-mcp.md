# 10 — Lumi araç sunucusu (Claude terminalleri için MCP)

Karar 155. Lumi terminallerinde koşan Claude Code, Lumi'nin kendisini araçlarla sürer: projeler, terminaller, ayarlar, task'ler ve Mac'ten Mac'e remote.

## Sunucular

Lumi'de üç loopback MCP sunucusu vardır; üçü de aynı yönlendiriciyi (`MCPRequestRouter`) ve `LoopbackHTTPListener`'ı kullanır, her biri kendi token'ıyla ayrı bir sürece verilir.

| Sunucu | Kime | Araçlar | Teslim |
|---|---|---|---|
| `LumiToolsServer` (bu doküman) | Her Lumi Claude terminali | `LumiTools.specs` | Gömülü `lumi` modu + terminal ortamı |
| `TaskAgentMCPServer` (karar 137) | Yalnız task'e bağlı terminal | `get_task`, `submit_for_review` | Terminal başına token'lı `--mcp-config` |

Birleştirilmezler: task ajanının token'ı tek bir task'e bağlıdır. (Orchestrator'ın `LumiMCPServer`'ı karar 162 ile kalktı; ortak yönlendirici `MCPRequestRouter` `LumiServices/Loopback`'tedir.) Claude terminallerinin gördüğü sunucu ise TEKTİR — karar 143'ün `lumi-remote` sunucusu ve modu buna katıldı.

## Teslim

- Gömülü mod `lumi` (`BundledClaudeMods.lumi`, karar 142 mekanizması) yalnız `.claude-plugin/plugin.json` + `.mcp.json` taşır. `.mcp.json` adresi ve token'ı `${LUMI_MCP_URL:-…}` / `${LUMI_MCP_TOKEN:-…}` ile terminalin ortamından açar; değişken yoksa kapalı bir porta düşer.
- `LumiToolsFeatureAssembly` (`.config` fazı) sunucuyu terminaller resume edilmeden önce başlatır ve `setLaunchEnvironment(endpoint.environment, for: .claude)` ile yazar. Token her açılışta yeniden üretilir.
- **Uç dosyası (karar 179):** aynı uç `~/.lumi/mcp-endpoint.json`'a da yazılır (`LumiToolsEndpointFile`; `url`, `token`, `port`, `pid`). Dosya `0600` doğar, Lumi kapanırken silinir; `pid` çökme sonrası bayat dosyayı ayırt eder. Kullanıcının kendi yerel ajanları (Forge Automation dağıtıcısı) bağlantıyı buradan bulur.
- **Lumi dışındaki claude'lar kendiliğinden bağlanamaz:** adres + token Lumi'nin açtığı Claude terminallerinin ortamındadır; `TerminalEnvironment` miras gelen değerleri siler. Uç dosyasını okuyabilen (aynı kullanıcının) yerel bir süreç ise bilerek bağlanabilir — karar 179'un kabul ettiği sınır budur.
- Claude Code'da sunucu `plugin:lumi:lumi` adıyla, araçlar `mcp__plugin_lumi_lumi__<ad>` olarak görünür. Mod Settings ▸ Agent ▸ Claude Mods'tan kapatılabilir.
- Eski `lumi-remote` klasörü (`BundledClaudeMods.retiredIDs`) kurulumda silinir — yalnız Lumi'nin yazdığı (`.lumi-bundled` işaretli) klasör.
- **Onay kapısı Claude Code'un kendi araç izni sorusudur.** Lumi ayrıca sormaz ve hiçbir aracı önceden izinli saymaz.

## Yapı

- Sözleşme `LumiKit/LumiTools/`: `LumiTools` (sunucu adı, birleşik liste, `LumiToolsEndpoint`, `LumiToolsServing`) ve alan başına `LumiProjectTools` / `LumiTerminalTools` / `LumiSettingsTools` / `LumiTaskTools`; remote grubu `LumiKit/Remote/RemoteMCPTools`.
- Yürütme `LumiState/LumiTools/`: `LumiToolRouter` çağrıyı adına göre alanın toolbox'ına verir (`LumiProjectToolbox`, `LumiTerminalToolbox`, `LumiSettingsToolbox`, `LumiTaskToolbox`, `RemoteMCPToolbox`). Toolbox'lar `@MainActor`'dır ve store'ların canlı durumunu okur/yazar; view'a ya da `ShellContext`'e dokunmaz.
- Yeni araç = spec listesine bir giriş + toolbox'ta bir dal. Yeni alan = bir spec enum'u + bir toolbox + `LumiTools.specs` ve `LumiToolsFeatureAssembly.makeRouter`'a birer satır. `LumiToolsFeatureAssemblyTests` listelenen her aracın yürütücüsü olduğunu kilitler.

## Araçlar

**Projeler** — `list_projects` (ağaç + `roots` + panelde olmayan `available` klasörler), `add_project(path)` (taranmayan klasör önce `repo` yolu olarak kaydedilir — ⌘O kuralı), `remove_project(path, close_terminals?)`, `add_project_root(path)`, `remove_project_root(path)`.

**Terminaller** — `list_terminals(query?, view?)` (Claude satırlarında `session_id`; `view` bir Custom View'ın üyelerini view sırasıyla döner ve Claude satırlarına `conversation: empty|started` ekler — karar 179), `read_terminal(terminal_id, limit?)` (Claude'da transkript, diğerlerinde ekran), `start_terminal(path, kind?, prompt?, model?, view?)` (`claude` / `codex` / `deepseek` / `shell`; proje dışı klasörde serbest terminal; `view` verilirse terminal o Custom View'ın sonuna eklenir — karar 180), `send_to_terminal(terminal_id, text, submit?)` (meşgul ajana prompt kuyruğundan), `press_key(terminal_id, key)`, `close_terminal(terminal_id)`. Orchestrator'ın araçlarından farkı: her sağlayıcıyla çalışır, izleme listesine dokunmaz.

**Ayarlar** — `get_settings`, `update_settings(settings)`, `get_usage(refresh?)`.

**Task'ler** — `list_task_sources`, `add_task_source(url, token, name?)`, `remove_task_source(source)`, `list_tasks(source?, status?, query?, assignee?, limit?)` (atananlardan herhangi biri eşleşir), `get_task_details`, `update_task` (`assignees` bütün listeyi yazar, `add_assignees` / `remove_assignees` yerinde değiştirir — karar 157), `create_task` (`assignees?`), `start_task_agent`. Satırlarda `assignees` ad listesidir.

**Remote** — karar 143'ün yedi `remote_*` aracı + `remote_press_key(hub, terminal_id, key)` ve `remote_disconnect_hub(hub)`.

## Kurallar

- **Yıkıcı araçlar açık izin ister.** `remove_project` açık terminali olan projeyi `close_terminals: true` olmadan kaldırmaz; arayüzdeki onay dialogunun karşılığı budur.
- **Ayarlar izin listesidir** (`LumiSetting.all`). Listede olmayan anahtar ne okunur ne yazılır. Dışarıda kalanlar: sırlar ve hesaplar; bu Mac'i dışarı açanlar (remote, hub, relay adresi); kod çalıştıranlar (hızlı komut script'i, `sessionTrigger`, `claudeMods`, `agentHooksEnabled`); iç defterler. `update_settings` önce TÜM değerleri doğrular — biri geçersizse hiçbir şey değişmez. `config.json` değişiklikleri tek `SettingsStore.apply`'da toplanır, yan etkiler arayüzden yapılan değişiklikle aynı yoldan tetiklenir.
- **Token'lar tek yönlüdür.** `add_task_source` token'ı Keychain'e yazar; hiçbir araç bir token'ı, şifreyi ya da anahtarı geri döndürmez.
- **Task kaynağı doğrulanmadan kaydedilmez.** `TasksStore.connectSource` sheet'in Verify → Connect adımlarının formsuz hâlidir (Verify sunucuda geçici bir task oluşturup siler); başarısızlıkta ajana Verify raporu döner.
- **Task yazımları beklemez.** `update_task` birleşik `PATCH`'i 2 sn'lik gecikmeyi beklemeden gönderir ve sunucu reddederse bunu söyler. `list_tasks` her çağrıda tazeler (tazeleme döngüsü yalnız Tasks ekranı açıkken koşar).
- **`start_task_agent` telefonun Start'ıyla aynı köprüden geçer** (`RemoteTasksBridge` `task_start`): proje eşleşmesi, checkout seçimi ve prompt şablonu tek yerde durur.
- **Tek tuş kümesi** (`TerminalKey`): `esc`, `enter`, `1`–`3`, `up`, `down`, `tab`, `ctrl_c` — turn'ü kesmek ve izin/soru menüsünü cevaplamak için; yerelde ve hub'da aynıdır.

## Kapsam dışı

Workspace oluşturma/silme, hızlı komutlar, FileViewer / gezinme / toast, custom view yönetimi (oluşturma/üyelik; `list_terminals(view:)` yalnız okur), Agent History, Prompts kütüphanesi, Git/Plastic araçları; hesap ekleme/değiştirme; hub paylaşımı ve relay ayarları; Lumi dışı MCP istemcilerine özel araçlar (uç dosyasıyla bağlanan istemci aynı araçları görür).

## Testler

`LumiToolsServerTests` (gerçek loopback, token, şemalar, mod `.mcp.json`'ı), `LumiToolsFeatureAssemblyTests` (uç dosyası 0600 + kapanışta silinir), `LumiProjectToolboxTests`, `LumiTerminalToolboxTests`, `LumiSettingsToolboxTests` (izin listesi kilidi dahil), `LumiTaskToolboxTests`, `RemoteMCPToolboxTests`, `ClaudeModServiceTests` (kaldırılan mod).
