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
from program_pdf import KOD, SATIR_ICI, _adimlara_bol, gevsek  # noqa: E402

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
# Yabancı dil planlarındaki kısaltmalar: "28 SEP- 2 OKT", "29 Mär- 2 Apr".
AYLAR.update({"sept": 9, "sep": 9, "okt": 10, "oct": 10, "nov": 11, "dez": 12, "dec": 12,
              "jan": 1, "feb": 2, "mär": 3, "apr": 4, "aug": 8})
# MEB yazım hataları: Almanca 5-8 "9. Woche: 9-13 Nowember", Fen 5 "2. Hafta:
# 21-25 Eylü". Tanınmayan etiket satırı önceki haftaya yığılıyordu.
AYLAR.update({"nowember": 11, "eylü": 9})
_AY_DESEN = "|".join(sorted(AYLAR, key=len, reverse=True))


def ay_anahtari(s: str) -> str:
    k = kucuk(s)
    return k if k in AYLAR else k.translate(str.maketrans("ıüşğöç", "iusgoc"))
_TARIH = re.compile(rf"(\d{{1,2}})\s*(?:[-–—/]\s*\d{{1,2}}\s*)?\.?\s*({_AY_DESEN})", re.I)
# Aylar arası tek aralık: "22 Eylül-2 Ekim" -> ("22 Eylül", "2 Ekim").
_ARALIK = re.compile(rf"(\d{{1,2}}\s*(?:{_AY_DESEN}))\s*[-–—]\s*(\d{{1,2}}\s*(?:{_AY_DESEN}))", re.I)
# Programlar arası bileşen kodları kazanım sayılmaz.
# Yalnız bileşen BİÇİMİ ("E1.1", "SDB2.3", "D14"): İngilizce eski programın
# "E4.1.L1" kodu "E" ile başladığı için eğilim sanılıp atılıyordu.
_BILESEN = re.compile(r"^(SDB|D|OB|KB|E|AB|MAB|FBAB|SBAB|TAB|BTYAB|DB)\d{1,2}(?:\.\d{1,2})?$", re.I)
_KOD_BUL = re.compile(rf"(?<![\w.])({KOD})(?![\w])")
# MEB'in bazı lise planları kodu ÖNEKSİZ yazıyor: "9.1.1." (Kimya),
# "H.1.1." (Matematik hazırlık). Yalnız satır başında aranır; metin içi
# "1.2.3" sayıları kod sanılmasın.
# Eski program İnkılap 12 iki parçalı yazar ("1.1. Mustafa Kemal'in…"); iki
# parçalı biçim yalnız kazanım sütununda, satır başında ve noktayla biterse.
# Cümle sonundan sonra da kod başlar: Fizik 12 "… açıklar. 12.1.5.1. Kepler…"
# (iki kazanım aynı satırda).
# Noktadan sonra boşluksuz büyük harf de gelir: Arapça 6 "6.1.6.4.Geniş aile…"
# (kod görülmüyor, 25 haftada sahte "fazla 6.1.6.4" çıkıyordu).
_ONEKSIZ_KOD = re.compile(r"(?m)(?:^|(?<=[.;:] ))[ \t]*((?:\d{1,2}|H)(?:\.\d{1,2}){2,4}|\d{1,2}\.\d{1,2}(?=\.))"
                          r"(?:\.{0,2}[ \t]+\S|\.(?=[A-ZÇĞİÖŞÜ]))")  # "12.3.1.4.. Işığın" (Fizik 12)
_SUREC_BLOGU = re.compile(rf"(?m)^[ \t]*({KOD})\.?[ \t]+[–-][ \t]")
_AYIRICI = re.compile(rf"(?<![\w.])(?:{KOD})\.?|(?:^|(?<=[.;:] ))[ \t]*(?:\d{{1,2}}|H)\.\d{{1,2}}"
                      rf"(?:\.\d{{1,2}}\.?|\.(?=[ \t]))", re.M)


# Hücrenin TAMAMI (boşluksuz, küçük harf) bir imza unvanı: "ARAPÇA ÖĞRETMENİ",
# "Zümre Başkanı", "U Y G U N D U R", "OKUL MÜDÜRÜ". İçinde "öğretmen" geçen
# sıradan metin ("Öğretmen görüşü alınır") imza değildir.
_IMZA_HUCRESI = re.compile(r"[a-zçğıöşü]*öğretmen(i|leri)?|zümrebaşkanı|uygundur|(okul)?müdürü?(yardımcısı)?")


def imza_satiri(satir: list[str]) -> bool:
    """Satırın bütün dolu hücreleri imza unvanı ya da yer tutucu (nokta,
    "... / 09 / 2026") ve en az biri imza unvanı."""
    degerler = {re.sub(r"\s+", "", kucuk(v)) for v in satir if v.strip()}
    unvanlar = [v for v in degerler if _IMZA_HUCRESI.fullmatch(v)]
    tutucular = [v for v in degerler if re.fullmatch(r"[.…/\d]+", v)]
    if not degerler or any(v not in unvanlar and v not in tutucular for v in degerler):
        return False
    # Yalnız imza çizgisi ("…..........") olan satır da bloğa aittir.
    return bool(unvanlar) or any("…" in v or "..." in v for v in tutucular)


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
    if "saat" in h or "hour" in h or "stunde" in h or "unterrichtseinheit" in h:
        return "saat"
    if "süreç" in h or "açıklama" in h or "process" in h or "prozess" in h:
        return "surec"
    # Almanca plan: üst başlık "LERNZIELE UND PROZESSKOMPONENTEN", alt
    # başlık "LERNERGEBNISSE" (kazanım) / "PROZESSKOMPONENTEN" (süreç).
    if ("çıktı" in h or "kazanım" in h or "learning outcome" in h or "lernziel" in h
            or "lernergebnis" in h
            or (("dinleme" in a or "okuma" in a or "konuşma" in a or "yazma" in a)
                and ("çıktı" in u or "kazanım" in u))):
        return "cikti"
    if "konu" in a or "içerik çerçeve" in a or "content" in a or "inhalt" in a or "metin" in a:
        return "konu"
    if "tema" in h or "ünite" in h or "theme" in h or "thema" in h or "öğrenme alanı" in h or "lektion" in h:
        return "tema"
    return None


def _xlsx_sayfalari(yol: str):
    wb = openpyxl.load_workbook(yol, data_only=True)
    for ws in wb.worksheets:
        grid = [[c.value for c in row] for row in ws.iter_rows()]
        koken = {}
        for rng in ws.merged_cells.ranges:
            deger = ws.cell(rng.min_row, rng.min_col).value
            for r in range(rng.min_row, rng.max_row + 1):
                for c in range(rng.min_col, rng.max_col + 1):
                    if r - 1 < len(grid) and c - 1 < len(grid[r - 1]):
                        grid[r - 1][c - 1] = deger
                        koken[(r - 1, c - 1)] = (rng.min_row - 1, rng.min_col - 1)
        yield ws.title, [["" if v is None else str(v) for v in row] for row in grid], koken


def _xls_sayfalari(yol: str):
    wb = xlrd.open_workbook(yol, formatting_info=True)
    for sh in wb.sheets():
        grid = [[sh.cell_value(r, c) for c in range(sh.ncols)] for r in range(sh.nrows)]
        koken = {}
        for r0, r1, c0, c1 in sh.merged_cells:
            deger = grid[r0][c0]
            for r in range(r0, r1):
                for c in range(c0, c1):
                    grid[r][c] = deger
                    koken[(r, c)] = (r0, c0)
        yield sh.name, [["" if v in (None, "") else str(v) for v in row] for row in grid], koken


def sayfalar(yol: str):
    return _xls_sayfalari(yol) if yol.lower().endswith(".xls") else _xlsx_sayfalari(yol)


def etiket_tarihi(etiket: str, ogretim_yili_bas: int) -> dt.date | None:
    """Hafta etiketindeki ilk tarih, olduğu gibi ("15-19 Aralık" -> 15 Aralık)."""
    m = _TARIH.search(etiket.replace("\n", " "))
    if not m:
        return None
    gun, ay = int(m.group(1)), AYLAR[ay_anahtari(m.group(2))]
    yil = ogretim_yili_bas if ay >= 8 else ogretim_yili_bas + 1
    try:
        return dt.date(yil, ay, gun)
    except ValueError:
        return None


def hafta_baslangici(etiket: str, ogretim_yili_bas: int) -> str | None:
    tarih = etiket_tarihi(etiket, ogretim_yili_bas)
    if tarih is None:
        return None
    # TEK aylar arası aralık bir haftadan uzunsa başlangıç yazım hatasıdır:
    # Türkçe 4 "3. Hafta: 22 Eylül-2 Ekim" (doğrusu 28 Eylül); bitiş günü esas
    # alınır. İki haftayı tek etikette yazan "8. Hafta 2-6 Kasım 9. Hafta
    # 9-13 Kasım" bu değildir (önce yanlışlıkla 9 Kasım'a kayıyordu).
    aralik = _ARALIK.search(etiket.replace("\n", " "))
    if aralik:
        son = etiket_tarihi(aralik.group(2), ogretim_yili_bas)
        if son and 6 < (son - tarih).days < 14:
            tarih = son
    # Hafta pazartesiyle anılır; hücrede başka bir gün geçiyorsa
    # ("İstiklal Marşı'nın Kabulü 12 Mart") o haftanın pazartesisine çek.
    return (tarih - dt.timedelta(days=tarih.weekday())).isoformat()


def sinif_bul(sayfa_adi: str, dosya_adi: str) -> str | None:
    s = kucuk(sayfa_adi)
    if re.fullmatch(r"\s*(sayfa|sheet)\s*\d*\s*", s):
        # DÖGM dosyaları tek sayfa ("Sayfa1"); sınıf dosya adında: dkab5, kuran10.
        ad = kucuk(os.path.basename(dosya_adi)).replace("2026-2027", " ").replace("2025-2026", " ")
        if re.search(r"orta(o|ö)*(ğ|g)?retim\d|ortaokul\d", ad):  # "ortaoogretim1" (MEB yazımı)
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
        # Dosya adı TEK sınıf diyorsa sayfa adı yanlış olabilir: MEB'in Arapça 9 ve
        # Mesleki Arapça 11 dosyalarında sekme "2026 2027 ARAPCA 10"; iki plan
        # 10. sınıf sanılıp hiç denetlenmiyordu.
        ad = re.sub(r"20\d\d\s*[-_ ]\s*20\d\d", " ", kucuk(os.path.basename(dosya_adi)))
        dosya_sinif = {x for x in re.findall(r"(?<![\d,])(\d{1,2})(?![\d,])", ad) if 1 <= int(x) <= 12}
        if len(dosya_sinif) == 1 and m.group(1) not in dosya_sinif and "," not in ad:
            return dosya_sinif.pop()
        return m.group(1)
    m = re.search(r"(\d{1,2})\s*\.?\s*(sınıf|sinif)", kucuk(dosya_adi))
    return m.group(1) if m else None


def _etiket_no(h: str) -> int | None:
    m = re.match(r"\s*(\d{1,2})\s*\.?\s*(?:hafta|woche)|\s*week\s*(\d{1,2})", kucuk(h))
    return int(m.group(1) or m.group(2)) if m else None


def _saat(h: str) -> float:
    return sum(float(x) for x in re.findall(r"\d+", h or "") if int(x) < 40)


def geri_giden_tarihler(veri: list[list[str]], hc: int, baslar: list[str | None]) -> list[str | None]:
    """Numarası öncekinden BÜYÜK ama tarihi o ana kadarki en son tarihten
    ileri olmayan etiket MEB yazım hatasıdır; en son tarihin ertesi haftası
    alınır. Görsel Sanatlar 6: "22. Hafta: 1-5 Mart" → ara tatil (8-12 Mart)
    → "23. Hafta: 2-6 Mart" (doğrusu 15-19 Mart); iki hafta birleşiyordu.
    Aynı numaralı satır (birden çok satıra bölünmüş hafta, MEB'in fazladan
    satırı) bu kurala girmez."""
    out = list(baslar)
    son_no = son_bas = None  # son NUMARALI etiket
    sonraki_serit = None     # ondan sonra gelen numarasız tarihli satır (tatil şeridi)
    for i, b in enumerate(baslar):
        if not b:
            continue
        no = _etiket_no(veri[i][hc]) if hc < len(veri[i]) else None
        if not no:
            if son_bas and b > son_bas:
                sonraki_serit = max(sonraki_serit or b, b)
            continue
        # Yalnız önceki NUMARALI haftadan ileri gitmeyen tarih yazım hatasıdır;
        # tatil şeridiyle aynı haftaya düşen etiket (Kurban Bayramı şeridi 17
        # Mayıs → "33. Hafta: 17-21 Mayıs") hata değildir.
        if son_no and no > son_no and b <= son_bas:
            b = (dt.date.fromisoformat(max(son_bas, sonraki_serit or son_bas)) + dt.timedelta(days=7)).isoformat()
            # Aynı etiketin birleşik kopyaları da aynı haftaya.
            for k in range(i, len(baslar)):
                if veri[k][hc] != veri[i][hc]:
                    break
                out[k] = b
        if no != son_no:
            sonraki_serit = None
        if not son_no or no >= son_no:
            son_no, son_bas = no, max(son_bas or b, b)
    return out


def etiketsizleri_yerlestir(veri: list[list[str]], baslar: list[str | None], hc: int,
                            saat_sut: list[int], saat_kokleri: list | None = None) -> list[str | None]:
    """Hafta hücresinde tarih olmayan satırları bir haftaya yerleştirir.

    MEB'in yıllık planında üç düzen var: etiket atlıyorsa (7 → 9) satırlar
    atlanan haftanındır; önceki hafta ders saatini doldurmuşsa ve satır
    sonraki haftayla haftalık saati tamamlıyorsa sonrakinin; aksi hâlde
    öncekinin (ders saati hücresi öncekiyle aynı: birleşik hücre)."""
    sc = saat_sut[0] if saat_sut else None

    def saat(i):
        return _saat(veri[i][sc]) if sc is not None and sc < len(veri[i]) else 0.0

    def blok(i):  # i'nin ait olduğu ardışık aynı-tarihli satırlar
        j = i
        while j > 0 and baslar[j - 1] == baslar[i]:
            j -= 1
        k = i
        while k + 1 < len(veri) and baslar[k + 1] == baslar[i]:
            k += 1
        return list(range(j, k + 1))

    def blok_saati(idx):
        out, onceki = 0.0, None
        for i in idx:  # birleşik ders saati hücresi her satıra kopyalanır: bir kez say
            v = veri[i][sc] if sc is not None and sc < len(veri[i]) else ""
            if v != onceki:
                out += _saat(v)
            onceki = v
        return out

    toplamlar: dict[float, int] = {}
    gorulen = set()
    for i, b in enumerate(baslar):
        if b and b not in gorulen:
            gorulen.add(b)
            t = blok_saati(blok(i))
            if t:
                toplamlar[t] = toplamlar.get(t, 0) + 1
    haftalik = max(toplamlar, key=toplamlar.get) if toplamlar else 0.0

    out = list(baslar)
    i = 0
    while i < len(veri):
        if baslar[i] or not any(x.strip() for x in veri[i]):
            i += 1
            continue
        j = i
        while j + 1 < len(veri) and not baslar[j + 1]:
            j += 1
        dolu = [k for k in range(i, j + 1) if any(x.strip() for x in veri[k])]
        p = i - 1 if i > 0 and baslar[i - 1] else None
        n = j + 1 if j + 1 < len(veri) else None
        if p is None:
            i = j + 1
            continue

        def otp_seridi_mi(k):
            # Şerit: aynı OTP metni en az üç hücreyi kaplıyor. Satırda OTP
            # sözcüğü geçmesi yetmez: sayfa boyu birleşik "Okul temelli
            # planlama" açıklama sütunu HER satırda görünür (Bilişim 5).
            return any(veri[k].count(v) >= 3 and re.search(r"okul\s*temell[iİ]\s*planlama", kucuk(v))
                       for v in set(veri[k]) if v.strip())
        # Şerit ve içerik satırları ayrı yerleşir: Bilişim 5 "25. Hafta 1+1*" →
        # OTP şeridi → etiketsiz 2 saatlik satır → "27. Hafta". Şerit yıldızlı
        # 25. haftanın, satır atlanan 26. haftanın; ikisi tek grup sayılınca
        # satır da 25. haftaya gidiyordu.
        seritler = [k for k in dolu if otp_seridi_mi(k)]
        grup = [k for k in dolu if k not in seritler] or dolu
        hedef = baslar[p]
        serit_hedefi = None
        if n is not None:
            lp, ln = _etiket_no(veri[p][hc]), _etiket_no(veri[n][hc])
            # Önceki satır tatil şeridiyse (numarasız) son numaralı satıra bak:
            # Bilişim 6 "22. Hafta" → ara tatil → etiketsiz → "24. Hafta".
            q = p
            while not lp and q > 0:
                q -= 1
                lp = _etiket_no(veri[q][hc]) if q < len(veri) and hc < len(veri[q]) else None
            p_blok, n_blok = blok(p), blok(n)
            def tam_kopya(a, b):
                # a'nın BÜTÜN dolu hücreleri b'de aynen var: birleşik hücrelerin
                # açılmış kopyası (yalnız benzer metin değil).
                dolu = [(c, v) for c, v in enumerate(veri[a]) if c != hc and v.strip()]
                return len(dolu) >= 3 and all(c < len(veri[b]) and veri[b][c] == v for c, v in dolu)
            def yildizli(idx):  # ders saatinde OTP payı ("2+1*")
                return sc is not None and any("*" in veri[k][sc] for k in idx if sc < len(veri[k]))
            # "OKUL TEMELLİ PLANLAMA*" şeridi, OTP payını "*" ile gösteren
            # haftanındır (SB 5: "26. Hafta 2+1*" → şerit → "27. Hafta 3").
            if seritler and yildizli(blok(p)):
                serit_hedefi = baslar[p]
            elif seritler and yildizli(blok(n)):
                serit_hedefi = baslar[n]
            if grup == dolu and serit_hedefi:
                hedef = serit_hedefi  # grup yalnız şeritten oluşuyor
            elif lp and ln and ln == lp + 2:
                hedef = (dt.date.fromisoformat(baslar[p]) + dt.timedelta(days=7)).isoformat()
            elif saat_kokleri and saat_kokleri[grup[-1]] == saat_kokleri[n] != saat_kokleri[p]:
                # Ders saati hücresi sonraki haftanın satırıyla BİRLEŞİK: satır
                # o haftanındır (Fen 4: "34. Hafta" 3 → etiketsiz 3 ↔ "35. Hafta").
                hedef = baslar[n]
            elif saat_kokleri and saat_kokleri[grup[0]] == saat_kokleri[p] != saat_kokleri[n]:
                hedef = baslar[p]
            elif tam_kopya(grup[-1], n) and not tam_kopya(grup[0], p):
                # Beden Eğitimi 6: etiketsiz BES.6.3.2 satırı "16. Hafta: 4-8 Ocak"
                # ile aynı birleşik hücreleri paylaşıyor; satır o haftanındır.
                hedef = baslar[n]
            elif haftalik and blok_saati(p_blok) >= haftalik and blok_saati(grup) + blok_saati(n_blok) <= haftalik:
                # Önceki hafta saatini doldurmuş, satır sonrakini tamamlıyor: Beden
                # Eğitimi 6 "15. Hafta" (2 saat) → etiketsiz BES.6.3.2 (2) → "16.
                # Hafta" (saat hücresi boş). Aynı saat DEĞERİ ("2" = "2") birleşik
                # hücre sanılıp satır önceki haftaya yazılıyordu.
                hedef = baslar[n]
            elif sc is not None and saat(grup[0]) and veri[grup[0]][sc] == veri[p][sc]:
                hedef = baslar[p]
        for k in range(i, j + 1):
            out[k] = serit_hedefi if (k in seritler and serit_hedefi) else hedef
        i = j + 1
    return out


def oku(yol: str, ogretim_yili_bas: int = 2026) -> list[dict]:
    out = []
    for ad, grid, koken in sayfalar(yol):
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
        # İmza bloğu ("ARAPÇA ÖĞRETMENİ", "Zümre Başkanı", "U Y G U N D U R",
        # "OKUL MÜDÜRÜ", nokta ve tarih yer tutucusu) hafta satırı değildir;
        # etiketsiz satır olarak son haftaya ekleniyor, "Zümre Başkanı" saat
        # sütununa birleşik olduğu için o haftanın saatine giriyordu (Arapça 8).
        satir_nolari = [i for i in range(hdr + 1, len(grid)) if hc < len(grid[i]) and not imza_satiri(grid[i])]
        veri = [grid[i] for i in satir_nolari]
        sc0 = (roller.get("saat") or [None])[0]
        saat_kokleri = [koken.get((i, sc0), (i, sc0)) if sc0 is not None else None for i in satir_nolari]
        baslar = etiketsizleri_yerlestir(veri, geri_giden_tarihler(veri, hc, [
            hafta_baslangici(s[hc], ogretim_yili_bas) for s in veri]), hc, roller.get("saat", []), saat_kokleri)
        meb_satirlari = []
        onceki_no = None
        for satir_no, satir, bas in zip(satir_nolari, veri, baslar):
            # Ders saati hücreleri, birleşik hücrenin kökeniyle: haftanın
            # saati satırlardan bir kez sayılarak kurulur (bkz.
            # plan_denetimi.excel_haftalari). Şerit satırında da saat yazılı
            # olabilir (ÇYDEM 8 "ORIENTATION" haftası: 5 saat).
            saat_hucreleri = [[list(koken.get((satir_no, c), (satir_no, c))), satir[c].strip()]
                              for c in roller.get("saat", []) if c < len(satir) and satir[c].strip()]
            # MEB'in fazladan satırı: hafta numarası öncekini tekrarlıyor, etiketi
            # öncekinden FARKLI ve tarihi pazartesi değil (Müzik 1-2-5-6: "14.
            # Hafta: 21-25 Aralık"tan sonra "14. Hafta: 15-19 Aralık", içerik 5.
            # sınıftan kopya "MÜZ. 5.1.6"). Karşılaştırmaya girmez, ayrıca
            # raporlanır. Aynı etiketli satırlar (hafta birden çok satıra
            # bölünmüş: Türkçe "32. Hafta: 20-21 Mayıs") bundan etkilenmez.
            etiket = " ".join(satir[hc].split())
            no = re.search(r"(\d{1,2})\s*\.\s*hafta", kucuk(etiket))
            if no:
                gun = etiket_tarihi(etiket, ogretim_yili_bas)
                if (onceki_no and int(no.group(1)) == onceki_no[0] and etiket != onceki_no[1]
                        and gun and gun.weekday() != 0):
                    meb_satirlari.append(etiket)
                    continue
                onceki_no = (int(no.group(1)), etiket)
            # Bayram / "OKUL TEMELLİ PLANLAMA*" şeridi: bütün sütunlara
            # birleşik tek metin. Kazanım metni değil, haftanın işaretidir.
            rol_degerleri = [satir[c].strip() for rol, cs in roller.items() if rol != "hafta"
                             for c in cs if c < len(satir) and satir[c].strip()]
            # Baskın metin en az üç sütunda ve dolu sütunların yarısından
            # fazlasında; ders saati gibi tek bir sütun farklı olabilir.
            baskin = max(set(rol_degerleri), key=rol_degerleri.count) if rol_degerleri else ""
            serit = (rol_degerleri.count(baskin) >= 3 and rol_degerleri.count(baskin) * 2 > len(rol_degerleri)
                     and not _KOD_BUL.search(baskin))
            if serit:
                rol_degerleri = [baskin]
            if not bas:
                continue
            if serit:
                haftalar.append({"bas": bas, "etiket": " ".join(satir[hc].split()), "tema": "",
                                 "konu": "", "saat": "", "metin": "", "kodlar": [], "adimlar": [],
                                 "serit": " ".join(rol_degerleri[0].split()),
                                 "saat_hucreleri": [h for h in saat_hucreleri
                                                    if " ".join(h[1].split()) != " ".join(baskin.split())]})
                continue

            def al(rol):
                parcalar = []
                for c in roller.get(rol, []):
                    v = satir[c].strip() if c < len(satir) else ""
                    # Excel'in denetim karakteri kaçışı ("dönüş_x0002_türür") MEB metni değildir.
                    v = re.sub(r"_x[0-9A-Fa-f]{4}_", "", v)
                    # "MAT. 1.3.4." -> "MAT.1.3.4." (MEB yazımı, Matematik 1)
                    v = re.sub(r"(?<![\w.])([A-ZÇĞİÖŞÜ]{2,6})\.[ \t]+(?=\d{1,2}\.\d{1,2}\.\d)", r"\1.", v)
                    # "TT 7.9.1. Yapay zekâ…" (nokta yerine boşluk, Teknoloji ve Tasarım 7)
                    v = re.sub(r"(?<![\w.])([A-ZÇĞİÖŞÜ]{2,5}) (?=\d{1,2}\.\d{1,2}\.\d{1,2}\.)", r"\1.", v)
                    # Eski TDE 12: "A.1. 7. Şiirde…" -> "A.1.7."
                    v = re.sub(r"(?<![\w.])([A-ZÇ])\.(\d{1,2})\.[ \t]+(\d{1,2})\.?(?=[ \t]*[A-ZÇĞİÖŞÜ“\"])",
                               r"\1.\2.\3.", v)
                    # "ENG5.7.R 3. Students…" (harf ile numara arası boşluk) -> "ENG5.7.R3."
                    v = re.sub(r"(?<![\w.])([A-Z]{2,4}\.?\d{1,2}\.\d{1,2}\.[A-Z]{1,3})\s+(\d{1,2})\.(?=\s)", r"\1\2.", v)
                    # "A.3  2. Metnin…" (ortadaki nokta yok): A.3.2 kod sayılmıyor,
                    # kod denetimi kaybı göremiyordu.
                    v = "\n".join(re.sub(r"^(\s*)([A-ZÇ])\.(\d{1,2})\s+(\d{1,2})\.(?=\s+[A-ZÇĞİÖŞÜ])",
                                         r"\1\2.\3.\4.", s) for s in v.split("\n"))
                    if v and v not in parcalar:
                        parcalar.append(v)
                return "\n".join(parcalar)
            cikti, surec = al("cikti"), al("surec")
            # Kazanım hücresi süreç sütununa YATAY birleşikse (TDE 12: F:G)
            # açılan tablo aynı metni iki sütuna koyar; bir kez sayılır.
            # Önce "SÖZLÜ İLETİŞİM KAZANIMLARI", "A.4.15.Metinlerden …" iki
            # kez sayılıp pakette eksik görünüyordu.
            if surec and gevsek(surec) == gevsek(cikti):
                surec = ""
            # Süreç hücresine yazılmış farklılaştırma (SBL/FL): "Zenginleştirme:
            # …" sonrası ve "*" ile başlayan satırlar kazanım metni değildir;
            # ayrı karşılaştırılır (pakette `differentiation`).
            fark = []
            for ad_, t in (("cikti", cikti), ("surec", surec)):
                m = re.search(r"(Zenginle[sş]tirme|Destekleme)\s*\d*\s*:", t, re.I)
                if m:
                    fark.append(t[m.start():])
                    t = t[:m.start()]
                kalan, yildizda = [], False
                for s in t.split("\n"):
                    if re.match(r"^\s*\*\s*\S", s):
                        yildizda = True
                    elif not s.strip() or re.match(r"^\s*[a-zçğıöşü]\)", s):
                        yildizda = False
                    # Satır içinde başlayan yıldızlı uygulama (Fizik FL):
                    # "… değerlendirir. *Öğrenciler … paylaşabilir."
                    m_ic = None if yildizda else re.search(r"\s\*(?=[A-ZÇĞİÖŞÜ])", s)
                    if m_ic:
                        fark.append(s[m_ic.start():])
                        s = s[:m_ic.start()]
                    (fark if yildizda else kalan).append(s)
                if ad_ == "cikti":
                    cikti = "\n".join(kalan)
                else:
                    surec = "\n".join(kalan)
            metin = "\n".join(x for x in (cikti, surec) if x)
            # Kazanım kodu YALNIZCA kazanım sütunundan okunur. Süreç
            # sütunundaki kod bir süreç bileşenidir (TDE: "a) TDE2.2.1.
            # Ön bilgilerle bağlantı kurar."), ayrı kazanım değildir.
            # İstisna: süreç hücresinde satır başında " – başlık" ile açılan
            # kod bir kazanım BLOĞUDUR (Almanca 7: kazanım hücresinde MEB
            # "DE.7.1.H1.1." kodunu yazmamış, süreç hücresi onu adımlarıyla
            # "DE.7.1.H1.1. – Vorbereitung auf das Hör- …" diye açıyor).
            kodlar = []
            for m in (list(_KOD_BUL.finditer(cikti)) + list(_ONEKSIZ_KOD.finditer(cikti))
                      + list(_SUREC_BLOGU.finditer(surec))):
                k = m.group(1)
                if not _BILESEN.match(k) and k not in kodlar:
                    kodlar.append(k)

            def adimlara(t, koddan_bol):
                # Koda bitişik madde: Biyoloji 10 "BİY.10.1.7.b) Hücresel…".
                t = re.sub(rf"(?<![\w.])({KOD})\.(?=[a-zçğıöşü]\)\s)", r"\1.\n", t)
                parcalar = _AYIRICI.split(t) if koddan_bol else [t]
                out = []
                for parca in parcalar:
                    # "b)Birimleri" (boşluksuz) da maddedir (Fizik 9); "f )"
                    # (harfle parantez arası boşluk, İnkılap 12) da.
                    _, a = _adimlara_bol("\n" + re.sub(r"(?<=\S)[ \t]+([a-zçğıöşü])[ \t]?\)(?:[ \t]|(?=[A-ZÇĞİÖŞÜ]))",
                                                       "\n" + SATIR_ICI + r"\1) ", parca),
                                         ilk_serbest=True)
                    # Süreç hücresinin sonunda bir sonraki kazanımın çıplak kodu
                    # kalabilir ("… değerlendirir. MAT.5.4.1."); adımın parçası değil.
                    # TDE'de sonraki kazanımın resmî adıyla birlikte gelir
                    # ("… sürdürür. TDE2.2. Anlam Oluşturabilme").
                    # Almanca: "… Inhalt. DE.5.1.H1.2. – Informationen …".
                    # Kod ile tire bitişik de olabilir: "… besteht. DE.6.2.SP3.1.– Vorbereitung …".
                    # Sonraki kazanımın açıklama cümlesi de yapışabilir: Matematik 8
                    # "… girilmez. M.8.2.2.1. Bu sınıf düzeyinde … yer verilir."
                    out.extend(re.sub(rf"\s+(?:{KOD})\.?(?:\s*[–-]?\s*[A-ZÇĞİÖŞÜ][^.•\n]*\.?)?\s*$", "", x)
                               for x in a)
                # İçi boş madde adım değildir: Almanca 6 "a) a) Die Schüler…"
                # (MEB işareti iki kez yazmış) boş "a) " + adım okunuyordu.
                return [x for x in out if re.sub(r"^\s*[a-zçğıöşü]\)\s*", "", x).strip()]
            # Kazanım hücresi koddan bölünmüş bloklar: [kod, adımlar]. MEB
            # haftayı iki satıra bölüp aynı kazanımı aynı adımlarla iki satırda
            # yazabiliyor (Türkçe 6); hafta birleştirilirken bir kez sayılır.
            bloklar = []
            kod_yerleri = list(_AYIRICI.finditer(cikti))
            if not kod_yerleri or cikti[: kod_yerleri[0].start()].strip():
                bas_metni = cikti[: kod_yerleri[0].start()] if kod_yerleri else cikti
                bloklar.append(["", adimlara(bas_metni, False), bas_metni])
            for i, m in enumerate(kod_yerleri):
                bitis = kod_yerleri[i + 1].start() if i + 1 < len(kod_yerleri) else len(cikti)
                bloklar.append([m.group(0).strip().rstrip("."), adimlara(cikti[m.end(): bitis], False),
                                cikti[m.start(): bitis]])
            surec_adimlari = adimlara(surec, False)
            adimlar = [a for _, b, _ in bloklar for a in b] + surec_adimlari
            # `hucreler`: birleşik hücre haftanın her satırına kopyalanır; aynı
            # hücreler bir kez sayılmalı (bkz. plan_denetimi.excel_haftalari).
            haftalar.append({"bas": bas, "etiket": " ".join(satir[hc].split()),
                             "tema": al("tema"), "konu": al("konu"), "saat": al("saat"),
                             "saat_hucreleri": saat_hucreleri,
                             "metin": metin, "kodlar": kodlar, "adimlar": adimlar,
                             "bloklar": bloklar, "surec_adimlari": surec_adimlari, "surec_metni": surec,
                             "hucreler": [(rol, c, satir[c]) for rol in ("cikti", "surec")
                                          for c in roller.get(rol, []) if c < len(satir) and satir[c].strip()],
                             "fark": "\n".join(fark)})
        out.append({"sayfa": ad, "sinif": sinif_bul(ad, yol), "haftalar": haftalar,
                    "meb_satirlari": meb_satirlari})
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
