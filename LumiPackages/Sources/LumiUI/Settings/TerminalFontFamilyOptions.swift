import Foundation

/// Settings ▸ Terminal ▸ Font Family seçenekleri (saf, testlenebilir).
///
/// Config'deki aile artık kurulu değilse (font kaldırıldı, başka Mac'ten
/// taşınan config) liste onu yine gösterir: native `Picker` böyle bir değerde
/// boş görünüyordu, kullanıcı hangi ailenin seçili olduğunu ve terminalin
/// neden varsayılana düştüğünü göremiyordu.
enum TerminalFontFamilyOptions {
    struct Option: Equatable {
        let value: String
        let label: String
    }

    /// Boş değer = gömülü JetBrains Mono (karar 18).
    static let defaultLabel = "JetBrains Mono (Default)"

    static func make(installed: [String], current: String) -> [Option] {
        var options = [Option(value: "", label: defaultLabel)]
        if !current.isEmpty, !installed.contains(current) {
            options.append(Option(value: current, label: "\(current) (not installed)"))
        }
        options += installed.map { Option(value: $0, label: $0) }
        return options
    }
}
