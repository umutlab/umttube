# umttube for iOS

iPhone ve iPad için hesapsız, reklamsız YouTube istemcisi. Saf Swift ve SwiftUI ile yazıldı, harici bağımlılığı yoktur. iOS 18 veya üstü gerekir.

## Özellikler

- Video, kanal ve oynatma listesi arama; YouTube bağlantısını aramaya yapıştırıp açma
- 4K'ya kadar oynatma, Wi-Fi ve mobil veri için ayrı kalite sınırı, altyazılar, kaldığı yerden devam
- Arka planda ses, yalnızca ses modu (görüntü indirilmez), pencere içinde pencere, kilit ekranı denetimleri
- Oynatma kuyruğu, yerel listeler, izleme ve arama geçmişi (ikisi de kapatılabilir)
- Hesapsız abonelik ve yeni video akışı
- MP4 (en fazla 1080p) ve M4A indirme; dosyalar Dosyalar uygulamasında görünür
- Android umttube ve NewPipe ile aynı dosya biçiminde abonelik aktarımı
- Türkçe ve İngilizce

## Bilinen sınırlar

- Yalnızca YouTube desteklenir. SoundCloud, PeerTube, Bandcamp ve media.ccc.de Android sürümündedir.
- İndirmeler uygulama açıkken ya da arka planda oynatırken sürer; iOS kapatılan uygulamayı askıya alır.
- Yeni video bildirimi yoktur.

## Kurulum

App Store'da değildir. İmzasız IPA'yı kendi Apple kimliğinizle imzalayıp yüklersiniz:

1. GitHub'da [iOS iş akışının](https://github.com/umutlab/umttube/actions/workflows/ios.yml) son başarılı çalışmasını açın ve `umttube-unsigned-ipa` dosyasını indirip zip'ten çıkarın.
2. [Sideloadly](https://sideloadly.io) veya [AltStore](https://altstore.io) ile telefona yükleyin.
3. iPhone'da **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu**'nu açın ve **Ayarlar > Genel > VPN ve Aygıt Yönetimi** altında kendi hesabınıza güvenin.

Ücretsiz Apple kimliğiyle imzalanan uygulama 7 gün çalışır, sonra yeniden imzalanması gerekir.

Mac'te Xcode 26 ile `iosApp.xcodeproj` dosyasını açıp `Configuration/Config.xcconfig` içine takım kimliğinizi yazarak da derleyebilirsiniz.

## Yapı

| Klasör | İçerik |
|---|---|
| `iosApp/YouTube` | İstekler, modeller ve ayrıştırıcı |
| `iosApp/Player` | Oynatıcı, kuyruk, arka plan ve kilit ekranı |
| `iosApp/Data` | Kitaplık (SwiftData), akış, indirme, abonelik aktarımı |
| `iosApp/Views` | Ekranlar |
| `iosAppTests` | Kaydedilmiş gerçek yanıtlarla birim testleri |
| `iosAppUITests` | Gerçek YouTube ile arama ve oynatma testi |

YouTube bir şeyi değiştirip oynatma bozulursa ilk bakılacak yer `iosApp/YouTube/YouTube.swift` içindeki istemci sürümleridir; güncel değerler NewPipeExtractor'ın `ClientsConstants.java` dosyasındadır.

## Lisans

GPL-3.0-or-later. umttube, [NewPipe](https://github.com/TeamNewPipe/NewPipe) tabanlıdır; YouTube istemci bilgileri [NewPipeExtractor](https://github.com/TeamNewPipe/NewPipeExtractor) projesinden alınmıştır. YouTube veya NewPipe e.V. ile bağlantısı yoktur.
