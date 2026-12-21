# Yecc

Erlang'ın [`yecc`](https://www.erlang.org/doc/apps/parsetools/yecc.html)
ayrıştırıcı üretecinin (LALR(1)) Elixir portu. Gramer `.yrl` dosyası yerine
Elixir makrolarıyla yazılır, derleme sırasında ayrıştırıcı modülün içine üretilir.
Ayrı bir derleme adımı veya üretilmiş kaynak dosya yoktur.

## Neler sunar

- Elixir içinde gramer tanımı: terminaller, nonterminaller, kurallar,
  operatör önceliği ve birleşme yönü.
- Kural gövdeleri sıradan Elixir kodudur. `@1`, `@2`, ... sağ taraftaki
  sembollerin değerlerine karşılık gelir.
- Derleme zamanında çakışma tespiti ve açık hata/uyarı mesajları.
- Üretilen ayrıştırıcıda tablo araması yoktur, her durum için bir fonksiyon
  üretilir.

## Kurulum

Henüz Hex'te yayımlanmadı. Git bağımlılığı olarak ekleyin:

```elixir
def deps do
  [
    {:yecc, github: "Fabsolute/yecc-elixir"}
  ]
end
```

Elixir `~> 1.14` gerekir.

## Hızlı başlangıç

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
  e ~> int do elem(@1, 2) end
end

# 1 + 2 * 3
Arith.parse([{:int, 1, 1}, {:plus, 1}, {:int, 1, 2}, {:times, 1}, {:int, 1, 3}])
#=> {:ok, {:plus, 1, {:times, 2, 3}}}
```

Token'lar `{kategori, anno, değer}` veya `{kategori, anno}` demetleridir.
Kategori, gramerdeki terminal adıdır. `anno` konum bilgisidir (satır ya da
herhangi bir değer). Listenin sonuna `{:__end__, anno}` otomatik eklenir.

## Gramer sözdizimi

`use Yecc` ile başlayan bir modülde şu bildirimler kullanılır:

| Bildirim | Anlamı |
|---|---|
| `nonterminals a b c` | Nonterminal semboller. Çok satırlı için `nonterminals do ... end` |
| `terminals x y z` | Terminal semboller. Aynı şekilde `terminals do ... end` |
| `root a` | Başlangıç sembolü, bir nonterminal olmalı |
| `left`, `right`, `nonassoc`, `unary` + `sembol n` | Öncelik `n` (büyük olan önce bağlanır) ve birleşme yönü |
| `expect n` | Beklenen shift/reduce çakışması sayısı, varsayılan 0 |
| `a ~> b c do ... end` | Üretim kuralı |
| `a ~> __empty__ do ... end` | Boş üretim |

Gramer ayrı dosyada da tutulabilir. Yol, `use` eden dosyanın dizinine göredir:

```elixir
defmodule MyParser do
  use Yecc, file: "my_grammar.exs"
end
```

Dosya içinde aynı bildirimler modül gövdesi olmadan yazılır.

Kural gövdesinde modülde tanımlı `defp` yardımcı fonksiyonlarını çağırabilirsiniz
(`examples/example.ex` içinde `extract_token/1` gibi).

## API

Üretilen modülde şu fonksiyonlar bulunur:

| Fonksiyon | Açıklama |
|---|---|
| `parse(tokens)` | `{:ok, değer}` ya da `{:error, {anno, Modül, mesaj}}` döndürür |
| `return_error(anno, mesaj)` | Kural kodundan çağrılırsa ayrıştırmayı `{:error, {anno, Modül, mesaj}}` ile durdurur |
| `format_error(mesaj)` | Hata mesajını metne çevirir |
| `yecc_tables/0` | Hata ayıklama için üretimde kullanılan tabloları döndürür |

Sözdizimi hatası şu biçimdedir:

```elixir
{:error, {1, Arith, ["syntax error before: ", "plus"]}}
```

## Derleme zamanı hataları ve uyarıları

**Hata (derleme durur):**
- Tanımsız sembol, tanımsız kural başı, nonterminal olmayan `root`.
- Terminal ile nonterminal aynı ada sahip, öncelik tanımı tekrarlanmış ya da
  bilinmeyen bir sembole verilmiş.
- Reduce/reduce çakışması veya öncelikle çözülemeyen çakışma.

**Uyarı:**
- Shift/reduce çakışma sayısı `expect` değerinden farklıysa her çakışma ve
  toplam sayı yazdırılır. Öncelik ve birleşme yönüyle çözülenler sayılmaz.

Aynı VM'de birden çok gramer derlenebilir. Derleme `:global.trans/4` ile
sıraya sokulur.

## Örnekler

| Dosya | İçerik |
|---|---|
| `examples/example.ex` | Küçük bir liste gramer, öncelik bildirimleriyle |
| `examples/yecc_grammer.ex` | Erlang yecc'in kendi gramerinin portu |
| `examples/elixir_parser.ex` | Elixir ayrıştırıcısının (`elixir_parser.yrl`) portu, yaklaşık 600 durum. Derlemesi yaklaşık 2 dakika sürer |

## Proje yapısı

```
lib/
  yecc.ex                  gramer DSL'i, derleme hattı, üretilen parse/1 iskeleti
  yecc/struct/             Rule, Item, Shift, Reduce, Ctx
  yecc/util.ex             hattın adımlarına giriş noktaları
  yecc/util/
    states.ex              FIRST kümeleri, LALR(1) durumları, goto tablosu
    action.ex              durumlardan shift/reduce/accept eylemleri
    conflict.ex            çakışma tespiti, çözümü ve raporlama
    shift_states.ex        ortak shift durumlarının paylaşımı (boyut optimizasyonu)
    generator.ex           ayrıştırıcı kodunun üretimi
    table.ex, code.ex, bitwise.ex   ETS/Agent tabloları, sembol kodlaması, bit maskeleri
examples/                  örnek gramerler
docs/PARSER.md             derleme hattı ve üretilen kodun ayrıntıları
```

Ayrıştırıcının nasıl üretildiğini ve üretilen kodun yapısını merak
ediyorsanız [docs/PARSER.md](docs/PARSER.md) dosyasına bakın.

## Erlang yecc'ten farklar

- Gramer Elixir makrolarıyla yazılır ve kural gövdeleri Elixir'dir.
- Çıktı `.erl` dosyası değil, derlenen modülün içindeki `defp` fonksiyonlarıdır.
- `parse_and_scan`, `endsymbol`, `expect_n_states` ve ayrıntılı (`verbose`)
  rapor desteklenmez. Kullanılmayan terminal/nonterminal uyarısı verilmez.

## Geliştirme

```bash
mix deps.get
mix compile
mix format --check-formatted
```

Henüz otomatik test paketi yoktur, örnek gramerlerle elle doğrulanmıştır.
