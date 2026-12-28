import Foundation
import LumiKit

/// Gerçek PTY'de koşan zararsız sahte ajan (karar 214): argv'si `codex` /
/// `claude`'dur, ajanın mesaj kutusunu çizer ve kendisine gelen HER baytı ve
/// boyut değişimini dosyaya yazar. Kanıt terminalin öteki ucundan alınır.
struct ChatAgentStub {
    enum Mode: String {
        /// Mesaj kutusu çizer, Enter'da metni `submitted`'a yazar.
        case composer
        /// Kutunun altından akan sürekli çıktı.
        case stream
    }

    static let streamLines = 4_000
    static let streamEnd = "end of output"

    let directory: URL
    let provider: AgentProvider
    let mode: Mode

    init(provider: AgentProvider, mode: Mode) throws {
        self.provider = provider
        self.mode = mode
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-chat-agent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.script.write(to: directory.appendingPathComponent("agent.pl"), atomically: true, encoding: .utf8)
    }

    /// Shell ajanın altında yaşar: ajan çıkınca geriye shell kalır.
    var command: String {
        "bash -c 'exec -a \(provider.rawValue) /usr/bin/perl \(directory.path)/agent.pl \(directory.path) \(mode.rawValue) \(provider.rawValue) \(Self.streamLines)'"
    }

    var pid: Int32? { Int32(text("pid")) }
    /// Ajana ulaşan bütün baytlar.
    var input: Data { (try? Data(contentsOf: directory.appendingPathComponent("input"))) ?? Data() }
    var submitted: [String] { text("submitted").split(separator: "\n").map(String.init) }
    var resizeCount: Int { text("resizes").split(separator: "\n").count }

    func quit() {
        FileManager.default.createFile(atPath: directory.appendingPathComponent("quit").path, contents: nil)
    }

    func remove() {
        quit()
        try? FileManager.default.removeItem(at: directory)
    }

    private func text(_ name: String) -> String {
        (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private static let script = #"""
    use strict; use IO::Select; $| = 1;
    my ($dir, $mode, $agent, $limit) = @ARGV;
    sub note { my ($name, $data) = @_; open(my $f, '>>', "$dir/$name") or return; syswrite($f, $data); close $f }
    system("stty raw -echo");
    $SIG{WINCH} = sub { note('resizes', "R\n") };
    note('pid', $$);
    my ($text, $n) = ('', 0);
    sub draw {
        my @rows = split(/\n/, $text, -1); @rows = ('') unless @rows;
        my (undef, $columns) = split(/ /, `stty size`);
        my ($top, $rule) = (4, "\xE2\x94\x80" x $columns);
        my $body = join("\e[K\r\n  ", @rows);
        print "\e[?25h\e[2J\e[Hdemo agent\r\n\r\n";
        print $agent eq 'codex'
            ? "\r\n\e[48;5;236m\e[1m\xE2\x80\xBA\e[22m $body\e[K\e[0m\r\n\r\n  GPT-6 Astra low \xC2\xB7 ~/demo"
            : "$rule\r\n\xE2\x9D\xAF\xC2\xA0$body\r\n$rule\r\n  \xE2\x8F\xB8 manual mode on";
        printf "\e[%d;%dH", $top + $#rows, 3 + length($rows[-1]);
    }
    sub handle {
        my ($keys) = @_;
        while (length $keys) {
            if ($keys =~ s/^\e\[200~(.*?)\e\[201~//s) { $text .= $1 }
            elsif ($keys =~ s/^\r//) { (my $line = $text) =~ s/\n/\\n/g; note('submitted', "$line\n") if length $text; $text = '' }
            elsif ($keys =~ s/^[\x15\x0B]+//) { $text = '' }
            elsif ($keys =~ s/^\e//) { }
            else { $text .= substr($keys, 0, 1, '') }
        }
        draw();
    }
    draw() if $mode eq 'composer';
    my $in = IO::Select->new(\*STDIN);
    until (-e "$dir/quit") {
        if ($mode eq 'stream' && $n < $limit) {
            $n++; print "line $n.\r\n"; print "end of output\r\n" if $n == $limit;
        }
        next unless $in->can_read($n > 0 && $n < $limit ? 0.0003 : 0.02);
        sysread(STDIN, my $keys, 65536) or last;
        note('input', $keys);
        handle($keys) if $mode eq 'composer';
    }
    system("stty sane");
    """#
}
