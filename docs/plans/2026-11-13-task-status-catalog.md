# Tasks: kaynağın durum kataloğu ve sekiz durum türü (plan)

Durum: **uygulandı** (2026-11-13) — beş faz da; karar 155 (karar 137'nin "sabit dört durum" maddesinin yerine). Protokol `docs/design/06-tasks-protocol.md` §1 ve §3a'da.

## Neden

Board bugün yalnız `todo / in_progress / in_review / done` gösterir (karar 137, kullanıcı kararı 1). Gerçek kaynakların akışı daha zengin: 7 durumlu bir kanban (`new · in_progress · implemented · tested · done · wontfix · archived`) Lumi'ye bağlanırken durumlarını dörde katlamak zorunda kaldı. `implemented` ile `tested`, `done` ile `wontfix` Lumi'de ayırt edilemiyor, `archived` hiç görünmüyor, Lumi'den `tested`/`wontfix` yazılamıyor.

Değerlendirilen iki yol:
- **A — Lumi'de 7–8 sabit durum, kaynak alt kümeyi seçer.** Dar ve güvenli, ama kolon adları Lumi'nin olur ve küme bir gün yine yetmez.
- **B — tamamen dinamik kolonlar.** Kaynağın akışını birebir gösterir, ama Lumi "bitti", "Start nereye taşır", "teslim nereye taşır" sorularının cevabını kaybeder.

**Seçilen (kullanıcı kararı):** B'nin esnekliği + A'nın anlamı. Kaynak kendi durumlarını (id, ad, sıra) yayınlar; her durum Lumi'nin **sabit sekiz türünden** birine bağlanır. Lumi'nin bütün davranışı türe bakar, görüntü kaynağın adını ve sırasını kullanır. Tür kümesi en az 7 durumlu gerçek akışı birebir karşılayacak büyüklüktedir (kullanıcı kararı: beş tür yetmez).

**Kural:** Lumi kodunda, testlerinde, demo verisinde ve protokol metninde belirli bir kaynağın adı geçmez; örnekler genel isimlerle yazılır.

## Sekiz tür

| `kind` | Grup | Lumi davranışı | Varsayılan ikon / renk |
|---|---|---|---|
| `backlog` | açık | Start yapılabilir | `circle.dashed` / `textTertiary` |
| `todo` | açık | Start yapılabilir; yeni task'in varsayılanı; geçersiz durumlu task'in kolonu | `circle` / `textSecondary` |
| `in_progress` | açık | Start buraya taşır; Start yapılabilir (ajan yeniden başlatma) | `circle.lefthalf.filled` / `warning` |
| `in_review` | açık | `submit_for_review` buraya taşır; Start gizli | `eye.circle` / `accentPrimary` |
| `qa` | açık | test aşaması; Start gizli | `checkmark.seal` / `ice` |
| `done` | kapalı | kolon başına son 20, telefonda önce bunlar kırpılır | `checkmark.circle.fill` / `success` |
| `canceled` | kapalı | `done` ile aynı kurallar | `xmark.circle` / `textTertiary` |
| `archived` | kapalı | `done` kuralları + kolon varsayılan daraltılmış, en sonda | `archivebox` / `textTertiary` |

- **Açık gruptaki** sıralama bugünkü gibidir (dikkat → öncelik → güncellenme); **kapalı gruptaki** yalnız güncellenme.
- "Bitti mi?" sorusu (`isClosed`) her yerde türden cevaplanır; `== .done` karşılaştırması kodda kalmaz.
- Renkler Theme token'ıdır (LumiUI'da literal yok kuralı); `qa` mevcut `Theme.ice`'ı kullanır, yeni token gerekmedi.

## Protokol (v1 içinde, additive)

**Discovery** isteğe bağlı `statuses` alanı kazanır:

```json
"statuses": [
  { "id": "new",         "name": "New",         "kind": "todo" },
  { "id": "doing",       "name": "Doing",       "kind": "in_progress" },
  { "id": "code_review", "name": "Code Review", "kind": "in_review" },
  { "id": "verified",    "name": "Verified",    "kind": "qa" },
  { "id": "shipped",     "name": "Shipped",     "kind": "done", "color": "teal" },
  { "id": "wont_do",     "name": "Won't Do",    "kind": "canceled" },
  { "id": "archived",    "name": "Archived",    "kind": "archived" }
]
```

- Sıra = kolon sırası. `id` kaynağın tel değeridir (task'in `status`'u, PATCH/POST'un `status`'u, liste filtresi `?status=`). `name` kolon başlığıdır. `color` isteğe bağlıdır ve yalnız Lumi paletinden bir addır (`blue/teal/pink/orange/lime/purple/red/gray`); yoksa türün rengi.
- Aynı türde birden çok durum olabilir (iki review aşaması). Start / teslim o türün **ilk** durumunu seçer.
- **Doğrulama (hoşgörülü):** bilinmeyen `kind`'lı, boş/tekrarlanan `id`'li kayıt atılır ve Verify'da uyarı olur; geriye hiç açık türde durum kalmazsa katalog yok sayılır ve legacy katalog kullanılır (Verify hata verir).
- **Eski Lumi'lerle uyum (istek başlığı):** katalogu anlayan Lumi her istekte `Lumi-Tasks-Statuses: catalog` başlığını gönderir. Başlığı görmeyen sunucu eski davranışı (legacy dört değer, katlama) sürdürebilir; böylece kaynak kataloğa geçince eski sürümdeki ekip arkadaşlarının bütün task'leri `needsAttention` ile Todo'ya düşmez. Eski istemcisi olmayan sunucu başlığı yok sayıp hep katalog dönebilir. Setup prompt'u bunu isteğe bağlı adım olarak anlatır.
- **`statuses` yoksa legacy katalog:** `todo/in_progress/in_review/done`, adları bugünkü başlıklar, türleri aynı adlar. Bugünkü sunucular değişmeden çalışır.
- **Katalogda olmayan durumlu task:** atılmaz; ham `id` saklanır (rozette o yazar), `needsAttention` alır, ilk `todo` türündeki (yoksa ilk açık) kolonda durur. Durumu değiştirmek geçerli bir id yazar (bugünkü davranışın genellemesi).
- Setup prompt'u "projende durumlar zaten varsa olduğu gibi yayınla, katlama; her birine en yakın türü ver" der. Mevcut "status exactly one of four" cümlesi, katalogsuz sunucunun legacy dört değeri kullanacağı biçiminde kalır.

## Faz 1 — Model ve tel (LumiKit + LumiServices)

- `TaskStatusKind` (8 case, `isClosed`, `title`, sıralama) ve `TaskStatusDefinition { id, name, kind, color? }`.
- `TaskStatusCatalog`: sıralı liste, `definition(for:)`, `first(of:)`, `defaultForNew`, `attentionColumn`, `static legacy`. Saf, `TaskBoard` gibi test edilir.
- `TaskStatus` enum'u kalkar; `TaskItem.status`, `TaskPatch.status`, `TaskDraft.status` → `TaskStatusID` (string sarmalayıcı). `TaskSourceInfo.statuses: TaskStatusCatalog`.
- `LumiTasksHTTPProvider`: her isteğe `Lumi-Tasks-Statuses: catalog` başlığı (test: başlık her uçta gider).
- `LumiTasksWire`: discovery'de `statuses` çözümü + yukarıdaki doğrulama; task'te ham string saklanır, katalog dışılık `needsAttention`'ı store'da katalogla birlikte belirlenir (tel katmanı katalogu bilmeden çözer).
- `DemoTaskProvider`: sekiz türün hepsini genel adlarla kullanan bir katalog (biri aynı türde iki durum içerir) + katalog dışı durumlu bir örnek task. `FakeTaskProvider` katalog alır.
- Testler: katalog çözümü, legacy geri dönüş, bozuk kayıtların atılması, katalog dışı task.

Bu fazın sonunda UI hâlâ legacy katalogla bugünkü gibi görünür (davranış değişmez, testler yeşil).

## Faz 2 — Mac arayüzü (LumiUI + LumiState)

- **`TaskBoard.columns`** katalogtan türer; kolon kimliği `(source?, statusID)` ya da All Sources'ta `kind`. Done sınırı (20) her kapalı türdeki kolona uygulanır, `showAllDone` kapalı kolonların hepsini açar.
- **Board yerleşimi:** kolonlar yatay kayar, kolon genişliği min/max token aralığında (yeni `Theme` metrikleri); kolon başlığından daraltılır → dar dikey şerit (ad + sayı). `archived` türü varsayılan daraltılmış.
- **Daraltma kalıcılığı:** `ui-state.json`'a additive `taskCollapsedColumns: { "<sourceId>/<statusID>" | "*/<kind>": Bool }` (`UIStateCodec`; store `TasksStore+Statuses`) — açıkça açılan arşiv kolonu da `false` olarak yazılır.
- **All Sources:** kolonlar türe göre birleşir, başlık türün Lumi adı; yalnız kaynakların bildirdiği türler çizilir. Kartta kaynağın kendi durum adı küçük bir chip olarak durur (kolon adından farklıysa). Türe bırakılan kart o kaynağın o türdeki ilk durumuna gider; kaynakta o tür yoksa bırakış reddedilir (kolon soluk).
- **Tek kaynak seçiliyken:** kolonlar kaynağın kendi durumlarıdır, birebir.
- **List görünümü:** katalog sırasıyla gruplu; kapalı gruplar katlanabilir.
- **Durum menüleri** (`TaskDetailPanel`, `NewTaskOverlay`, kart sağ tık): o kaynağın katalogu, tür ikonuyla. Yeni task varsayılanı `catalog.defaultForNew`.
- **`TaskBadges`** türden ikon/renk + isteğe bağlı palet rengi.
- Testler: `TaskBoard` (tek kaynak, All Sources birleşimi, kapalı kolon sınırı, katalog dışı task), codec bütünlüğü (`ConfigCodecIntegrityTests`), `TasksScreenSizingTests` (geniş katalogda yatay kayma).

## Faz 3 — Ajan akışı, Verify, protokol metni

- `TasksStore+Agents`: Start → `first(of: .in_progress)` (task zaten o türdeyse dokunmaz); `submit_for_review` → `first(of: .in_review)`. Tür yoksa durum değişmez, teslim yine `.submitted` olur ve araç cevabı "task status unchanged: source has no review status" der. Start butonu yalnız `backlog/todo/in_progress` türlerinde.
- `TaskAgentTools` / `TaskAgent` prompt metni "In Review" yerine kaynağın ilgili durumunun adını kullanır.
- `TaskSourceVerifier`: yeni adım "Status catalog" (yok → bilgi: legacy; bozuk kayıt → uyarı; açık tür yok → hata). Durum güncelleme testi `first(of: .in_review)` ya da yoksa test task'inin şu anki durumundan farklı ilk açık durumu yazar ve o id'yi bekler.
- `TaskSetupPrompt`: `statuses` alanı, sekiz tür ve anlamları, "katlama" talimatı, katalog örneği. `TaskSetupPromptTests` her türü ve `statuses` alanını kilitler.
- `LumiTasksLiveServerTests` katalogu da doğrular (env verilmişse).

## Faz 4 — Telefon

- Mac `tasks` anlık görüntüsü: `sources[].statuses` (katalog) additive; task'in `status`'u ham id. Kırpma önce kapalı türlerin en eskilerini atar.
- **Eski telefon uyumu:** eski uygulama bilinmeyen durumu zaten `todo`'ya düşürür (`RemoteTask` decode yedeği). Mac `task_move`'da katalogda olmayan ama legacy dört değerden biri olan id'yi o türün ilk durumuna çevirir; böylece eski telefonun kaydırması çalışmaya devam eder.
- `LumiMobileKit`: `RemoteTaskStatus` enum'u → katalog tabanlı struct (Mac modeliyle aynı tür kümesi; ortak tanım `LumiWire`'a taşınabilir). Bölümler katalog sırasıyla; `showDone` → kapalı türler; kaydırma = katalogta sonraki durum (`archived` türüne asla otomatik geçmez); uzun basış menüsü tüm katalog.
- Demo verisi Mac demo katalogunu kullanır.
- `ios-v*` tag'i yeni TestFlight build'i.

## Faz 5 — Kayıtlar

- `docs/decisions.md`: yeni karar (karar 137'nin sabit dört durum maddesine referansla).
- `docs/design/06-tasks-protocol.md` §1 özet tablo + task tanımı + §3.
- `CLAUDE.md` durum paragrafına tek cümle.

## Kapsam dışı

- Kaynak katalogunu Lumi'den düzenleme (durum ekleme/silme/yeniden adlandırma) — katalog yalnız sunucudan okunur.
- WIP limiti, kolon başına özel otomasyon.
- Durum geçiş kuralları (hangi durumdan hangisine geçilebilir); sunucu reddederse bugünkü `422` → geri alma + hata kaydı akışı yeter.

## Kaynak tarafı

Mevcut bir sunucunun yapacağı iş: `Lumi-Tasks-Statuses: catalog` başlığı geldiğinde discovery'de `statuses`'u yayınlamak ve listede / filtrede / PATCH'te / POST'ta kendi durum değerlerini kullanmak; başlık yokken mevcut katlama eşlemesini eski istemciler için korumak. Daha önce Lumi'den gizlenen durumlar (ör. arşiv) katalogla birlikte görünür olur; delta senkronunun `ids` listesine de girerler. Lumi bunu Verify'da ve setup prompt'unda anlatır.
