# Yecc: LR ayrıştırıcı üretimi

Yecc, Erlang'ın `yecc.erl` aracının Elixir portudur. Bir gramer tanımından
derleme zamanında bir LALR(1) ayrıştırıcı üretir. Ayrıştırıcı, tabloları
çalışma zamanında yorumlayan genel bir sürücü değildir. Her gramer için
birbirini kuyruk çağrısıyla çağıran fonksiyonlar üretilir (`yecc.erl` ile aynı
yaklaşım).

## Kullanım

```elixir
defmodule Arith do
  use Yecc

  nonterminals e
  terminals plus times int
  root e

  left plus 10
  left times 20

  e ~> e plus e do {:plus, @1, @3} end
  e ~> e times e do {:times, @1, @3} end
  e ~> int do @1 end
end

Arith.parse([{:int, 1, 1}, {:plus, 1}, {:int, 1, 2}])
#=> {:ok, {:plus, {:int, 1, 1}, {:int, 1, 2}}}
```

Gramer, aşağıdaki bildirimlerden oluşur:

| Bildirim | Anlamı |
|---|---|
| `nonterminals a b c` | Nonterminal semboller (`do ... end` bloğuyla da yazılabilir) |
| `terminals x y z` | Terminal semboller |
| `root a` | Başlangıç sembolü (bir nonterminal olmalı) |
| `left` / `right` / `nonassoc` / `unary` `sembol n` | Öncelik (`n` büyüdükçe öncelik artar) ve birleşme yönü |
| `expect n` | Beklenen shift/reduce çakışması sayısı (varsayılan 0) |
| `a ~> b c do ... end` | Üretim kuralı. `@1`, `@2`, ... sağ taraftaki sembollerin değerleridir |
| `__empty__` | Boş üretim: `a ~> __empty__ do [] end` |

Gramer ayrı bir dosyada da yazılabilir: `use Yecc, file: "gramer.exs"`
(yol, `use` eden dosyanın dizinine göredir).

### Çalışma zamanı API'si

- `parse(tokens)`: token listesini ayrıştırır. Token'lar `{kategori, anno, değer}`
  veya `{kategori, anno}` biçimindedir. Listenin sonuna `{:__end__, anno}`
  otomatik eklenir.
  - Başarılıysa `{:ok, değer}`,
  - sözdizimi hatasında `{:error, {anno, Modül, ["syntax error before: ", metin]}}`.
- `return_error(anno, mesaj)`: kural kodundan çağrılırsa ayrıştırmayı
  `{:error, {anno, Modül, mesaj}}` ile durdurur.
- `format_error(mesaj)`: hata mesajını metne çevirir.
- `yecc_tables/0`: üretimde kullanılan tabloları (hata ayıklama için) döndürür.

### Derleme zamanı denetimleri

- Tanımsız sembol, nonterminal olmayan `root`, terminal/nonterminal çakışması
  ve bilinmeyen sembole verilen öncelik **hata** verir.
- Reduce/reduce çakışmaları ve öncelikle çözülemeyen çakışmalar **hata** verir
  (`CompileError`).
- Shift/reduce çakışma sayısı `expect` değerinden farklıysa her çakışma
  **uyarı** olarak yazdırılır. Öncelik/birleşme yönü ile çözülenler sayılmaz.

## Derleme hattı

`Yecc.__before_compile__/1`, kilit altında şu adımları sırayla çalıştırır
(`lib/yecc.ex`):

1. `check_grammar`: gramer denetimleri.
2. `prepare_attributes`: terminaller sıralanır (`__empty__` her zaman ilk),
   `{}` (accept) nonterminali ve `{} ~> root` kuralı eklenir.
3. `create_symbol_table`, `create_codeds`: semboller sayılara kodlanır.
   Terminaller `0..n` (`0` = `__empty__`), nonterminaller `-1..-m`.
   Kümeler (look-ahead) bit maskeleridir (`Yecc.Util.Bitwise`).
4. `compute_states` (`states.ex`): FIRST (left-corner) tablosu ve LALR(1)
   durumları. Aynı çekirdeğe sahip durumlar look-ahead kümeleri birleştirilerek
   `merge_states` ile tek durumda toplanır.
5. `compute_parse_actions` (`action.ex`): her durum için shift/reduce/accept
   eylemleri.
6. `action_conflicts` (`conflict.ex`): çakışmalar öncelik ve birleşme yönüyle
   çözülür, kalanlar kaydedilir. Sonuç olarak her durumda her terminal için
   en çok bir eylem kalır.
7. `report_conflicts`: hata ve uyarılar yazdırılır.
8. `generate_functions` (`generator.ex`): kod üretimi (aşağıda).

Bu adımlar, adlandırılmış ETS tabloları ve Agent'lar üzerinde çalışır
(`Yecc.Util.Table`). Bunlar küresel olduğu için derleme `:global.trans/4` ile
sıraya sokulur ve tablolar her derlemenin başında ve sonunda temizlenir. Böylece
aynı VM'de birden çok gramer derlenebilir.

## Üretilen kod

Her durum `N` için bir fonksiyon üretilir:

```elixir
yeccpars2_N(state, cat, states, stack, token, tokens)
```

- `state`: geçerli durum numarası,
- `states`: altındaki durumlar (yığın, tepe önce),
- `stack`: sembol değerleri (tepe önce),
- `cat`: bakılan (look-ahead) token'ın kategorisi, `token` kendisi, `tokens`
  kalan liste.

Her fonksiyon look-ahead kategorisine göre clause'lara ayrılır ve son clause
`yeccerror(token)` çağırır:

| Eylem | Üretilen clause |
|---|---|
| shift `M` | `yeccpars2_N(s, :x, ss, stack, t, ts)` → `yeccpars1(ts, M, [s \| ss], [t \| stack])` |
| reduce kural `R` | `... when cat in [:a, :b]` → `yeccreduce_R(s, cat, ss, stack, t, ts)` |
| accept | `yeccpars2_N(_, :__end__, _, [value \| _], _, _)` → `{:ok, value}` |
| nonassoc | clause yok: hata |

Yardımcı fonksiyonlar:

- `yeccpars1(tokens, state, ss, stack)`: sıradaki token'ı okur,
  `yeccpars2(state, kategori, ...)` dağıtıcısını çağırır.
- `yeccpars2(state, ...)`: durum numarasını gerçekten çalışacak fonksiyona
  yönlendirir (paylaşılan durumlar için aşağıya bakın).
- `yeccreduce_R`: `@n` değişkenleri `v1..vn` değişkenlerine çevrilmiş kural
  gövdesini çalıştırır. Yığından `n` değer ve `n` durum çıkarır, sonucu yığına
  koyar ve `yeccgoto_<nonterminal>` fonksiyonunu çağırır. Kullanılmayan `@n`'ler
  `_vn` olur, derleyici uyarısı çıkmaz. Boş kural (`n = 0`) hiçbir şey
  çıkarmaz.
- `yeccgoto_X(top, cat, ss, stack, t, ts)`: `top` durumundan `X` nonterminali
  ile gidilen durumu bulur ve `yeccpars2`'yi çağırır. Her (durum, nonterminal)
  çifti için ayrı bir clause vardır. Yalnızca reduce'ta kullanılan
  nonterminaller için üretilir.

Hepsi kuyruk çağrısıdır, ayrı bir döngü veya tablo araması yoktur.

### Boyut optimizasyonları

Kod büyüklüğünü azaltmak için `lib/yecc/util/shift_states.ex` içindeki iki
fonksiyon (`yecc.erl`'deki karşılıkları ile aynı) kullanılır:

- **`find_identical_shift_states/1`**: Yalnızca shift eylemi olan ve eylemleri
  birebir aynı olan durumlar tek bir fonksiyonu paylaşır. Dağıtıcı
  `yeccpars2(5, ...)` çağrısını `yeccpars2_3(5, ...)`'e yönlendirir. Durum
  numarası argüman olarak taşındığı için paylaşım güvenlidir.
- **`find_partial_shift_states/2`**: Birden çok durumda ortak olan shift
  clause'ları (aynı durum kümesinde bulunan eylemler) ayrı bir
  `yeccpars2_N_cont` fonksiyonuna çıkarılır. Her durum kendi clause'larından
  sonra buna atlar (`:jump_some`). Bir durumun tüm eylemleri başka bir durumun
  eylem kümesiyse doğrudan o durumun fonksiyonuna atlanır (`:jump_all`).
  Seçim açgözlüdür ve bir maliyet modeline dayanır (çağrı 8, clause 28, yeni
  fonksiyon 36). Kazanç 8'den azsa çıkarma yapılmaz.

## Dosya haritası

| Dosya | Görev |
|---|---|
| `lib/yecc.ex` | Gramer DSL'i, derleme hattı, üretilen `parse/1` iskeleti |
| `lib/yecc/util.ex` | Hattın adımlarına giriş noktaları, `get_names` gibi yardımcılar |
| `lib/yecc/util/states.ex` | FIRST, LALR(1) durumları, goto tablosu |
| `lib/yecc/util/action.ex` | Durumlardan eylem listesi |
| `lib/yecc/util/conflict.ex` | Çakışma tespiti ve çözümü, raporlama |
| `lib/yecc/util/shift_states.ex` | Ortak shift durumlarının paylaşımı |
| `lib/yecc/util/generator.ex` | Kod üretimi |
| `lib/yecc/util/table.ex` | ETS/Agent tabloları |
| `lib/yecc/util/code.ex`, `bitwise.ex` | Sembol kodlama ve bit maskeleri |
| `examples/` | `example.ex` (küçük), `yecc_grammer.ex`, `elixir_parser.ex` (büyük) |

## Erlang yecc'ten farklar

- Gramer `.yrl` dosyası yerine Elixir makrolarıyla yazılır. Kural gövdesi
  Elixir koduydur.
- Çıktı `.erl` kaynağı değil, doğrudan derlenen modülün içindeki `defp`
  fonksiyonlarıdır.
- Tarayıcı (`parse_and_scan`), `endsymbol`/`expect_n_states` seçenekleri ve
  `verbose` raporu yoktur. Unused terminal/nonterminal uyarıları verilmez.
- Bit maskelerini kullanan sembol kodlaması yecc'in `SYMBOLS_AS_CODES` yoludur.
