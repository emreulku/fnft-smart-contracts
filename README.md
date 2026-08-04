# E-Emlak F-NFT Smart Contract Suite (v8)

Bu klasör, "From Paper to F-NFT: A Modern and Practical Approach to Real Estate
Ownership and Governance" (Abaci & Ulku) makalesinin Şekil 6, 7 ve 8'deki sınıf
diyagramlarına dayalı olarak geliştirilen akıllı kontratları, test paketini ve
ölçeklenebilirlik deneyini içerir.

**Repository:** https://github.com/emreulku/fnft-smart-contracts

## Sürüm geçmişi (şeffaflık için)

- **v1**: Dahili ledger + push-payment kira dağıtımı. 17 test, hepsi geçti — fakat
  ilk kod inceleme turu 4 ciddi bulgu tespit etti (oy gücünün transferle
  tekrar kullanılması, push-payment DoS riski, kiracı tarafından belirlenebilen vergi
  oranı, ERC-20 terminoloji uyumsuzluğu).
- **v2**: Bulguların tümünü mimari düzeyde çözen kapsamlı refaktör (ERC-20 clone
  fabrikası, ERC20Votes checkpoint tabanlı snapshot oylama, pull-payment kira
  dağıtımı). 33 test.
- **v3**: İkinci kod incelemesi, v2'de kalan 4 sorunu daha tespit
  etti: (a) aynı-blok snapshot manipülasyonu riski, (b) sıfır toplam payla
  fractionalization, (c) vergi ödemesinin hâlâ push-payment olması, (d) governance'ın
  quorum/finalization içermemesi ve serbest metin oy seçenekleri. Bu sürüm hepsini
  çözer: `block.number - 1` snapshot, `total > 0` kontrolü, `claimTax()` pull-payment,
  sabit seçenek listesi + quorum + `finalizeProposal()`. **45 test.**
- **v4**: Üçüncü kod incelemesi sıfır quorum altında oysuz başarı,
  aynı blokta fractionalization/proposal durumunda sıfır snapshot arzı ve eşitlikte
  ilk seçeneğin örtük biçimde kazanması sınır durumlarını giderdi. **48 test.**
- **v5**: Ölçeklenebilirlik deneyi 200 holder'a kadar genişletildi;
  153 holder'da başarı ve 154 holder'da başarısızlık doğrudan gözlendi. Script ve CSV
  başarı/başarısızlık durumunu ve gerçek tekrar sayılarını raporlayacak şekilde güncellendi.

- **v6**: Test ve scalability adresleri deterministik hale getirildi; gas raporunun
  bağımsız çalıştırmalarda birebir yeniden üretilebilirliği doğrulandı.

- **v7**: Repository herkese açık bir GitHub adresinde yayımlandı
  (https://github.com/emreulku/fnft-smart-contracts); `package.json`, README ve metodoloji
  metnindeki yer tutucu adres kaldırılıp gerçek adresle değiştirildi.
- **v8 (bu sürüm)**: Slither bulguları tek tek sınıflandırıldı. Constructor/initializer
  sıfır-adres kontrolleri ve `fractionalize` için `nonReentrant` koruması eklendi. Dört yeni
  regresyon testiyle toplam test sayısı **52** oldu. Kod değişikliğinden sonra gas raporu ve
  scalability deneyi yeniden üretildi ve bağımsız tekrarların birebir aynı olduğu doğrulandı.

Detaylı bulgu/düzeltme eşlemesi için `methodology-evaluation-section-v8.md` dosyasındaki
3.X.3 bölümüne bakın.

## İçerik

- `contracts/Asset.sol` — ERC-721 tabanlı mülk NFT kontratı (Şekil 6)
- `contracts/AssetManager.sol` — Her mülk için ERC-20 clone deploy eden fabrika/orkestratör (Şekil 7)
- `contracts/FractionalShareToken.sol` — Her mülk için klonlanan gerçek ERC-20 pay tokenı
  (ERC20Votes ile snapshot oylama + pull-payment kira dağıtımı)
- `contracts/Election.sol` — Snapshot tabanlı, sabit seçenekli, quorum'lu governance kontratı (Şekil 4, 8)
- `contracts/interfaces/IFractionalShareToken.sol` — Clone'larla etkileşim interface'i
- `contracts/mocks/RevertingReceiver.sol` — DoS testleri için ETH kabul etmeyen mock kontrat
- `test/fnft.test.js` — 52 test senaryosu, 9 kategori altında
- `slither-project-report-v8.txt` — `node_modules` bulguları filtrelenmiş Slither proje raporu
- `scripts/scalability.js` — Table Z'yi üreten bağımsız, tekrarlanabilir ölçeklenebilirlik
  deneyi (başarılı konfigürasyonlar 3 kez, gözlemlenen başarısızlık eşiği ve
  üzerindeki konfigürasyonlar 1 kez çalıştırılır; başarı/başarısızlık ile
  min/max/mean/stddev raporlanır,
  `scalability-results.csv` dosyasına yazılır)
- `scalability-results.csv` — Ölçeklenebilirlik deneyinin ham çıktısı
- `gas-report.txt` — Fonksiyon bazlı gas maliyeti ölçümleri (hardhat-gas-reporter çıktısı)
- `package-lock.json` — Tam yeniden üretilebilirlik için (bağımlılık sürümleri kilitli)
- `scripts/compile.js` — Manuel solc derleme scripti (bkz. "Derleyici Notu")

## Derleyici Notu (önemli)

Bu ortamda `binaries.soliditylang.org`'a ağ erişimi kısıtlı olduğu için, Hardhat'ın
yerleşik derleyici indirme mekanizması yerine npm üzerinden dağıtılan `solc` paketi
(WASM derleyici) kullanılmış ve `scripts/compile.js` ile Hardhat'ın beklediği
artifact formatına elle dönüştürülmüştür. **Normal bir geliştirme ortamında (internet
erişimi olan) bu adıma gerek yoktur** — sadece `npm run compile` yeterlidir.

## Kurulum ve Çalıştırma (internet erişimi olan bir makinede)

```bash
npm install
npm run compile
npm test
npm run test:gas              # gas raporu için
npx hardhat run scripts/scalability.js --network hardhat   # Table Z deneyi
```

## Bu ortamda kullanılan alternatif akış

```bash
npm install
npm run compile:sandboxed
npm run test:sandboxed
npm run test:gas:sandboxed
npx hardhat run scripts/scalability.js --network hardhat --no-compile
```

## Test Kapsamı → Makale Şekilleri Eşlemesi

| # | Test Kategorisi                                    | İlgili Şekil     | Test sayısı |
|---|------------------------------------------------------|------------------|:-----------:|
| 0 | Deployment/initialization guards                       | (security)       | 4           |
| 1 | Asset minting                                         | Figure 2         | 3           |
| 2 | Fractionalization (ERC-20 clone)                      | Figure 2 & 7     | 5           |
| 3 | Standard ERC-20 compliance                            | Figure 7         | 3           |
| 4 | Governance (snapshot, quorum, finalization, ties)     | Figure 4 & 8     | 20          |
| 5 | Tax rate governance + pull-payment tax claims          | Figure 5         | 7           |
| 6 | Pull-payment rent distribution                        | Figure 5         | 6           |
| 7 | Redemption ve re-fractionalization                     | (extension)      | 3           |
| 8 | Ölçeklenebilirlik (gas vs. holder sayısı)              | (extension)      | 1           |
|   | **Toplam**                                             |                  | **52**      |

## Bilinen Kısıt

Bu proof-of-concept için manuel kod incelemesi, regresyon testleri ve Slither statik analizi
uygulanmıştır. Slither'ın proje koduna ilişkin kalan sonuçları tek tek sınıflandırılmıştır;
analiz bir "pass/clean" veya profesyonel güvenlik denetimi olarak sunulmamaktadır. Mythril,
public testnet (örn. Sepolia) dağıtımı ve bağımsız üçüncü taraf denetim hâlâ kapsam dışındadır.
