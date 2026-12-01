import Foundation

/// Anahtar başına "son başlayan istek kazanır" sayacı.
///
/// Sağ panelin git/Plastic okumaları birden çok kapıdan aynı anda başlar:
/// hedef checkout değişimi, dosya izleyicisi tik'i, ↻ düğmesi, commit sonrası
/// yenileme. Her biri `await` ile askıya alındığı için yavaş dönen ESKİ bir
/// `git status` yeni yanıtın üstüne yazabiliyor, tab kapandıktan (`evict`)
/// sonra dönen yanıt da cache'i yeniden doğuruyordu.
///
/// Kullanım: istek başında `begin(key)` ile jeton alınır, yanıt yazılmadan önce
/// `isCurrent(key, token)` sorulur; `invalidate(key)` uçuştaki her yanıtı
/// geçersiz kılar (evict).
struct LatestRequestTokens<Key: Hashable> {
    private var current: [Key: UInt64] = [:]
    private var counter: UInt64 = 0

    mutating func begin(_ key: Key) -> UInt64 {
        counter &+= 1
        current[key] = counter
        return counter
    }

    func isCurrent(_ key: Key, _ token: UInt64) -> Bool {
        current[key] == token
    }

    mutating func invalidate(_ key: Key) {
        current.removeValue(forKey: key)
    }
}

/// Anahtar başına `evict` sayacı. Birden çok adımlı yükleme başta sayacı
/// okur ve her adım arasında karşılaştırır: tab kapandıysa kalan adımlar
/// koşmaz. (`LatestRequestTokens` tek yanıtı korur; bu, dizinin devamını.)
/// Üst üste binen iki yükleme birbirini DURDURMAZ — yalnız evict durdurur.
struct EvictionEpochs<Key: Hashable> {
    private var epochs: [Key: Int] = [:]

    func current(_ key: Key) -> Int {
        epochs[key, default: 0]
    }

    mutating func advance(_ key: Key) {
        epochs[key, default: 0] += 1
    }
}
