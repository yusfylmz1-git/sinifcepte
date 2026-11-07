"""MEB öğretim programı PDF'inden öğrenme çıktılarını okur (denetim için).

    python -I scripts/denetim/program_pdf.py <program.pdf> [--json cikti.json]

Bu modül boru hattının (scripts/maarif) HİÇBİR kodunu kullanmaz. Amacı,
paketteki kazanımları MEB'in kendi belgesine karşı BAĞIMSIZ olarak
sınamaktır: aynı kodla okuyup aynı kodla doğrulamak hatayı saklar.

Okunan: her öğrenme çıktısının kodu, başlığı, süreç bileşenleri
(a, b, c, ç, ...) ve geçtiği tema. Yalnızca "ÖĞRENME ÇIKTILARI VE SÜREÇ
BİLEŞENLERİ" bölümünden okunur; "Öğrenme-Öğretme Uygulamaları" içindeki
kod atıfları tanım sayılmaz.

Ölçülmüş PDF gerçekleri (7 Kasım 2026):
  - Lisede ilk kod bölüm başlığıyla AYNI satırda: "BİLEŞENLERİ MAT.9.1.1."
  - İlkokul Türkçe'de aynı kod her temada FARKLI adım alt kümesiyle geçer
    ve harf korunur: "a) ... c) ... ç) ..." (b bu temada yok). Bu yüzden
    kod başına tek kayıt değil, geçiş listesi tutulur.
  - Büyük harfli tema adlarında İ yerine noktasız I basılıyor ("BILIŞIM").
  - Yumuşak tire (U+00AD) satır sonunda kelimeyi bölüyor.

İki düzen var:
  standart  KOD. Başlık / a) ... b) ...          (Bilişim, Kimya, ...)
  tablo     Başlık / a) ... / KOD5. KOD6. ...     (Ortaokul Türkçe: bir
            başlık birden çok sınıfın kodunu taşır)
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata

import pymupdf

# Kod: önek (1-6 harf, araya bir nokta ve 1-3 büyük harf girebilir),
# ardından sınıf (rakam, Romen ya da H) ve 1-3 numara.
# Örnekler: BTY.5.1.1  T.D.5.3  TDE9.1.1  MARP11.1.1  SBÇ.I.1.1  KİM.9.1.7
KOD = (
    r"[A-ZÇĞİÖŞÜ][A-Za-zÇĞİÖŞÜçğıöşü]{0,5}"
    r"(?:\.[A-ZÇĞİÖŞÜ]{1,3})?"
    r"\.?(?:\d{1,2}|[IVX]{1,4}|H)"
    r"(?:\.\d{1,2}){1,3}"
)
_BOLUM_BAS = re.compile(r"ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ\s+BİLEŞENLERİ")
_BOLUM_SON = re.compile(
    r"İÇERİK\s+ÇERÇEVESİ|ÖĞRENME\s+KANITLARI|ÖĞRENME-ÖĞRETME\s+YAŞANTILARI"
    r"|ALAN\s+BECERİLERİ|KAVRAMSAL\s+BECERİLER"
)
_ADIM = re.compile(r"(?m)^[ \t]*([a-zçğıöşü])\)[ \t]*")
_TANIM = re.compile(rf"(?m)^[ \t]*({KOD})\.?[ \t]+(?=\S)")
_TABLO_KOD = re.compile(rf"(?m)^[ \t]*({KOD})\.?[ \t]*$")
_TEMA = re.compile(r"(?m)^[ \t]*(\d{1,2})\.[ \t]*(TEMA|ÜNİTE|ÖĞRENME ALANI)[ \t]*[:：]?[ \t]*(.*)$")
ADIM_SIRASI = "abcçdefgğhıijklmnoöprsştuüvyz"


def temizle(metin: str) -> str:
    metin = unicodedata.normalize("NFC", metin)
    metin = metin.replace("­\n", "").replace("­", "")
    # İlkokul Matematik satır başında U+2002 (en space) ve U+2009 kullanıyor;
    # düz boşluk sanılmazsa kod satırları tanınmıyordu (27 temada 7 kod).
    metin = re.sub(r"[\t  -​  　]", " ", metin)
    return metin


def tek_satir(metin: str) -> str:
    metin = re.sub(r"(\w)-\n(\w)", r"\1\2", metin)  # satır sonu tirelemesi
    return re.sub(r"\s+", " ", metin).strip()


def gevsek(metin: str | None) -> str:
    """Karşılaştırma anahtarı: boşluk, tire, noktalama, büyük/küçük harf ve
    şapka (â/a) farkı yok sayılır; harf ve rakam farkı yakalanır."""
    metin = unicodedata.normalize("NFC", metin or "")
    metin = metin.replace("İ", "i").replace("I", "ı").lower()
    metin = metin.replace("̇", "")
    metin = metin.translate(str.maketrans("âîû", "aiu"))
    return re.sub(r"[^0-9a-zçğıöşü]", "", metin)


def tema_anahtari(metin: str | None) -> str:
    """Tema adı eşleştirmesi için: ı/i ayrımı da yok sayılır (PDF'teki
    büyük harf tema adları noktasız I basıyor)."""
    return gevsek(metin).replace("ı", "i")


def _sayfa_basliklarini_at(sayfa_metni: str) -> str:
    satirlar = sayfa_metni.split("\n")
    while satirlar and (re.fullmatch(r"\s*\d{1,3}\s*", satirlar[0])
                        or re.fullmatch(r".*ÖĞRETİM PROGRAMI\s*", satirlar[0])):
        satirlar.pop(0)
    return "\n".join(satirlar)


def pdf_metni(yol: str) -> str:
    doc = pymupdf.open(yol)
    return temizle("\n".join(_sayfa_basliklarini_at(p.get_text()) for p in doc))


def _adimlara_bol(govde: str) -> tuple[str, list[str]]:
    """'Başlık a) x c) y' -> ('Başlık', ['a) x', 'c) y']).

    İlk adım 'a' olmalı; sonrakiler artan sırada en fazla üç harf
    atlayabilir (MEB temaya göre adım seçer, harfi korur)."""
    baslangiclar: list[tuple[int, int, str]] = []
    beklenen = 0
    for m in _ADIM.finditer(govde):
        harf = m.group(1)
        sira = ADIM_SIRASI.find(harf)
        if (not baslangiclar and harf == "a") or (
            baslangiclar and beklenen <= sira <= beklenen + 3
        ):
            baslangiclar.append((m.start(), m.end(), harf))
            beklenen = sira + 1
    if not baslangiclar:
        return tek_satir(govde), []
    baslik = tek_satir(govde[: baslangiclar[0][0]])
    adimlar = []
    for i, (_, govde_bas, harf) in enumerate(baslangiclar):
        bitis = baslangiclar[i + 1][0] if i + 1 < len(baslangiclar) else len(govde)
        adimlar.append(f"{harf}) " + tek_satir(govde[govde_bas:bitis]))
    return baslik, adimlar


def bolumler(metin: str) -> list[tuple[str, str]]:
    """(tema, bölüm metni). Bölüm metni satır başıyla başlatılır."""
    out = []
    for m in _BOLUM_BAS.finditer(metin):
        son = _BOLUM_SON.search(metin, m.end())
        temalar = list(_TEMA.finditer(metin, 0, m.start()))
        tema = ""
        if temalar:
            t = temalar[-1]
            tema = f"{t.group(1)}. {t.group(2)}: {t.group(3).strip()}"
        out.append((tema, "\n" + metin[m.end(): son.start() if son else len(metin)]))
    return out


def standart_oku(metin: str) -> dict[str, list[dict]]:
    """kod -> geçiş listesi."""
    sonuc: dict[str, list[dict]] = {}
    for tema, bolum in bolumler(metin):
        tanimlar = list(_TANIM.finditer(bolum))
        for i, m in enumerate(tanimlar):
            kod = m.group(1)
            bitis = tanimlar[i + 1].start() if i + 1 < len(tanimlar) else len(bolum)
            baslik, adimlar = _adimlara_bol(bolum[m.end():bitis])
            if not baslik:
                continue
            kayit = {"kod": kod, "baslik": baslik, "adimlar": adimlar,
                     "tema": tema, "duzen": "standart"}
            gecisler = sonuc.setdefault(kod, [])
            if kayit not in gecisler:
                gecisler.append(kayit)
    return sonuc


def tablo_oku(metin: str) -> dict[str, list[dict]]:
    """Ortaokul Türkçe düzeni: başlık + adımlar, ardından alt alta sınıf
    kodları. Başlık sınırı belirsiz olduğundan bu okuyucu kaba; tablo
    düzeni için `tablo_oku_yazi_tipi` tercih edilir."""
    sonuc: dict[str, list[dict]] = {}
    satirlar = metin.split("\n")
    i = 0
    tampon: list[str] = []
    while i < len(satirlar):
        if not _TABLO_KOD.match(satirlar[i]):
            tampon.append(satirlar[i])
            i += 1
            continue
        kodlar = []
        while i < len(satirlar) and _TABLO_KOD.match(satirlar[i]):
            kodlar.append(_TABLO_KOD.match(satirlar[i]).group(1))
            i += 1
        govde = "\n".join(tampon)
        tampon = []
        a_konum = None
        for am in _ADIM.finditer(govde):
            if am.group(1) == "a":
                a_konum = am.start()
        if a_konum is None:
            continue
        once = govde[:a_konum].rstrip("\n").split("\n")
        baslik, adimlar = _adimlara_bol((once[-1] if once else "") + "\n" + govde[a_konum:])
        for kod in kodlar:
            sonuc.setdefault(kod, []).append(
                {"kod": kod, "baslik": baslik, "adimlar": adimlar, "tema": "", "duzen": "tablo"})
    return sonuc


def oku(yol: str) -> dict[str, list[dict]]:
    metin = pdf_metni(yol)
    sonuc = standart_oku(metin)
    if len(sonuc) < 5:
        tablo = tablo_oku(metin)
        if len(tablo) > len(sonuc):
            sonuc = tablo
    return sonuc


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("pdf")
    ap.add_argument("--json")
    a = ap.parse_args()
    s = oku(a.pdf)
    print(f"{len(s)} öğrenme çıktısı, çok geçişli: {sum(1 for v in s.values() if len(v) > 1)}")
    for k in list(s)[:3]:
        print(json.dumps(s[k][0], ensure_ascii=False)[:300])
    if a.json:
        json.dump(s, open(a.json, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
