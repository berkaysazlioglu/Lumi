#!/bin/bash
# Lumi'yi ÇALIŞIRKEN güncelle: kurulumu, uygulamadan çıktığın ana ertele.
#
# Kullanım:
#   Scripts/install-on-quit.sh                # build al + izleyiciyi kur
#   Scripts/install-on-quit.sh --skip-build   # dist/Lumi.app hazırsa build'i atla
#   Scripts/install-on-quit.sh --now          # Lumi'yi ONAYSIZ kapat, kur, yeniden aç
#                                             #  (--skip-build ile birlikte verilebilir)
#   Scripts/install-on-quit.sh --cancel       # bekleyen izleyiciyi iptal et
#
# --now (karar 223): Lumi'yi izleyici kapatır, bu script değil — script Lumi'nin
# terminalinde koşuyorsa kapanışla birlikte ölür. SIGTERM gönderilir: Lumi onay
# sormadan düzgün kapanır (bunu bilmeyen eski sürüm anında ölür, oturumlar yine
# geri gelir). Açık terminallerde çalışan işler yarıda kesilir.
#
# Test: LUMI_INSTALL_TARGET / LUMI_INSTALL_SOURCE başka bir kopyayı hedefler
# (ör. `make-app.sh --slot N` çıktısı); etiketi ve sahnesi ayrıdır, gerçek
# Lumi'ye ve onun bekleyen izleyicisine dokunmaz.
#
# NEDEN VAR: `make-app.sh --install` Lumi çalışırken bilerek reddeder (çalışan
# uygulamanın bundle'ını silmek, süreç eski inode'u tuttuğu için sessizce "eski
# sürümü kullanmaya devam etme" durumu yaratır). Ama Claude Code'u Lumi'nin kendi
# terminal kartında çalıştırıyorsan Lumi'yi kapatmak o oturumu da düşürür, yani
# kurulumu oturum içinden tamamlayamazsın.
#
# Çözüm: kurulumu launchd'ye devret. Bu script bir LaunchAgent kaydeder; agent
# Lumi'nin kapanmasını bekler, /Applications'a kurar, uygulamayı yeniden açar ve
# kendini siler. launchd süreci sahiplendiği için Lumi'nin quit'i (PTY SIGHUP)
# onu etkilemez — `setsid`/`nohup` ile detach etmek YETMEZ, denendi ve ⌘Q anında
# süreç öldü, kurulum sessizce yapılmadı.
#
# Sen sadece ⌘Q yapıp Lumi'yi tekrar açılmış bulursun; oturumların resume edilir.
set -euo pipefail

# launchd'nin ortamı dardır ve HOME GELMEYEBİLİR; `set -u` ile script daha ilk
# satırda ölür. Üstelik plist stderr'i bir yere yazmıyorsa bu ölüm SESSİZDİR —
# agent "kayıtlı ama çalışmıyor" görünür, sebebi hiçbir yerde yazmaz. Yaşandı.
# Kurulum modu HOME'u plist'e açıkça geçirir (EnvironmentVariables), buradaki
# yedek de doğrudan passwd kaydından okur.
if [ -z "${HOME:-}" ]; then
  HOME="$(/usr/bin/dscl . -read "/Users/$(/usr/bin/id -un)" NFSHomeDirectory 2>/dev/null | /usr/bin/awk '{print $2}')"
  export HOME
fi

DEFAULT_TARGET="/Applications/Lumi.app"
TARGET="${LUMI_INSTALL_TARGET:-$DEFAULT_TARGET}"
SUFFIX=""
if [ "$TARGET" != "$DEFAULT_TARGET" ]; then
  SUFFIX="-$(basename "$TARGET" .app | tr -c 'A-Za-z0-9\n' '-')"
fi
LABEL="com.lumi.install-once$SUFFIX"
STATE_DIR="$HOME/.lumi-installer$SUFFIX"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$STATE_DIR/install.log"
# Beklemenin üst sınırı: 12 saat. Dolarsa izleyici kurulum YAPMADAN temizlenir —
# günler sonra beklenmedik bir anda uygulamayı değiştirmesindense iptal olsun.
MAX_WAIT_SECONDS=43200
# --now: SIGTERM'den önce komutu veren oturumun son çıktısını yazması için pay,
# ve kapanmazsa SIGKILL'e geçiş süresi (Lumi kendi sınırını 10 sn'de uygular).
QUIT_DELAY_SECONDS=3
QUIT_KILL_AFTER_SECONDS=20

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/Scripts/$(basename "${BASH_SOURCE[0]}")"

# Lumi çalışıyor mu?
#
# İKİ TUZAK VAR, ikisi de yaşandı:
#  1. `pgrep` KULLANMA: `-x Lumi` hiç eşleşmez (macOS'ta süreç adı tam yoldur)
#     ve bazı bağlamlarda (ör. Claude Code'un Bash aracı) çalışan uygulamayı
#     hiç göremeyip "kapalı" der.
#  2. `ps … | grep -q` KULLANMA: `set -o pipefail` ile BOZUK. `grep -q`
#     eşleşmeyi bulur bulmaz çıkar, `ps` SIGPIPE alır ve pipefail pipeline'ı
#     141 yapar — yani eşleşme VARKEN koşul "bulunamadı"ya düşer. `ps -eo args=`
#     çıktısı ~150 KB, pipe buffer 64 KB olduğu için bu kaçınılmaz.
#
# Bu yüzden pipe hiç kurulmaz: çıktı tamamen okunur, eşleşme kabukta yapılır.
#
# Yalnız HEDEF kopyanın süreçleri sayılır (tam yol): dist/'ten açılmış bir
# geliştirme kopyası kurulumu bekletmez ve --now onu kapatmaz.
lumi_pids() {
  local procs pid args bin="$TARGET/Contents/MacOS/Lumi"
  procs="$(ps -axo pid=,args= 2>/dev/null || true)"
  while read -r pid args; do
    case "$args" in
      "$bin"|"$bin "*) echo "$pid" ;;
    esac
  done <<<"$procs"
}

lumi_running() { [ -n "$(lumi_pids)" ]; }

signal_lumi() {
  local pid
  for pid in $(lumi_pids); do kill "-$1" "$pid" 2>/dev/null || true; done
}

unload_agent() {
  # Plist ÖNCE silinir: izleyici kendini kaldırırken `bootout` bu script'i de
  # öldürür, sonrasındaki satır koşmaz — plist kalır ve sonraki login'de
  # izleyici (--now ise Lumi'yi kapatarak) yeniden koşardı.
  rm -f "$PLIST"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
}

# --- izleyici modu: LaunchAgent buradan çağırır -----------------------------
if [ "${1:-}" = "--watch" ]; then
  SRC="${2:?--watch bir kaynak .app yolu ister}"
  QUIT_NOW="${3:-}"
  mkdir -p "$STATE_DIR"
  exec >>"$LOG" 2>&1
  echo "=== $(date) izleyici başladı (PID=$$ PPID=$PPID) kaynak=$SRC"

  if [ "$QUIT_NOW" = "--now" ]; then
    sleep "$QUIT_DELAY_SECONDS"
    echo "$(date) --now: SIGTERM gönderiliyor"
    signal_lumi TERM
  fi

  waited=0
  while lumi_running; do
    if [ "$waited" -ge "$MAX_WAIT_SECONDS" ]; then
      echo "$(date) $MAX_WAIT_SECONDS sn doldu, Lumi hâlâ açık — kurulum YAPILMADI"
      unload_agent
      exit 0
    fi
    if [ "$QUIT_NOW" = "--now" ] && [ "$waited" -eq "$QUIT_KILL_AFTER_SECONDS" ]; then
      echo "$(date) --now: $waited sn'de kapanmadı, SIGKILL gönderiliyor"
      signal_lumi KILL
    fi
    sleep 1
    waited=$((waited + 1))
  done

  echo "$(date) Lumi kapalı (${waited} sn beklendi), kuruluma geçiliyor"
  # Uygulamanın dosya tanıtıcılarını gerçekten bırakması için kısa pay.
  sleep 2

  if [ ! -d "$SRC" ]; then
    echo "$(date) HATA: kaynak yok → $SRC"
    unload_agent
    exit 1
  fi

  if rm -rf "$TARGET" && ditto "$SRC" "$TARGET"; then
    echo "$(date) kuruldu: $(/usr/bin/stat -f '%z bayt, %Sm' -t '%Y-%m-%d %H:%M:%S' "$TARGET/Contents/MacOS/Lumi")"
    open "$TARGET" && echo "$(date) açıldı"
  else
    echo "$(date) KURULUM BAŞARISIZ"
  fi

  echo "$(date) izleyici bitiyor, sahne ve LaunchAgent kaldırılıyor"
  rm -rf "$STATE_DIR/pending"
  unload_agent
  exit 0
fi

# --- kurulum modu ----------------------------------------------------------
SKIP_BUILD=0
WATCH_MODE="wait"
for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    --now) WATCH_MODE="--now" ;;
    --cancel)
      unload_agent
      rm -rf "$STATE_DIR/pending"
      echo "✓ Bekleyen izleyici iptal edildi (kurulum yapılmadı)."
      exit 0
      ;;
    *) echo "Bilinmeyen parametre: $arg (desteklenen: --skip-build, --now, --cancel)" >&2; exit 1 ;;
  esac
done

SRC="${LUMI_INSTALL_SOURCE:-$ROOT/dist/Lumi.app}"

if [ "$SKIP_BUILD" -eq 0 ]; then
  # Applications'a gidecek build: make-app.sh'ın "dev" rozeti yalnız kurulmayan build'ler içindir.
  "$ROOT/Scripts/make-app.sh" --no-badge
elif [ ! -d "$SRC" ]; then
  echo "HATA: --skip-build verildi ama $SRC yok. Önce build al." >&2
  exit 1
fi

if ! lumi_running; then
  echo "▸ Lumi kapalı — ertelemeye gerek yok, doğrudan kuruluyor…"
  rm -rf "$TARGET"
  ditto "$SRC" "$TARGET"
  echo "✓ $TARGET kuruldu"
  exit 0
fi

mkdir -p "$STATE_DIR" "$HOME/Library/LaunchAgents"
# Önceki bir bekleyiş varsa değiştir (idempotent).
unload_agent

# SAHNELEME — repo Desktop/Documents/Downloads gibi TCC korumalı bir dizinde
# olabilir ve launchd oradan OKUYAMAZ ("Operation not permitted"; yaşandı,
# hata yalnız StandardErrorPath sayesinde görünür oldu). Bu yüzden hem
# izleyici script'i hem de kurulacak bundle, KULLANICI olarak (erişimi var)
# korumasız `~/.lumi-installer` altına kopyalanır; agent yalnız oraya bakar.
#
# Yan faydası: bekleme sürerken repo'da build alman, dal değiştirmen ya da
# klasörü taşıman kurulacak sürümü DEĞİŞTİRMEZ — ne sahnelendiyse o kurulur.
WATCHER="$STATE_DIR/watch-and-install.sh"
STAGED="$STATE_DIR/pending/Lumi.app"

cp "$SELF" "$WATCHER"
chmod +x "$WATCHER"
rm -rf "$STATE_DIR/pending"
mkdir -p "$STATE_DIR/pending"
ditto "$SRC" "$STAGED"

cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$WATCHER</string>
    <string>--watch</string>
    <string>$STAGED</string>
    <string>$WATCH_MODE</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key>
    <string>$HOME</string>
    <key>LUMI_INSTALL_TARGET</key>
    <string>$TARGET</string>
    <key>PATH</key>
    <string>/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <!-- İzleyici kendi log'unu `exec` ile açar, ama O SATIRA VARAMADAN ölürse
       (ör. eksik değişken) hata hiçbir yere düşmezdi. Bunlar o boşluğu kapatır. -->
  <key>StandardOutPath</key>
  <string>$STATE_DIR/launchd.log</string>
  <key>StandardErrorPath</key>
  <string>$STATE_DIR/launchd.log</string>
</dict>
</plist>
PLIST_EOF

plutil -lint "$PLIST" >/dev/null
launchctl bootstrap "gui/$(id -u)" "$PLIST"

# "Kuruldu" varsayma, ÖLÇ: agent gerçekten koşuyor mu?
#
# İki incelik:
#  1. Pipe YOK — `launchctl print | grep -q` kalıbı, yukarıdaki `ps` ile aynı
#     SIGPIPE tuzağına düşer ve doğrulamanın KENDİSİ yanlış negatif verir.
#  2. BEKLEMEK gerekir: `bootstrap` döndüğünde launchd job'ı henüz spawn
#     etmemiş olabilir; hemen bakılırsa "not running" görünür. Yaşandı.
agent_alive() {
  local state
  state="$(launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null || true)"
  case "$state" in
    *"state = running"*|*"state = waiting"*) return 0 ;;
    *) return 1 ;;
  esac
}

AGENT_OK=0
for _ in $(seq 1 25); do
  if agent_alive; then AGENT_OK=1; break; fi
  sleep 0.2
done

case "$AGENT_OK" in
  1)
    if [ "$WATCH_MODE" = "--now" ]; then
      echo "✓ Lumi $QUIT_DELAY_SECONDS sn içinde onaysız kapanacak, yeni sürüm kurulup yeniden açılacak."
    else
      echo "✓ İzleyici hazır — Lumi'den ⌘Q ile çık, kurulum kendiliğinden yapılıp uygulama yeniden açılacak."
    fi
    echo "  Günlük: $LOG"
    echo "  İptal : Scripts/install-on-quit.sh --cancel"
    ;;
  *)
    echo "HATA: LaunchAgent kaydedildi ama çalışmıyor. $LOG dosyasına bak." >&2
    exit 1
    ;;
esac
