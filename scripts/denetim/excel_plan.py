"""MEB taslak yıllık plan Excel'ini hafta hafta okur (denetim için).

    python -I scripts/denetim/excel_plan.py <plan.xlsx>

Boru hattının (scripts/maarif/import_tymm_plans.py) kodunu KULLANMAZ.
Her sayfa için hafta listesi döner:

    {"sayfa", "sinif", "haftalar": [{"bas": "2026-09-14", "etiket",
      "tema", "konu", "saat", "metin", "kodlar", "adimlar"}]}

Yaklaşım bilerek kaba: kazanım/süreç sütunlarındaki BÜTÜN metin
birleştirilir, kodlar ve "x)" adımları ondan çıkarılır. Hangi adımın
hangi koda ait olduğuna bakılmaz; bunu program PDF'i söyler. Böylece
"paket bu hafta MEB'in yazdığı kod ve adımları taşıyor mu?" sorusu,
sütun eşleme ayrıntılarına takılmadan yanıtlanır.

Birleşik hücreler açılır: birden çok haftaya yayılan kazanım her
haftaya yazılır (MEB'in kastı budur). Birleşik OLMAYAN boş hücre boş
kalır; paketin oraya bir önceki haftayı taşıması ayrıca raporlanır.
"""

from __future__ import annotations

import datetime as dt
import json
import os
import re
import sys
import unicodedata

import openpyxl
import xlrd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from program_pdf import KOD, _adimlara_bol  # noqa: E402

AYLAR = {
    "ocak": 1, "şubat": 2, "mart": 3, "nisan": 4, "mayıs": 5, "haziran": 6,
    "temmuz": 7, "ağustos": 8, "eylül": 9, "ekim": 10, "kasım": 11, "aralık": 12,
    "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6,
    "july": 7, "august": 8, "september": 9, "october": 10, "november": 11, "december": 12,
    "januar": 1, "februar": 2, "märz": 3, "mai": 5, "juni": 6, "juli": 7,
    "oktober": 10, "dezember": 12,
}
# Büyük harfli "MAYIS".lower() Python'da "mayis" verir; ASCII biçimleri de anahtar.
AYLAR.update({"mayis": 5, "subat": 2, "eylul": 9, "agustos": 8, "kasim": 11, "aralik": 12})
_AY_DESEN = "|".join(sorted(AYLAR, key=len, reverse=True))


def ay_anahtari(s: str) -> str:
    k = kucuk(s)
    return k if k in AYLAR else k.translate(str.maketrans("ıüşğöç", "iusgoc"))
_TARIH = re.compile(rf"(\d{{1,2}})\s*(?:[-–—/]\s*\d{{1,2}}\s*)?\.?\s*({_AY_DESEN})", re.I)
# Programlar arası bileşen kodları kazanım sayılmaz.
_BILESEN = re.compile(r"^(SDB|D|OB|KB|E|AB|MAB|FBAB|SBAB|TAB|BTYAB|DB)\d", re.I)
_KOD_BUL = re.compile(rf"(?<![\w.])({KOD})(?![\w])")
# MEB'in bazı lise planları kodu ÖNEKSİZ yazıyor: "9.1.1." (Kimya),
# "H.1.1." (Matematik hazırlık). Yalnız satır başında aranır; metin içi
# "1.2.3" sayıları kod sanılmasın.
_ONEKSIZ_KOD = re.compile(r"(?m)^[ \t]*((?:\d{1,2}|H)(?:\.\d{1,2}){2,4})\.?[ \t]+\S")
_AYIRICI = re.compile(rf"(?<![\w.])(?:{KOD})\.?|^[ \t]*(?:\d{{1,2}}|H)\.\d{{1,2}}\.\d{{1,2}}\.?", re.M)


def kucuk(s: str) -> str:
    s = unicodedata.normalize("NFC", s or "")
    return s.replace("İ", "i").replace("I", "ı").lower()


def baslik_rolu(ust: str, alt: str) -> str | None:
    # Türkçe küçültme İngilizce/Almanca başlıktaki I'yı ı yapar ("LEARNıNG");
    # iki küçültme yan yana konur ki iki dil de eşleşsin.
    a = kucuk(alt) + " " + (alt or "").lower()
    u = kucuk(ust) + " " + (ust or "").lower()
    if not (alt or "").strip():
        a = ""
    h = a or u
    if "belirli gün" in h or "belirli gun" in h:
        return None
    if re.fullmatch(r"\s*(hafta|week|woche)\s*", (alt or "").strip().lower()) or (
            not a and re.fullmatch(r"\s*(hafta|week|woche)\s*", (ust or "").strip().lower())):
        return "hafta"
    if "saat" in h or "hour" in h or "stunde" in h:
        return "saat"
    if "süreç" in h or "açıklama" in h or "process" in h or "prozess" in h:
        return "surec"
    if ("çıktı" in h or "kazanım" in h or "learning outcome" in h or "lernziel" in h
            or (("dinleme" in a or "okuma" in a or "konuşma" in a or "yazma" in a)
                and ("çıktı" in u or "kazanım" in u))):
        return "cikti"
    if "konu" in a or "içerik çerçeve" in a or "content" in a or "inhalt" in a or "metin" in a:
        return "konu"
    if "tema" in h or "ünite" in h or "theme" in h or "thema" in h or "öğrenme alanı" in h:
        return "tema"
    return None


def _xlsx_sayfalari(yol: str):
    wb = openpyxl.load_workbook(yol, data_only=True)
    for ws in wb.worksheets:
        grid = [[c.value for c in row] for row in ws.iter_rows()]
        for rng in ws.merged_cells.ranges:
            deger = ws.cell(rng.min_row, rng.min_col).value
            for r in range(rng.min_row, rng.max_row + 1):
                for c in range(rng.min_col, rng.max_col + 1):
                    if r - 1 < len(grid) and c - 1 < len(grid[r - 1]):
                        grid[r - 1][c - 1] = deger
        yield ws.title, [["" if v is None else str(v) for v in row] for row in grid]


def _xls_sayfalari(yol: str):
    wb = xlrd.open_workbook(yol, formatting_info=True)
    for sh in wb.sheets():
        grid = [[sh.cell_value(r, c) for c in range(sh.ncols)] for r in range(sh.nrows)]
        for r0, r1, c0, c1 in sh.merged_cells:
            deger = grid[r0][c0]
            for r in range(r0, r1):
                for c in range(c0, c1):
                    grid[r][c] = deger
        yield sh.name, [["" if v in (None, "") else str(v) for v in row] for row in grid]


def sayfalar(yol: str):
    return _xls_sayfalari(yol) if yol.lower().endswith(".xls") else _xlsx_sayfalari(yol)


def hafta_baslangici(etiket: str, ogretim_yili_bas: int) -> str | None:
    m = _TARIH.search(etiket.replace("\n", " "))
    if not m:
        return None
    gun, ay = int(m.group(1)), AYLAR[ay_anahtari(m.group(2))]
    yil = ogretim_yili_bas if ay >= 8 else ogretim_yili_bas + 1
    try:
        tarih = dt.date(yil, ay, gun)
    except ValueError:
        return None
    # Hafta pazartesiyle anılır; hücrede başka bir gün geçiyorsa
    # ("İstiklal Marşı'nın Kabulü 12 Mart") o haftanın pazartesisine çek.
    return (tarih - dt.timedelta(days=tarih.weekday())).isoformat()


def sinif_bul(sayfa_adi: str, dosya_adi: str) -> str | None:
    s = kucuk(sayfa_adi)
    if re.fullmatch(r"\s*(sayfa|sheet)\s*\d*\s*", s):
        # DÖGM dosyaları tek sayfa ("Sayfa1"); sınıf dosya adında: dkab5, kuran10.
        ad = kucuk(os.path.basename(dosya_adi)).replace("2026-2027", " ").replace("2025-2026", " ")
        if re.search(r"orta(o|ö)?(ğ|g)?retim\d|ortaokul\d", ad):
            return None  # Temel Dinî Bilgiler 1/2: sınıf değil düzey
        if "hazirlik" in ad or "hazırlık" in ad:
            return "H"
        m = re.search(r"(?<!\d)(\d{1,2})(?!\d)", ad)
        return m.group(1) if m and 1 <= int(m.group(1)) <= 12 else None
    if "hazırlık" in s or "hazirlik" in s:
        return "H"
    # Sosyal bilimler lisesi seçmelilerinde sekme numarası DÜZEYDİR
    # ("SBÇ 2"), sınıf değil; sekmede yıl da yazabilir ("2026 2027 ARAPCA 10").
    if re.match(r"^\s*(sbç|sçb|sbc|sosyoloji|psikoloji|psiokoloji|mantık|mantik)\b", s):
        return None
    s = re.sub(r"20\d\d\s*[-_ ]\s*20\d\d", " ", s)
    m = re.search(r"(\d{1,2})\s*\.?\s*(sınıf|sinif|klasse|grade)", s) or re.search(r"(?<!\d)(\d{1,2})(?!\d)", s)
    if m and 1 <= int(m.group(1)) <= 12:
        return m.group(1)
    m = re.search(r"(\d{1,2})\s*\.?\s*(sınıf|sinif)", kucuk(dosya_adi))
    return m.group(1) if m else None


def oku(yol: str, ogretim_yili_bas: int = 2026) -> list[dict]:
    out = []
    for ad, grid in sayfalar(yol):
        if not grid:
            continue
        hdr = None
        for i, satir in enumerate(grid[:20]):
            if any(re.fullmatch(r"\s*(HAFTA|WEEK|WOCHE)\s*", c, re.I) for c in satir):
                hdr = i
                break
        if hdr is None:
            continue
        ust = grid[hdr - 1] if hdr else [""] * len(grid[hdr])
        roller = {}
        for c, alt in enumerate(grid[hdr]):
            rol = baslik_rolu(ust[c] if c < len(ust) else "", alt)
            if rol:
                roller.setdefault(rol, []).append(c)
        if "hafta" not in roller or not ({"cikti", "surec"} & set(roller)):
            out.append({"sayfa": ad, "sinif": sinif_bul(ad, yol), "hata": "sütun bulunamadı",
                        "basliklar": grid[hdr]})
            continue
        haftalar = []
        hc = roller["hafta"][0]
        for satir in grid[hdr + 1:]:
            if hc >= len(satir):
                continue
            bas = hafta_baslangici(satir[hc], ogretim_yili_bas)
            if not bas:
                continue

            def al(rol):
                parcalar = []
                for c in roller.get(rol, []):
                    v = satir[c].strip() if c < len(satir) else ""
                    if v and v not in parcalar:
                        parcalar.append(v)
                return "\n".join(parcalar)
            cikti, surec = al("cikti"), al("surec")
            metin = "\n".join(x for x in (cikti, surec) if x)
            # Kazanım kodu YALNIZCA kazanım sütunundan okunur. Süreç
            # sütunundaki kod bir süreç bileşenidir (TDE: "a) TDE2.2.1.
            # Ön bilgilerle bağlantı kurar."), ayrı kazanım değildir.
            kodlar = []
            for m in list(_KOD_BUL.finditer(cikti)) + list(_ONEKSIZ_KOD.finditer(cikti)):
                k = m.group(1)
                if not _BILESEN.match(k) and k not in kodlar:
                    kodlar.append(k)

            def adimlara(t, koddan_bol):
                parcalar = _AYIRICI.split(t) if koddan_bol else [t]
                out = []
                for parca in parcalar:
                    _, a = _adimlara_bol("\n" + re.sub(r"(?<=\S)[ \t]+([a-zçğıöşü])\)[ \t]", r"\n\1) ", parca),
                                         ilk_serbest=True)
                    out.extend(a)
                return out
            adimlar = adimlara(cikti, True) + adimlara(surec, False)
            haftalar.append({"bas": bas, "etiket": " ".join(satir[hc].split()),
                             "tema": al("tema"), "konu": al("konu"), "saat": al("saat"),
                             "metin": metin, "kodlar": kodlar, "adimlar": adimlar})
        out.append({"sayfa": ad, "sinif": sinif_bul(ad, yol), "haftalar": haftalar})
    return out


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    for s in oku(sys.argv[1]):
        if "hata" in s:
            print(s["sayfa"], "HATA", s["hata"])
            continue
        print(f"{s['sayfa']} sınıf={s['sinif']} hafta={len(s['haftalar'])}")
        for h in s["haftalar"][:3]:
            print("  ", h["bas"], h["kodlar"], len(h["adimlar"]), "adım |", h["tema"][:40])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
