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
    /// projeler, terminaller, ayarlar, task'ler ve Mac'ten Mac'e remote. Adres ve
    /// token terminalin ortamından açılır (`LumiToolsEndpoint.environment`); yoksa
    /// (Lumi dışında açılan claude) varsayılan kapalı porta düşer ve Claude Code
    /// sunucuyu yalnız "bağlanamadı" gösterir.
    static let lumi = BundledClaudeMod(
        id: "lumi",
        version: "1.0.0",
        files: [
            ".claude-plugin/plugin.json": #"""
            {
              "name": "lumi",
              "version": "1.0.0",
              "description": "Drive Lumi from Claude: projects, terminals, settings, tasks and your other Macs (Lumi hubs)."
            }

            """#,
            ".mcp.json": #"""
            {
              "mcpServers": {
                "lumi": {
                  "type": "http",
                  "url": "${LUMI_MCP_URL:-http://127.0.0.1:9/mcp}",
                  "headers": { "Authorization": "Bearer ${LUMI_MCP_TOKEN:-unset}" }
                }
              }
            }

            """#,
        ]
    )

    /// Prompt'taki `[Image #N]` satırının altına yapıştırılan görselin küçük
    /// önizlemesi. Görsel Claude Code'un kitty grafikleriyle çizilir
    /// (`CLAUDE_CODE_FORCE_TERMINAL_IMAGES`, `TerminalEnvironment`); yol kuralı
    /// `ClaudePastedImages` ile aynıdır.
    static let imagePreview = BundledClaudeMod(
        id: "image-preview",
        version: "1.0.1",
        legacyVersions: ["1.0.0"],
        files: [
            ".claude-plugin/plugin.json": #"""
            {
              "name": "image-preview",
              "version": "1.0.1",
              "description": "Shows a small preview of each pasted image under the [Image #N] line of your prompt."
            }

            """#,
            "hooks/hooks.json": #"""
            { "modules": ["./register.tsx"] }

            """#,
            "hooks/register.tsx": #"""
            import type { Register } from 'claude-code'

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
            }

            """#,
        ]
    )
}
