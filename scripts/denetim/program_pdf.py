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
import collections
import os
import json
import re
import sys
import unicodedata

import pymupdf

# Kod: önek (1-6 harf, araya bir nokta ve 1-3 büyük harf girebilir),
# ardından sınıf (rakam, Romen ya da H) ve 1-3 numara.
# Örnekler: BTY.5.1.1  T.D.5.3  TDE9.1.1  MARP11.1.1  SBÇ.I.1.1  KİM.9.1.7
KOD = (
    # Yabancı dil kodu (ENG.2.1.L1, DE.6.1.SP2) önce denenir; yoksa
    # "ENG.2.1" kısmı kod sanılıp ".L1" kaybolur.
    r"(?:[A-Z]{2,4}\.\d{1,2}\.\d{1,2}\.[A-Z]{1,3}\d{1,2}(?:\.\d{1,2})?"  # DE.5.1.H1.1
    r"|[A-Z]{1,4}\d{1,2}\.\d{1,2}\.[A-Z]{1,3}\d{1,2}"  # eski program: E4.1.L1
    r"|M[üÜ]\.\d{1,2}\.[A-Z]\.\d{1,2}"  # eski müzik: Mü.4.A.1
    r"|[A-ZÇĞİÖŞÜ][A-Za-zÇĞİÖŞÜçğıöşü]{0,5}"
    r"(?:\.[A-ZÇĞİÖŞÜ]{1,3})?"
    r"\.?(?:\d{1,2}|[IVX]{1,4}|H)"
    r"(?:\.\d{1,2}){1,3})"
)
_BOLUM_BAS = re.compile(r"ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ\s+BİLEŞENLERİ")
_BOLUM_SON = re.compile(
    r"İÇERİK\s+ÇERÇEVESİ|ÖĞRENME\s+KANITLARI|ÖĞRENME-ÖĞRETME\s+YAŞANTILARI"
    r"|ALAN\s+BECERİLERİ|KAVRAMSAL\s+BECERİLER"
)
# SATIR_ICI: yıllık plan hücresinde satır ortasından satır başına taşınmış
# maddenin işareti (bkz. excel_plan). Gerçek satır başı madde her harfle
# ilerleyebilir; satır içi madde sıra kuralına tabidir.
SATIR_ICI = "⁣"
# "f )" (harfle parantez arası boşluk, MEB İnkılap 12) de maddedir.
_ADIM = re.compile(rf"(?m)^[ \t]*({SATIR_ICI}?)([a-zçğıöşü])[ \t]?\)[ \t]*")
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


def _adimlara_bol(govde: str, ilk_serbest: bool = False) -> tuple[str, list[str]]:
    """'Başlık a) x c) y' -> ('Başlık', ['a) x', 'c) y']).

    İlk adım 'a' olmalı; sonrakiler artan sırada en fazla üç harf
    atlayabilir (MEB temaya göre adım seçer, harfi korur).

    `ilk_serbest`: yıllık plan hücresinde liste HERHANGİ bir harfle
    başlayabilir; MEB bir kazanımın adımlarını haftalara böler (8. hafta
    a, b; 9. hafta c, ç). Yeni kazanımın listesi yine "a" ile başlar."""
    baslangiclar: list[tuple[int, int, str]] = []
    beklenen = 0
    for m in _ADIM.finditer(govde):
        harf = m.group(2)
        sira = ADIM_SIRASI.find(harf)
        # Hücrenin başındaki madde her harfle olabilir (Matematik 3: o
        # haftaya yalnız "h)" düşmüş); metin ortasında "ğ"den ötesi formül
        # parçası olabilir ("(x − r)").
        bastaki = not govde[: m.start()].replace(SATIR_ICI, "").strip()
        # Yıllık plan hücresinde GERÇEK satır başındaki madde temaya göre
        # seçilmiş harfle ilerler ("d) … ı) … k)", Türkçe 1).
        satir_basi = ilk_serbest and not m.group(1)
        if (not baslangiclar and (harf == "a" or (ilk_serbest and (sira <= 8 or bastaki or satir_basi)))) or (
            baslangiclar and (beklenen <= sira <= beklenen + 3 or (ilk_serbest and harf == "a")
                              or (satir_basi and sira >= beklenen))
        ):
            baslangiclar.append((m.start(), m.end(), harf))
            beklenen = sira + 1
    if not baslangiclar:
        return tek_satir(govde.replace(SATIR_ICI, "")), []
    baslik = tek_satir(govde[: baslangiclar[0][0]].replace(SATIR_ICI, ""))
    adimlar = []
    for i, (_, govde_bas, harf) in enumerate(baslangiclar):
        bitis = baslangiclar[i + 1][0] if i + 1 < len(baslangiclar) else len(govde)
        adimlar.append(f"{harf}) " + tek_satir(govde[govde_bas:bitis].replace(SATIR_ICI, "")))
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


def _bolumu_normallestir(bolum: str, onek: str | None) -> str:
    """Seçmeli programlarında MEB aynı belgede farklı yazımlar kullanıyor
    (Beden Eğitimi ve Sporun Temelleri, Görgü Kuralları):
      "BEST. 8.3.1."           -> "BEST.8.3.1."
      "BEST.8.1.3.Antrenman"   -> "BEST.8.1.3. Antrenman"
      "5.4.1. Farklı …"        -> "BEST.5.4.1. Farklı …" (öneksiz; belgenin öneki)
      "a. Görgü kuralları …"   -> "a) Görgü kuralları …" (noktalı madde)
    Yalnız öğrenme çıktıları bölümüne uygulanır."""
    bolum = re.sub(r"(?m)^([ \t]*[A-ZÇĞİÖŞÜ]{2,5})\.[ \t]+(?=\d{1,2}\.\d{1,2}\.\d{1,2})", r"\1.", bolum)
    # İki katmanlı önek de boşluksuz yazılıyor: "MBU.MU.2.3.3.Geometrik".
    bolum = re.sub(r"(?m)^([ \t]*[A-ZÇĞİÖŞÜ]{2,5}(?:\.[A-ZÇĞİÖŞÜ]{1,3})?\.\d{1,2}\.\d{1,2}\.\d{1,2}\.)"
                   r"(?=[A-ZÇĞİÖŞÜ])", r"\1 ", bolum)
    if onek:
        bolum = re.sub(r"(?m)^([ \t]*)(\d{1,2}\.\d{1,2}\.\d{1,2}\.?[ \t]+[A-ZÇĞİÖŞÜ])", rf"\1{onek}.\2", bolum)
    return re.sub(r"(?m)^([ \t]*[a-zçğıöşü])\.[ \t]+", r"\1) ", bolum)


def standart_oku(metin: str) -> dict[str, list[dict]]:
    """kod -> geçiş listesi."""
    sonuc: dict[str, list[dict]] = {}
    onekler = collections.Counter(re.findall(r"\b([A-ZÇĞİÖŞÜ]{2,5})\.\s?\d{1,2}\.\d{1,2}\.\d{1,2}", metin))
    onek = onekler.most_common(1)[0][0] if onekler else None
    for tema, bolum in bolumler(metin):
        bolum = _bolumu_normallestir(bolum, onek)
        tanimlar = list(_TANIM.finditer(bolum))
        for i, m in enumerate(tanimlar):
            kod = m.group(1)
            bitis = tanimlar[i + 1].start() if i + 1 < len(tanimlar) else len(bolum)
            baslik, adimlar = _adimlara_bol(bolum[m.end():bitis])
            # TDE tema bölümünde beceri ara başlıkları ("Okuma", "Yazma",
            # "Metin Tahlili (Anlama)") bir sonraki kodun önünde durur ve
            # önceki başlığın sonuna yapışır; MEB metni değildir.
            onceki = None
            while baslik != onceki:
                onceki = baslik
                baslik = re.sub(r"\s+(Okuma|Yazma|Konuşma|Dinleme/İzleme|Sözlü İletişim|Yazılı İletişim"
                                r"|Metin Tahlili \((?:Anlama|Anlatma)\))\s*$", "", baslik)
            if not baslik:
                continue
            kayit = {"kod": kod, "baslik": baslik, "adimlar": adimlar,
                     "tema": tema, "duzen": "standart"}
            gecisler = sonuc.setdefault(kod, [])
            if kayit not in gecisler:
                gecisler.append(kayit)
            # TDE düzeni: süreç bileşeninin kendi kodu var ve altında "•"
            # maddeleri: "a) TDE2.1.1. İnceler ve görüş oluşturur. • ...".
            # Alt kod ayrıca dizinlenir (başlık = bileşen, adımlar = maddeler).
            for adim in adimlar:
                am = re.match(rf"^[a-zçğıöşü]\)\s*({KOD})\.?\s+(.*)$", adim)
                if not am:
                    continue
                govde = am.group(2)
                parcalar = [p.strip() for p in govde.split("•")]
                alt = {"kod": am.group(1), "baslik": parcalar[0], "adimlar": [f"• {p}" for p in parcalar[1:] if p],
                       "tema": tema, "duzen": "alt_kod", "ust_kod": kod}
                g2 = sonuc.setdefault(am.group(1), [])
                if alt not in g2:
                    g2.append(alt)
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


_TR_KOD = re.compile(r"^T\.[DOKY]\.\d{1,2}\.\d{1,2}\.?$")


def turkce_tablo_oku(yol: str) -> dict[str, list[dict]]:
    """Ortaokul Türkçe "9. Tablo: Öğrenme Çıktıları, Süreç Bileşenleri ve
    Açıklamalar" okuyucusu (sayfalar 90° döndürülmüş, yatay tablo).

    Ölçülen düzen: kazanım başlığı KALIN, süreç bileşenleri İTALİK ve
    ikisi de en sağdaki "kazanım sütununda"; sınıf kodları (T.D.5.1. …)
    kalın ve ayrı sütunlarda; açıklama paragrafları italik ama kazanım
    sütununun dışında. Satır sırası x koordinatıdır. Bir kod, kendinden
    önceki son başlığa aittir."""
    doc = pymupdf.open(yol)
    sonuc: dict[str, list[dict]] = {}
    basladi = False
    for sayfa in doc:
        # Tablo başlığı yalnızca İLK sayfada; sonraki sayfalar kod
        # sütunlarından tanınır (yalnız ilk sayfayı okumak 347 kodun 12'sini
        # veriyordu).
        if "Süreç Bileşenleri ve Açıklamalar" in sayfa.get_text():
            basladi = True
        if not basladi:
            continue
        # Satır düzeyinde çalışılır: açıklama satırı yazı tipi değişen birkaç
        # parçaya bölünebiliyor ve tek parçanın konumu sütun sınırını aşıyordu.
        parcalar = []
        for b in sayfa.get_text("dict")["blocks"]:
            for satir in b.get("lines", []):
                spans = [s for s in satir["spans"] if s["text"].strip()]
                if not spans:
                    continue
                t = temizle("".join(s["text"] for s in satir["spans"])).strip()
                kalin_harf = sum(len(s["text"].strip()) for s in spans if "Bold" in s["font"] or s["flags"] & 16)
                kalin = kalin_harf * 2 > sum(len(s["text"].strip()) for s in spans)
                # Yazı yönü (0,-1): satır y1'den BAŞLAR. Kazanım sütunundaki
                # her satır sol kenardan (y1≈795) başlar; açıklama satırları
                # kendi sütunlarından (y1≈537). Sütun üyeliği başlangıçtan
                # ölçülür; bitişe (y0) bakmak kısa açıklama satırlarını
                # ("lar yapılır") kazanım sütununa sızdırıyordu.
                parcalar.append((round(satir["bbox"][0], 1), satir["bbox"][3], kalin, t))
        if not any(k and _TR_KOD.match(t) for _, _, k, t in parcalar):
            continue
        esik = max(y for _, y, _, _ in parcalar) - 30
        parcalar.sort(key=lambda p: (p[0], -p[1]))
        bloklar: list[dict] = []
        for x, y, kalin, t in parcalar:
            if kalin and _TR_KOD.match(t):
                if bloklar:
                    bloklar[-1]["kodlar"].append(t.rstrip("."))
                continue
            if y <= esik:
                continue  # açıklama ya da başlık şeridi
            if kalin and (t.startswith("ALAN BECERİSİ") or t.startswith("ÖĞRENME ÇIKTISI")
                          or re.fullmatch(r"\d{1,2}|\*", t)):
                # tablo başlığı, sınıf sütunu başlığı ("5") ya da "*": MEB'de
                # yıldız "bu kazanım bu sınıfta yok" demek (T.D.5.17 yok).
                continue
            if kalin:
                if bloklar and not bloklar[-1]["adim"] and not bloklar[-1]["kodlar"]:
                    bloklar[-1]["baslik"].append(t)  # çok satırlı başlık
                else:
                    bloklar.append({"baslik": [t], "adim": [], "kodlar": []})
            elif bloklar:
                bl = bloklar[-1]
                # Kodlar geldikten sonra yalnızca açık kalan cümlenin devamı
                # alınır; ardından gelen açıklama paragrafı adım değildir.
                if bl["kodlar"] and (not bl["adim"] or bl["adim"][-1].rstrip().endswith((".", ":", ";"))):
                    continue
                bl["adim"].append(t)
        for bl in bloklar:
            baslik = tek_satir("\n".join(bl["baslik"]))
            _, adimlar = _adimlara_bol("\n".join(bl["adim"]))
            for kod in bl["kodlar"]:
                sonuc.setdefault(kod, []).append({"kod": kod, "baslik": baslik, "adimlar": adimlar,
                                                  "tema": "", "duzen": "turkce_tablo"})
    return sonuc


def turkce_2024_oku(metin: str) -> dict[str, list[dict]]:
    """Ortaokul Türkçe 2024 programı (dikey sayfa) düzeni:

        <başlık>            (-ebilme ile biter, nokta yok)
        a) ... b) ...       (ortak süreç bileşenleri)
        T.O.5.25.           (sınıf kodu)
        <o sınıfa özgü açıklama>
        T.O.6.25.
        <açıklama> ...

    Başlık, "a)" satırından önceki ve nokta ile biten son satırdan sonraki
    satırlardır."""
    sonuc: dict[str, list[dict]] = {}
    satirlar = metin.split("\n")
    baslik, adimlar = "", []
    i = 0
    while i < len(satirlar):
        m = re.match(r"^\s*(T\.[DOKY]\.\d{1,2}\.\d{1,2})\.?\s*$", satirlar[i])
        if m:
            if baslik:
                sonuc.setdefault(m.group(1), []).append(
                    {"kod": m.group(1), "baslik": baslik, "adimlar": adimlar, "tema": "", "duzen": "turkce_2024"})
            i += 1
            continue
        if re.match(r"^\s*a\)", satirlar[i]):
            # geriye doğru başlığı topla
            j = i - 1
            bas = []
            while j >= 0 and satirlar[j].strip() and not satirlar[j].rstrip().endswith((".", ":", ";")) \
                    and not re.match(r"^\s*T\.[DOKY]\.\d", satirlar[j]) and len(bas) < 4:
                bas.insert(0, satirlar[j])
                j -= 1
            # adımları ilk koda kadar topla
            k = i
            govde = []
            while k < len(satirlar) and not re.match(r"^\s*T\.[DOKY]\.\d{1,2}\.\d{1,2}\.?\s*$", satirlar[k]):
                govde.append(satirlar[k])
                k += 1
            # Sınıf sütunu başlığı ("5 6 7 8") başlığa, olmayan sınıfın "-"
            # işareti adımın sonuna yapışıyor; ikisi de MEB metni değil.
            baslik = re.sub(r"^(?:\d\s+)+", "", tek_satir("\n".join(bas)).lstrip("- ")).strip()
            # Konuşma tablosunun işaret sütunları: "Sözlü Üretim ✔ Sözlü Etkileşim ✔"
            baslik = re.sub(r"(?:Sözlü\s+(?:Üretim|Etkileşim)\s*✔\s*)+", "", baslik).strip()
            _, adimlar = _adimlara_bol("\n".join(govde))
            adimlar = [re.sub(r"(?:\s+-)+\s*$", "", x) for x in adimlar]
            i = k
            continue
        i += 1
    return sonuc


_TDE_ALT = re.compile(r"(?m)^[ \t]*([a-zçğıöşü])\)\s*(TDE\d\.\d\.\d{1,2})\.?[ \t]+")
# Liste sonu: bölüm başlığı ("1.3. TÜRK DİLİ…") ya da tema bölümü etiketi.
_TDE_SON = re.compile(r"(?m)^[ \t]*\d+\.\d+\.[ \t]+[A-ZÇĞİÖŞÜ]{3,}|ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ")
_TDE_UST = re.compile(r"(?m)^[ \t]*(TDE\d\.\d{1,2})\.[ \t]+")


def tde_genel_liste(metin: str) -> dict[str, list[dict]]:
    """TDE programının GENEL öğrenme çıktıları listesi (temadan bağımsız):

        TDE2.1. Okumayı Yönetebilme
        a)  TDE2.1.1.  İnceler ve görüş oluşturur.
        •  Metni okumaya başlamadan önce okuma amacını belirler.

    Tema bölümleri yalnızca temaya özgü başlığı verir ("“Sanatın Dili”
    temasında ... yönetebilme"); süreç bileşenleri (alt kodlar) ve maddeleri
    bu listeden gelir."""
    sonuc: dict[str, list[dict]] = {}
    altlar = list(_TDE_ALT.finditer(metin))
    for i, m in enumerate(altlar):
        bitis = len(metin)
        sonraki = [x.start() for x in (altlar[i + 1] if i + 1 < len(altlar) else None,
                                       _TDE_UST.search(metin, m.end()),
                                       _TDE_SON.search(metin, m.end())) if x]
        if sonraki:
            bitis = min(sonraki)
        govde = tek_satir(metin[m.end():bitis])
        # Listenin beceri ara başlıkları ("OKUMA", "EDEBİYAT ATÖLYESİ
        # KONUŞMA") son maddenin sonuna yapışıyor; tamamı büyük harf.
        govde = re.sub(r"(?:\s+[A-ZÇĞİÖŞÜ]{2,}(?:/[A-ZÇĞİÖŞÜ]{2,})?)+\s*$", "", govde)
        parcalar = [p.strip() for p in govde.split("•")]
        kod = m.group(2)
        kayit = {"kod": kod, "baslik": parcalar[0], "adimlar": [f"• {p}" for p in parcalar[1:] if p],
                 "tema": "", "duzen": "tde_genel", "harf": m.group(1)}
        if kayit not in sonuc.setdefault(kod, []):
            sonuc[kod].append(kayit)
    return sonuc


# Eski (2018) TDE programının "3.2. KONU, KAZANIM VE AÇIKLAMALARI" bölümü.
# 12. sınıf planı kazanımları bu bölüme gönderir ("bkz. EK 1" … "EK 6").
# Kod boşluklu yazılır: "A.1. 1.", "C.1. 2.", "B.10.".
_ESKI_KOD = re.compile(r"(?m)^[ \t]*([ABC])\.[ \t]*(\d{1,2})\.(?:[ \t]*(\d{1,2})\.)?[ \t]+(?=\S)")
_ESKI_ADIM = re.compile(r"(?m)^[ \t]*([a-zçğıöşü])\.[ \t]+")
# Excel'in kendi yazdığı atıflardan: "(Kazanım açıklamaları için bkz. EK 1)"
# yalnız A.1 kodlarının yanında, EK 2 A.2, EK 3 A.3, EK 4 A.4; "B.1-B.12 …
# bkz. EK 5", "C.1.2 -C.1.17 … bkz. EK 6". EK numarası bölümü gösterir.
ESKI_TDE_EK = {"EK 1": "A.1", "EK 2": "A.2", "EK 3": "A.3", "EK 4": "A.4", "EK 5": "B", "EK 6": "C"}


def eski_tde_oku(yol: str) -> dict[str, dict]:
    """kod -> {"baslik", "aciklama", "adimlar"}.

    Bölüm, metindeki SON "A) OKUMA" başlığından (öncekiler içindekilerde)
    "3.3." bölümüne kadardır. Kodların başladığı yerlerden bölünür; her
    parçada başlık ilk satır sonu noktasına kadardır, sonrası "a." maddeleri
    ve maddelerden önceki açıklama paragrafıdır. Yalnız sayı olan satır
    (sayfa no) ve küçük harf içermeyen satır (bölüm başlığı: "B) YAZMA",
    "2. ÖYKÜLEYİCİ METİNLER") metne girmez."""
    metin = pdf_metni(yol)
    bas = metin.rfind("A) OKUMA")
    son = re.search(r"(?m)^[ \t]*3\.3\.[ \t]", metin[bas:]) if bas >= 0 else None
    if bas < 0 or not son:
        return {}
    bolum = "\n".join(s for s in metin[bas: bas + son.start()].split("\n")
                      if s.strip() and not s.strip().isdigit() and re.search(r"[a-zçğıöşü]", s))
    kodlar = list(_ESKI_KOD.finditer(bolum))
    out: dict[str, dict] = {}
    for i, m in enumerate(kodlar):
        kod = f"{m.group(1)}.{m.group(2)}" + (f".{m.group(3)}" if m.group(3) else "")
        govde = bolum[m.end(): kodlar[i + 1].start() if i + 1 < len(kodlar) else len(bolum)]
        b = re.search(r"\.[ \t]*(?:\n|$)", govde)
        baslik = govde[: b.end()] if b else govde
        kalan = govde[b.end():] if b else ""
        adimlar = list(_ESKI_ADIM.finditer(kalan))
        aciklama = kalan[: adimlar[0].start()] if adimlar else kalan
        out[kod] = {
            "baslik": tek_satir(baslik),
            "aciklama": tek_satir(aciklama),
            "adimlar": [f"{a.group(1)}) " + tek_satir(kalan[a.end(): adimlar[j + 1].start()
                                                         if j + 1 < len(adimlar) else len(kalan)])
                        for j, a in enumerate(adimlar)],
        }
    return out


def oku(yol: str) -> dict[str, list[dict]]:
    if "turk-dili-ve-edebiyati" in yol.lower() or "_tde" in yol.lower():
        metin = pdf_metni(yol)
        sonuc = standart_oku(metin)
        for kod, gecisler in tde_genel_liste(metin).items():
            sonuc.setdefault(kod, []).extend(gecisler)
        return sonuc
    if "1979_" in os.path.basename(yol) or "turkce_2024" in yol.lower():
        return turkce_2024_oku(pdf_metni(yol))
    if "turkce" in yol.lower() and "ortaokul" in yol.lower():
        tablo = turkce_tablo_oku(yol)
        if len(tablo) > 50:
            return tablo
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
