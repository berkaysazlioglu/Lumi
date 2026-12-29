import Foundation

/// Lumi'nin mod klasörüne kendisinin yazdığı Claude Code modları (karar 142).
///
/// Dosyalar kaynak bundle'ı yerine Swift'e gömülür: SwiftPM/Xcode `.claude-plugin`
/// gibi noktalı klasörleri resource kopyasında güvenilir taşımıyor. Bir modun
/// içeriği değişince `version` artırılır — kurulumda sürüm farkı üzerine yazar.
struct BundledClaudeMod: Sendable {
    let id: String
    let version: String
    /// İşaret dosyasından (`.lumi-bundled`) önce kurulmuş sürümler: o
    /// manifest'i taşıyan işaretsiz klasör yine Lumi'nindir ve güncellenir.
    var legacyVersions: [String] = []
    /// Mod klasörüne göre yol → içerik.
    let files: [String: String]
}

enum BundledClaudeMods {
    static let all: [BundledClaudeMod] = [imagePreview, lumi]

    /// Lumi'nin kendisinin kaldırdığı modlar: işaretli (`.lumi-bundled`) klasörleri
    /// kurulumda silinir. `lumi-remote` (karar 143) karar 155'te `lumi`'ye katıldı.
    static let retiredIDs: [String] = ["lumi-remote"]

    /// Lumi araçları (karar 155): Lumi'nin loopback MCP sunucusunu tanıtır —
    /// projeler, terminaller, ayarlar, modeller ve Mac'ten Mac'e remote (1.0.1:
    /// karar 198'de task araçları kalktı, açıklama güncellendi; 1.0.2: karar 221,
    /// `timeout` — Claude Code yanıtsız çağrıyı yoksa 60 sn'de keser, hub'daki ajanı
    /// bekleyen araç `RemoteMCPTools.maxWaitSeconds` kadar sürebilir). Adres ve
    /// token terminalin ortamından açılır (`LumiToolsEndpoint.environment`); yoksa
    /// (Lumi dışında açılan claude) varsayılan kapalı porta düşer ve Claude Code
    /// sunucuyu yalnız "bağlanamadı" gösterir.
    static let lumi = BundledClaudeMod(
        id: "lumi",
        version: "1.0.2",
        files: [
            ".claude-plugin/plugin.json": #"""
            {
              "name": "lumi",
              "version": "1.0.2",
              "description": "Drive Lumi from Claude: projects, terminals, settings, models and your other Macs (Lumi hubs)."
            }

            """#,
            ".mcp.json": #"""
            {
              "mcpServers": {
                "lumi": {
                  "type": "http",
                  "url": "${LUMI_MCP_URL:-http://127.0.0.1:9/mcp}",
                  "headers": { "Authorization": "Bearer ${LUMI_MCP_TOKEN:-unset}" },
                  "timeout": 660000
                }
              }
            }

            """#,
        ]
    )

    /// Prompt'taki `[Image #N]` satırının altına yapıştırılan görselin küçük
    /// önizlemesi (1.0) ve Claude'un `Read` ile okuduğu PNG'nin araç satırının
    /// altında en-boy oranlı önizlemesi (1.1 — `ToolUse` satırı ve katlanmış
    /// `ToolGroup`). Görsel Claude Code'un kitty grafikleriyle dosyadan çizilir
    /// (`CLAUDE_CODE_FORCE_TERMINAL_IMAGES`, `TerminalEnvironment`) — tıklayınca
    /// Lumi viewer'ında açılır (karar 149); yapıştırılan görselin yol kuralı
    /// `ClaudePastedImages` ile aynıdır. Karar 204: kurulur ama varsayılan
    /// KAPALIDIR (`ClaudeMods.defaultDisabledModIDs`) — Claude Code görselleri
    /// terminalde artık kendisi çiziyor.
    static let imagePreview = BundledClaudeMod(
        id: "image-preview",
        version: "1.1.0",
        legacyVersions: ["1.0.0"],
        files: [
            ".claude-plugin/plugin.json": #"""
            {
              "name": "image-preview",
              "version": "1.1.0",
              "description": "Shows a preview of each pasted image under the [Image #N] line of your prompt, and of each PNG Claude reads under its Read row."
            }

            """#,
            "hooks/hooks.json": #"""
            { "modules": ["./register.tsx"] }

            """#,
            "hooks/register.tsx": #"""
            import type { EngineInterface, Register, RenderInput, RenderNode } from 'claude-code'

            // Lumi'nin yazdığı mod (karar 142) — ~/.lumi/mods'ta elle yapılan değişiklik
            // Lumi güncellemesinde üzerine yazılır.
            // Claude Code yapıştırılan görseli /private/tmp/claude-<uid>/<cwd kodlaması>/<oturum>/images/N.png'ye yazar.
            const PLACEHOLDER = /\[Image #([1-9][0-9]{0,5})\]/g
            const TMP = '/private/tmp'
            let roots: string[] | undefined

            // Yalnız kullanıcının kendi prompt'u: görev bildirimi / başka oturumun
            // mesajındaki [Image #N] bu oturumun görseli değildir. Damgasız eski
            // kayıtlar (unclassified) gönderen/görev taşımıyorsa prompt sayılır.
            const isOwnPrompt = (props: { origin: { kind: string }, from?: unknown, task?: unknown }) =>
              props.origin.kind === 'composer' || props.origin.kind === 'bridge'
                || (props.origin.kind === 'unclassified' && !props.from && !props.task)

            // Claude'un Read ile okuduğu görsel, araç satırının altında. Image'ın dosya
            // kaynağı yalnız bütün bir PNG okur: jpg / gif / webp çizilmez.
            const READ_MAX_COLUMNS = 40
            const READ_MAX_ROWS = 14
            const READ_MIN_COLUMNS = 4
            const READ_INDENT = 2
            // Bir hücre yaklaşık iki kat uzun: en-boy oranı korunurken sütun = satır × oran × 2.
            const CELL_ASPECT = 2
            // Küçük görsel (ikon) kutuyu doldurmak için büyütülmez: sütun başına ~8 piksel.
            const PIXELS_PER_COLUMN = 8
            // Render sık çağrılır: dosya başlığı yol başına bu süre önbellekte kalır.
            const PROBE_TTL_MS = 30_000
            const PROBE_LIMIT = 256
            const PNG_HEADER_BYTES = 24
            const PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

            type Size = { width: number, height: number }
            type ReadCall = { tool: string, input: unknown, isRunning: boolean, isErrored: boolean, isInterrupted: boolean, output?: unknown }
            type Preview = { path: string, columns: number, rows: number }

            const probes = new Map<string, { at: number, size: Promise<Size | undefined> }>()

            // Sonucu taşıyan yüzeyde metin / PDF okuması baştan elenir; sonuç yoksa dosya karar verir.
            const isImageResult = (output: unknown) =>
              output === undefined || (typeof output === 'object' && output !== null && (output as { type?: unknown }).type === 'image')

            const readImagePath = (call: ReadCall): string | undefined => {
              if (call.tool !== 'Read' || call.isRunning || call.isErrored || call.isInterrupted || !isImageResult(call.output)) return undefined
              const path = (call.input as { file_path?: unknown } | null)?.file_path
              return typeof path === 'string' && path.startsWith('/') && /\.png$/i.test(path) ? path : undefined
            }

            // PNG imzası + IHDR boyutu. Dosya yoksa, okunamıyorsa ya da PNG değilse
            // önizleme yoktur — beklenen durum, hata değil.
            const readPNGSize = async ($: EngineInterface, path: string): Promise<Size | undefined> => {
              let bytes: Uint8Array
              try {
                const { base64 } = await $.fs.read(path, { as: 'bytes', offset: 0, length: PNG_HEADER_BYTES })
                bytes = Uint8Array.from(atob(base64), c => c.charCodeAt(0))
              } catch {
                return undefined
              }
              if (bytes.length < PNG_HEADER_BYTES || PNG_SIGNATURE.some((v, i) => bytes[i] !== v)) return undefined
              const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
              const width = view.getUint32(16)
              const height = view.getUint32(20)
              return width > 0 && height > 0 ? { width, height } : undefined
            }

            const probe = ($: EngineInterface, path: string) => {
              const now = Date.now()
              const hit = probes.get(path)
              if (hit && now - hit.at < PROBE_TTL_MS) return hit.size
              probes.delete(path)
              const oldest = probes.keys().next()
              if (probes.size >= PROBE_LIMIT && !oldest.done) probes.delete(oldest.value)
              const size = readPNGSize($, path)
              probes.set(path, { at: now, size })
              return size
            }

            // En-boy oranını koruyarak READ_MAX_COLUMNS × READ_MAX_ROWS kutusuna ve terminal genişliğine sığdırır.
            const fit = (size: Size, viewportColumns: number | undefined) => {
              const widthLimit = Math.min(READ_MAX_COLUMNS, (viewportColumns ?? Infinity) - READ_INDENT)
              if (widthLimit < READ_MIN_COLUMNS) return undefined
              const ratio = size.width / size.height * CELL_ASPECT
              let columns = Math.min(widthLimit, Math.max(READ_MIN_COLUMNS, Math.ceil(size.width / PIXELS_PER_COLUMN)))
              let rows = Math.round(columns / ratio)
              if (rows > READ_MAX_ROWS) {
                rows = READ_MAX_ROWS
                columns = Math.round(rows * ratio)
              }
              return { columns: Math.max(1, columns), rows: Math.max(1, rows) }
            }

            const readPreviews = async ($: EngineInterface, calls: readonly ReadCall[], viewportColumns: number | undefined) => {
              const previews: Preview[] = []
              for (const call of calls) {
                const path = readImagePath(call)
                const size = path === undefined ? undefined : await probe($, path)
                const box = size === undefined ? undefined : fit(size, viewportColumns)
                if (path !== undefined && box !== undefined) previews.push({ path, ...box })
              }
              return previews
            }

            const withPreviews = ($: EngineInterface, e: RenderInput<'ToolUse' | 'ToolGroup', 'terminal'>, row: RenderNode, previews: Preview[]) => {
              const { Box, Image } = $.ui.resolve(e)
              return (
                <Box flexDirection="column">
                  {row}
                  {previews.map(p => (
                    <Box marginLeft={READ_INDENT}>
                      <Image source={{ file: p.path, format: 'png' }} columns={p.columns} rows={p.rows} alt={`[${p.path.split('/').pop()}]`} />
                    </Box>
                  ))}
                </Box>
              )
            }

            export const register: Register = on => {
              on('ui.render', { component: 'UserMessage' }, async ($, e, next) => {
                const numbers = [...e.props.text.matchAll(PLACEHOLDER)].map(m => m[1])
                if (e.surface !== 'terminal' || numbers.length === 0 || !isOwnPrompt(e.props)) return next(e)

                const encoded = (await $.session.cwd()).replace(/[^a-zA-Z0-9]/g, '-')
                const sessionID = await $.session.id()
                // Boşsa önbelleklenmez: ilk görselden önce kök henüz yoktur.
                if (!roots?.length) roots = (await $.fs.list(TMP)).filter(d => /^claude-\d+$/.test(d.name)).map(d => d.name)
                const paths: string[] = []
                for (const n of numbers) for (const r of roots) {
                  const path = `${TMP}/${r}/${encoded}/${sessionID}/images/${n}.png`
                  if (await $.fs.exists(path)) { paths.push(path); break }
                }
                if (paths.length === 0) return next(e)

                const { Box, Image } = $.ui.resolve(e)
                return (
                  <Box flexDirection="column">
                    {await next(e)}
                    <Box gap={1} marginLeft={2}>
                      {paths.map(p => <Image source={{ file: p, format: 'png' }} columns={16} rows={8} alt={`[${p.split('/').pop()}]`} />)}
                    </Box>
                  </Box>
                )
              })

              // Tek başına çizilen Read satırı (ctrl+o, --verbose, açılmış grup).
              on('ui.render', { component: 'ToolUse', props: { tool: 'Read' } }, async ($, e, next) => {
                if (e.surface !== 'terminal') return next(e)
                const previews = await readPreviews($, [e.props], e.viewport?.columns)
                if (previews.length === 0) return next(e)
                return withPreviews($, e, await next(e), previews)
              })

              // Katlanmış grup (`Read 2 files`): açılmışsa her çağrı kendi ToolUse satırıdır.
              on('ui.render', { component: 'ToolGroup' }, async ($, e, next) => {
                if (e.surface !== 'terminal' || e.props.isExpanded) return next(e)
                const previews = await readPreviews($, e.props.calls, e.viewport?.columns)
                if (previews.length === 0) return next(e)
                return withPreviews($, e, await next(e), previews)
              })
            }

            """#,
        ]
    )
}
