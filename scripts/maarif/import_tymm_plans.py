"""
SınıfCepte - MEB TYMM resmî taslak yıllık planlarını ham kayda çevirir.

    python scripts/maarif/import_tymm_plans.py

`fetch_tymm_plans.py` ile indirilen Excel planlarını okur. Bu planlar
MEB'in resmî haftalık dağılımını içerir; boru hattının 9-12. sınıf için
ihtiyaç duyduğu gerçek veri budur.

İki farklı sayfa düzeni destekleniyor:

  A) Yeni Maarif düzeni (dosyaların çoğu) - iki satırlık birleşik başlık:
     SÜRE | ÜNİTE/TEMA - İÇERİK ÇERÇEVESİ | ÖĞRENME ÇIKTILARI VE SÜREÇ
     BİLEŞENLERİ | ÖĞRENME KANITLARI | PROGRAMLAR ARASI BİLEŞENLER | ...
     alt başlıklar: AY | HAFTA | DERS SAATİ | ÜNİTE/TEMA | KONU |
     ÖĞRENME ÇIKTILARI | SÜREÇ BİLEŞENLERİ | ÖLÇME VE DEĞERLENDİRME |
     SDB | DEĞERLER | OKURYAZARLIK | BELİRLİ GÜN VE HAFTALAR | ...

  B) Klasik düzen (müzik 11-12): AY | HAFTA | DERS SAATİ | ÜNİTE | KONU |
     KAZANIM | KAZANIM AÇIKLAMASI | ...

Okul türü (Anadolu / Fen / Sosyal Bilimler Lisesi) dosya adından okunur ve
`publisher` alanına yazılır; böylece aynı sınıf-branşın farklı okul türü
planları birbirini ezmez.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import re
import sys
import unicodedata

# Windows konsolu cp1254'tür; Türkçe dosya adları yazdırılırken çökmesin.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from academic_calendar import MAX_WEEKS, build_calendar  # noqa: E402
import eski_tde  # noqa: E402
from outcome_parts import find_code_positions, parse_outcomes, split_steps  # noqa: E402
from turkish_text import fold  # noqa: E402

try:
    import openpyxl
except ImportError:  # pragma: no cover
    print("HATA: openpyxl gerekli.  pip install openpyxl")
    raise SystemExit(1)

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
# Ham kaynaklar uygulama paketine girmesin diye assets/ dışında tutulur.
DEFAULT_DIR = os.path.join(REPO_ROOT, "data_sources", "tymm_plans")
DEFAULT_OUTPUT = os.path.join(REPO_ROOT, "data_sources", "tymm_plan_raw.json")

# Okul türü etiketleri; publisher alanında ayırt edici olarak kullanılır.
# Aranan metinler fold() ile ASCII'ye indirgendiği için ipuçları da ASCII.
SCHOOL_TYPES = [
    (("sosyal bilimler lisesi",), "Sosyal Bilimler Lisesi"),
    (("fen lisesi", "fen bilimler lisesi", "fen bilimleri lisesi", "f.l."), "Fen Lisesi"),
    (("anadolu lisesi",), "Anadolu Lisesi"),
]

COURSE_NAMES = {
    "beden-egitimi-ve-spor-dersi": "Beden Eğitimi ve Spor",

    # MEB Eylül 2026'da ilkokul/ortaokul planlarini yayimladi. Klasor
    # adlari damga tasiyor (`_20260903_120014_364`); slug eslesmesi
    # damgasiz on ek uzerinden yapilir (bkz. `_slug_kok`).
    "beden-egitimi-ve-oyun-dersi": "Beden Eğitimi ve Oyun",
    "bilisim-teknolojileri-ve-yazilim-dersi": "Bilişim Teknolojileri ve Yazılım",
    # Coklu Yabanci Dil Egitim Modeli (CYDEM) SECILMIS okullarda
    # okutuluyor; normal ortaokulda bu ders yok. Ad ayirt edilmezse
    # ogretmen listede "Almanca" gorup kendi okulunda olmayan bir
    # dersi arar.
    "coklu-yabanci-dil-egitim-modeli-almanca-dersi":
        "Almanca (Çoklu Yabancı Dil)",
    "coklu-yabanci-dil-egitim-modeli-ingilizce":
        "İngilizce (Çoklu Yabancı Dil)",
    "fen-bilimleri-dersi": "Fen Bilimleri",
    "hayat-bilgisi-dersi": "Hayat Bilgisi",
    "ilkokul-matematik-dersi": "Matematik",
    "ilkokul-turkce-dersi": "Türkçe",
    "ilkokul-turkce-dersi-ada-yayinlari-ders-kitabi-yillik-plani": "Türkçe",
    "ingilizce-dersi": "İngilizce",
    # MEB BU ADLA YANLIŞ DOSYAYI YAYIMLAMIŞ.
    #
    # `insan-haklarivatandaslik-ve-demokrasi-dersi.zip` içindeki Excel'in
    # adı "İNSAN HAKLARI, VATANDAŞLIK VE DEMOKRASİ (4. SINIF)" ama
    # içeriği baştan sona Beden Eğitimi ve Oyun: sayfalar 1-4. sınıf,
    # kazanımlar BEO.1.1.1…, temalar "HAREKET EDİYORUM", ders saati 5.
    #
    # Dosya adına güvenilince 140 kayıt "İnsan Hakları" adıyla ikinci kez
    # yazılıyordu: BEDEN_OYUN ile birebir aynı 140 kayıt (%100 eşleşme
    # ölçüldü). Öğretmen "İnsan Hakları" seçince beden eğitimi planı
    # alıyordu.
    #
    # Ders GERÇEK içeriğine eşlenir; böylece BEDEN_OYUN ile aynı kovaya
    # düşüp tekilleşir. MEB gerçek İnsan Hakları çerçeve planını
    # yayımladığında bu satır geri alınır. İçerik UYDURULMAZ: plan
    # yoksa ders pakette görünmez.
    "insan-haklarivatandaslik-ve-demokrasi-dersi": "Beden Eğitimi ve Oyun",
    "ortaokul-matematik-dersi": "Matematik",
    "ortaokul-teknoloji-ve-tasarim-dersi": "Teknoloji ve Tasarım",
    "ortaokul-turkce-dersi": "Türkçe",
    "sosyal-bilgiler-dersi": "Sosyal Bilgiler",
    "tc-inkilap-tarihi-ve-ataturkculuk-dersi":
        "T.C. İnkılap Tarihi ve Atatürkçülük",

    "biyoloji-dersi": "Biyoloji",
    "cografya-dersi": "Coğrafya",
    "felsefe-dersi": "Felsefe",
    "fizik-dersi": "Fizik",
    "gorsel-sanatlar-dersi": "Görsel Sanatlar",
    "kimya-dersi": "Kimya",
    "matematik-dersi": "Matematik",
    "muzik-dersi": "Müzik",
    "tarih-dersi": "Tarih",
    "turk-dili-ve-edebiyati-dersi": "Türk Dili ve Edebiyatı",

    # DÖGM çerçeve yıllık planlarının klasör adları (dogm.meb.gov.tr).
    # Bu dersler TYMM portalında YOKTUR; İmam Hatip ve din dersleri
    # yalnızca Din Öğretimi Genel Müdürlüğü tarafından yayımlanır.
    "KuraniKerim": "Kur'an-ı Kerim",
    "PeygamberimizinHayati": "Peygamberimizin Hayatı",
    "TemelDiniBilgiler": "Temel Dinî Bilgiler",
    "KuranAnlamDunyasi": "Kur'an'ın Anlam Dünyası",
    "Arapca": "Arapça",
    "DKAB": "Din Kültürü ve Ahlak Bilgisi",
    "AihlMeslek": "AİHL Meslek Dersleri",
}

# AİHL meslek dersleri tek klasörde toplanır; gerçek ders adı dosya
# adındadır ('...aihl_fikih10_TYMM.xlsx' -> Fıkıh).
AIHL_SUBJECTS = [
    ("dinlertarihi", "Dinler Tarihi"),
    ("mesleki_arapca", "Mesleki Arapça"),
    ("fikih", "Fıkıh"),
    ("hadis", "Hadis"),
    ("tefsir", "Tefsir"),
    ("kelam", "Kelam"),
    ("akaid", "Akaid"),
    ("siyer", "Siyer"),
    ("hitabet", "Hitabet ve Mesleki Uygulama"),
    ("islamkulturmedeniyeti", "İslam Kültür ve Medeniyeti"),
    ("islam kultur", "İslam Kültür ve Medeniyeti"),
    ("kuran", "Kur'an-ı Kerim"),
    ("arapca", "Arapça"),
    ("temeldinibilgiler", "Temel Dinî Bilgiler"),
]

# Sekme adından okunan, dosya klasöründen farklı olabilecek dersler.
# Anahtarlar fold() çıktısıyla karşılaştırılır (ASCII, küçük harf).
SHEET_SUBJECT_OVERRIDES = [
    # MEB 9 Eylül 2026'da İHVD arşivine gerçek "4.SINIF İHVD" sayfasını
    # ekledi; arşivin geri kalanı hâlâ Beden Eğitimi ve Oyun sayfaları.
    # Sayfa adı klasör eşlemesinden önce gelir.
    ("ihvd", "İnsan Hakları, Vatandaşlık ve Demokrasi"),
    ("inkilap", "T.C. İnkılap Tarihi ve Atatürkçülük"),
    ("mantik", "Mantık"),
    ("psikoloji", "Psikoloji"),
    ("psiokoloji", "Psikoloji"),  # kaynak dosya adındaki yazım hatası
    ("sosyoloji", "Sosyoloji"),
    ("sbc", "Sosyal Bilim Çalışmaları"),
    ("scb", "Sosyal Bilim Çalışmaları"),
]


# Bir kazanım metni bu uzunluğu aşıyorsa sonraki haftalara TAŞINMAZ:
# o kadar uzun bir hücre tek haftanın içeriği değil, ünitenin tamamının
# kazanım listesidir.
# 400'dü: 379 karakterlik ünite blokları (Mesleki Arapça) eşiğin altında
# kalıp olduğu gibi 5 haftaya kopyalanıyordu.
MAX_CARRIED_OUTCOME = 260


def clean(value) -> str:
    if value is None:
        return ""
    # MEB'in bazı hücreleri AYRIŞMIŞ Unicode (NFD) taşıyor: "ü" = "u" +
    # U+0308. Görünüşte aynı iki kelime ("çözümler") karşılaştırmada farklı
    # çıkıyor, bazı PDF yazı tiplerinde ise nokta ayrı basılabiliyor
    # (Tarih 11). Her metin birleşik biçime (NFC) çevrilir.
    metin = unicodedata.normalize("NFC", str(value))
    # Excel'in kodladığı denetim karakteri: "dönüş_x0002_türür" (yumuşak
    # tire artığı). Metne aynen geçip plana basılıyordu (Matematik 2).
    metin = re.sub(r"_x[0-9A-Fa-f]{4}_", "", metin).replace("­", "")
    # Önek ile numara arasında boşluk: "MAT. 1.3.4." (Matematik 1). Kod
    # tanınmıyor, "MAT." bir önceki kazanımın sonuna yapışıyordu.
    metin = re.sub(r"(?<![\w.])([A-ZÇĞİÖŞÜ]{2,6})\.[ \t]+(?=\d{1,2}\.\d{1,2}\.\d)", r"\1.", metin)
    # Eski TDE 12: "A.1. 7. Şiirde…", "A.2. 1. Metinde…" -> "A.1.7.", "A.2.1."
    # Kod tanınmıyor, kazanımlar bir öncekinin metnine yapışıyordu.
    # "A.2. 11 Metinde…" (son nokta da yok) aynı kalıp.
    metin = re.sub(r"(?<![\w.])([A-ZÇ])\.(\d{1,2})\.[ \t]+(\d{1,2})\.?(?=[ \t]*[A-ZÇĞİÖŞÜ“\"])", r"\1.\2.\3.", metin)
    # Yabancı dil "ENG5.7.R 3. Students…" (İngilizce 5): harf ile numara
    # arasında boşluk; kod "ENG5.7.R" diye kesilip plana yanlış basılıyordu.
    metin = re.sub(r"(?<![\w.])([A-ZÇĞİÖŞÜ]{2,4}\.?\d{1,2}\.\d{1,2}\.[A-Z]{1,3})[ \t]+(\d{1,2})\.(?=[ \t])",
                   r"\1\2.", metin)
    # "A.3  2. Metnin türünün…" (TDE 12, ortadaki nokta da yok): A.3.2 hiç
    # tanınmıyor, metni A.3.1'in sonuna yapışıyordu. Yalnız satır başında.
    metin = re.sub(r"(?m)^([ \t]*)([A-ZÇ])\.(\d{1,2})[ \t]+(\d{1,2})\.(?=[ \t]+[A-ZÇĞİÖŞÜ])", r"\1\2.\3.\4.", metin)
    return re.sub(r"[ \t]+", " ", metin).replace("\xa0", " ").strip()


def flatten(value) -> str:
    """Hücre içi satır sonlarını tek boşluğa indirger."""
    return re.sub(r"\s+", " ", clean(value)).strip()


class _GridSheet:
    """Birleşik hücreleri AÇILMIŞ bir sayfayı openpyxl arayüzüyle sunar.

    `read_sheet` yalnızca `iter_rows(values_only=True)` kullanıyor.

    BİRLEŞİK HÜCRELER AÇILIR (7 Kasım 2026). Önce kitap `read_only`
    açılıyordu; o kipte birleşik aralık bilgisi yoktur, birden çok
    haftaya yayılan kazanım yalnız ilk haftada görünür, sonrakiler boş
    gelir. Boşluk "bir önceki haftayı taşı" diye doldurulunca MEB'in
    gerçekten boş bıraktığı haftalar da (Okul Temelli Planlama haftası,
    tema sonu) bir önceki kazanımla doldu: 221 planın 140'ında OTP
    haftası kaybolmuştu. Birleşik aralık MEB'in kastıdır; açılınca
    taşımaya gerek kalmaz.
    """

    def __init__(self, grid: list[list], birlesik_kok: dict | None = None):
        self._grid = grid
        # (satır, sütun) -> birleşik aralığın sol üst hücresi. Etiketsiz
        # satırın hangi haftaya ait olduğu ders saati hücresinin hangi
        # satırla birleşik olduğundan okunur (bkz. _etiketsiz_kararlari).
        self.birlesik_kok = birlesik_kok or {}

    def iter_rows(self, max_row=None, values_only=True):
        son = len(self._grid) if max_row is None else min(max_row, len(self._grid))
        for i in range(son):
            yield tuple(self._grid[i])


def _xlsx_grid(ws) -> tuple[list[list], dict]:
    grid = [[c.value for c in row] for row in ws.iter_rows()]
    kok: dict[tuple[int, int], tuple[int, int]] = {}
    for rng in ws.merged_cells.ranges:
        deger = ws.cell(rng.min_row, rng.min_col).value
        for r in range(rng.min_row - 1, min(rng.max_row, len(grid))):
            satir = grid[r]
            for c in range(rng.min_col - 1, min(rng.max_col, len(satir))):
                satir[c] = deger
                kok[(r, c)] = (rng.min_row - 1, rng.min_col - 1)
    return grid, kok


class _XlsxBook:
    def __init__(self, path):
        self._book = openpyxl.load_workbook(path, data_only=True)
        self.sheetnames = list(self._book.sheetnames)

    def __getitem__(self, name):
        return _GridSheet(*_xlsx_grid(self._book[name]))

    def close(self):
        self._book.close()


class _XlsBook:
    """xlrd kitabini openpyxl arayuzuyle sunar (birleşik hücreler açık)."""

    def __init__(self, path):
        import xlrd  # yalnizca .xls varsa gerekir
        self._book = xlrd.open_workbook(path, formatting_info=True)
        self.sheetnames = list(self._book.sheet_names())

    def __getitem__(self, name):
        sh = self._book.sheet_by_name(name)

        def deger(i, j):
            # .xls sayıyı kayan noktalı saklar: MEB'in yazdığı "1" ders saati
            # "1.0" diye basılıyordu (Görsel Sanatlar 1-8).
            h = sh.cell(i, j)
            if h.ctype == 2 and float(h.value).is_integer():
                return int(h.value)
            return h.value

        grid = [[deger(i, j) for j in range(sh.ncols)] for i in range(sh.nrows)]
        kok: dict[tuple[int, int], tuple[int, int]] = {}
        for r0, r1, c0, c1 in sh.merged_cells:
            deger = grid[r0][c0]
            for r in range(r0, r1):
                for c in range(c0, c1):
                    grid[r][c] = deger
                    kok[(r, c)] = (r0, c0)
        return _GridSheet(grid, kok)

    def close(self):
        self._book.release_resources()


def open_plan_workbook(path: str):
    """Plan dosyasini acar; .xls ve .xlsx ikisini de destekler.

    MEB bazi dersleri hala eski .xls biciminde yayimliyor (Gorsel
    Sanatlar). openpyxl bu bicimi acmadigi icin o dosya TAMAMEN
    dusuyordu — sekiz sinifin plani birden.
    """
    if path.lower().endswith(".xls"):
        return _XlsBook(path)
    return _XlsxBook(path)


def detect_school_type(filename: str) -> str:
    """Dosya adindan okul turu (Anadolu / Fen / Sosyal Bilimler Lisesi).

    Bulunamazsa BOS doner. Once "MEB Yayınları" donuyordu ve bu bir
    okul turu degil, "bilinmiyor" demekti; kaynak alaniyla karisip
    Maarif rozetinin yanlis basilmasina yol aciyordu (olcum: 89 ders
    rozet almasi gerekirken almiyordu).

    Kaynak bilgisi artik ayri alanda: bkz. `source`.
    """
    lowered = fold(filename)
    for needles, label in SCHOOL_TYPES:
        if any(n in lowered for n in needles):
            return label
    return ""


# Sosyal bilimler lisesi seçmeli dersleri ('SBÇ 1/2/3', 'Sosyoloji 1')
# sınıf yerine seviye numarası taşır. MEB bunları 11. sınıfta okutur.
SOCIAL_SCIENCE_ELECTIVE_GRADE = 11


def detect_grade(sheet_name: str, filename: str = "") -> int | None:
    """Sınıf seviyesini sekme adından, olmazsa dosya adından çıkarır.

    TYMM planlarında sekme '10. SINIF' gibidir. DÖGM çerçeve planlarında
    ise tek sekme vardır ve adı 'Sayfa1'dir; sınıf bilgisi dosya adında
    saklıdır ('2026-2027kuran5_TYMM.xlsx', '2026-2027dkab10_TYMM.xlsx').
    """
    text = clean(sheet_name)
    match = re.search(r"(\d{1,2})\s*\.?\s*SINIF", text, re.IGNORECASE)
    if match:
        grade = int(match.group(1))
        return grade if 1 <= grade <= 12 else None
    if re.search(r"hazırlık|hazirlik", text, re.IGNORECASE):
        return None  # hazırlık sınıfı 1-12 dışında; atlanır

    # 'SBÇ 1/2/3' (Sosyal Bilim Çalışmaları) ve 'Sosyoloji 1' gibi
    # sekmelerdeki sayı SINIF DEĞİL ders seviyesidir; bu dersler sosyal
    # bilimler liselerinde okutulur. Sayıyı sınıf sanmak 1., 2., 3. sınıf
    # kayıtları üretiyordu.
    folded_sheet = fold(text)
    if re.match(r"^(sbc|scb|sosyoloji|psikoloji|mantik)\b", folded_sheet):
        return SOCIAL_SCIENCE_ELECTIVE_GRADE

    # MEB'in Eylul 2026 ilkokul/ortaokul dosyalarinda sekme adi
    # "FEN BILIMLERI 3 (TYMM)", "MUZIK-1 (TYMM)", "TURKCE 5 CERCEVE..."
    # bicimindedir; "SINIF" sozcugu gecmez. Bu sayfalar SESSIZCE
    # dusuyordu (Fen Bilimleri hic gelmedi, Turkce'nin 22 kaydi geldi).
    #
    # Sayi DERS ADINA BITISIK aranir; serbest gezen sayi ders numarasi
    # olabiliyor ("SBC 2"). Yukaridaki seceli ders kontrolu zaten
    # onden calistigi icin o durumlar buraya hic ulasmaz.
    # "Sayfa1" / "Sheet1" adsiz sekmedir; sondaki sayi SEKME numarasi,
    # sinif DEGIL. Once 1. sinif sanilip dosyanin tamami oraya
    # yaziliyordu. Kademe dosya adindan okunmali (asagida).
    if re.match(r"^(sayfa|sheet|tablo)\s*\d*$", folded_sheet):
        pass
    else:
        # "FEN BILIMLERI 3 (TYMM)", "MUZIK-1", "BTY_5", "TEK-TAS 7":
        # ders adi/kisaltmasi + kademe. Ayirici bosluk, tire veya alt
        # cizgi olabilir.
        ders_bitisik = re.match(
            r"^([a-z][a-z .'_-]{1,}?)[\s_-]*(\d{1,2})(?![0-9])", folded_sheet
        )
        if ders_bitisik:
            grade = int(ders_bitisik.group(2))
            if 1 <= grade <= 12:
                return grade

    if filename:
        name = fold(filename)
        # Yıl önekini ('2026-2027') at, kalanında sınıf numarasını ara.
        name = re.sub(r"20\d{2}\s*[-_]\s*20\d{2}", " ", name)
        if re.search(r"hazirlik", name):
            return None
        # Kopya numarasını at: 'PSIOKOLOJI DERSI (3) - Kopya' -> (3) sınıf değil.
        name = re.sub(r"\(\s*\d+\s*\)", " ", name)

        # Sınıf numarası yalnızca bir DERS ADINA bitişikse güvenilirdir
        # ('kuran5', 'dkab10', 'fikih10', 'arapca_5_iho'). Serbest gezen
        # sayılar ders numarasıdır, sınıf değil: 'SBÇ 2' / 'SBÇ 3'
        # 2. ve 3. sınıf sanılıyordu.
        match = re.search(r"[a-z]{3,}[_\s-]?(\d{1,2})(?![0-9])", name)
        if match:
            grade = int(match.group(1))
            if 1 <= grade <= 12:
                return grade
    return None


# Klasor adindaki MEB damgasi: "..._20260903_120014_364"
_DAMGA = re.compile(r"[-_]?\d{8}[-_]\d{6}[-_]\d+$")
# Ad kuyrugu: "...-dersi-yillik-planlar" / "...-taslak-yillik-planlar"
_AD_KUYRUGU = re.compile(
    r"[-_](taslak[-_])?(cerceve[-_])?yillik[-_]plan(lar|i)?$"
)


def _slug_kok(course_slug: str) -> str:
    """Klasor adindan damgayi ve plan kuyrugunu atar.

    MEB dosyalari `_20260903_120014_364` damgasi tasiyor ve bu damga
    her yayinda degisiyor. Slug'i damgayla eslestirseydik MEB dosyayi
    her guncelledigi vakit ders adi bozulurdu.
    """
    kok = _DAMGA.sub("", course_slug)
    onceki = None
    while kok != onceki:
        onceki = kok
        kok = _AD_KUYRUGU.sub("", kok)
    return kok


def detect_subject(course_slug: str, sheet_name: str, filename: str) -> str:
    haystack = fold(f"{sheet_name} {filename}")
    for needle, name in SHEET_SUBJECT_OVERRIDES:
        if needle in haystack:
            return name
    # AİHL meslek dersleri tek klasörde; ders adı dosya adından okunur.
    if course_slug == "AihlMeslek":
        for needle, name in AIHL_SUBJECTS:
            if needle in fold(filename):
                return name
    kok = _slug_kok(course_slug)
    bilinen = COURSE_NAMES.get(course_slug) or COURSE_NAMES.get(kok)
    if bilinen:
        return bilinen
    # Bilinmeyen ders: damgasiz kokten okunabilir bir ad uret. MEB yeni
    # bir ders yayimladiginda ad bozuk cikmasin diye; sozluge eklenene
    # kadar gecici olarak kullanilir.
    return kok.replace("-", " ").replace("_", " ").strip().title()


def detect_variant(sheet_name: str) -> str:
    """Sekme adındaki ders saati varyantını döner ('2 SAAT' / '4 SAAT').

    Coğrafya 11 ve 12'de aynı sınıfın iki ayrı haftalık planı var
    (haftada 2 saat ve 4 saat okutulan gruplar). Varyant ayrılmazsa
    iki plan aynı hafta numarasına düşüp birbirini eziyor.
    """
    match = re.search(r"(\d+)\s*SAAT", clean(sheet_name), re.IGNORECASE)
    return f"{match.group(1)} Saat" if match else ""


# Hücredeki gün/ay bilgisini yakalar: '1. Hafta: 14-18 Eylül'
_MONTH_NAMES = {
    "ocak": 1, "subat": 2, "mart": 3, "nisan": 4, "mayis": 5, "haziran": 6,
    "temmuz": 7, "agustos": 8, "eylul": 9, "ekim": 10, "kasim": 11, "aralik": 12,
    # Yabanci dil planlari (CYDEM, Ingilizce) tarihleri INGILIZCE yazar.
    # Tarih eslesmesi etiketten guvenilir oldugu icin (tatil haftalari
    # kaymasin) bu adlar da taninmali.
    "january": 1, "february": 2, "march": 3, "april": 4, "may": 5,
    "june": 6, "july": 7, "august": 8, "september": 9, "october": 10,
    "november": 11, "december": 12,
    # CYDEM Almanca planlari (september/november ingilizceyle ayni).
    "januar": 1, "februar": 2, "marz": 3, "mai": 5, "juni": 6,
    "juli": 7, "oktober": 10, "dezember": 12,
    # Kısaltmalar (Almanca/İngilizce planlar: "28 SEP", "29 Mär")
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8,
    "sep": 9, "sept": 9, "okt": 10, "oct": 10, "nov": 11, "dez": 12, "dec": 12,
}
# Tam adlar önce: alternatifler soldan denenir ("mart" "mar"dan önce).
_AY_DESEN = (r"(ocak|subat|mart|nisan|mayis|haziran|temmuz|agustos|eylul|ekim|kasim|"
             r"aralik|january|february|march|april|may|june|july|august|september|"
             r"october|november|december|"
             r"januar|februar|marz|mai|juni|juli|oktober|dezember|"
             r"sept|sep|okt|oct|nov|dez|dec|jan|feb|mar|apr|aug|jun|jul)(?![a-z])")
# Sonda \b değil: "16-20 Kasım2026" (Türkçe 8, tatil şeridi) yıl bitişik
# yazılmış; şerit okunamayıp önceki ders haftasına ünite adı olarak düşüyordu.
_DAY_MONTH = re.compile(
    r"(\d{1,2})\.?\s*(?:-|–|\s)\s*(?:\d{1,2}\.?\s*)?" + _AY_DESEN
)


def _tarih_metni(value: str) -> str:
    """Tarih araması için: Almanca "März" -> "marz". `fold` ä'yı çevirmiyor;
    "15-19 März" okunamayıp etiket takvim haftası sanılıyor, Almanca'nın
    23. ve 24. haftası öncekilerle çakışıp düşüyordu."""
    return fold(clean(value)).replace("ä", "a")


def parse_week_label(value: str) -> int | None:
    """'1. Hafta:  14-18 Eylül' -> 1 (etiketteki ham numara)."""
    text = clean(value)
    if not text:
        return None
    match = re.match(r"\s*(\d{1,2})\s*\.?\s*(?:hafta|week)", text, re.IGNORECASE)
    if match:
        week = int(match.group(1))
        return week if 1 <= week <= MAX_WEEKS else None
    # Ingilizce planlarda sayi SONRA gelir: "Week 1: 14-18 September".
    # Turkce kalip ("1. Hafta") bunu yakalamiyordu ve CYDEM sayfalari
    # basliklari okunsa bile tek kayit uretmiyordu.
    match = re.match(r"\s*week\s*(\d{1,2})", text, re.IGNORECASE)
    if match:
        week = int(match.group(1))
        return week if 1 <= week <= MAX_WEEKS else None
    # Almanca: "1. Woche: 14.-18. September"
    match = re.match(r"\s*(\d{1,2})\s*\.?\s*woche", text, re.IGNORECASE)
    if match:
        week = int(match.group(1))
        return week if 1 <= week <= MAX_WEEKS else None
    return None


def parse_week_start(value: str) -> tuple[int, int] | None:
    """Hücredeki başlangıç gününü (gun, ay) olarak döner; yoksa None."""
    match = _DAY_MONTH.search(_tarih_metni(value))
    if not match:
        return None
    return int(match.group(1)), _MONTH_NAMES[match.group(2)]


_GUN_AY = re.compile(r"(\d{1,2})\.?\s*" + _AY_DESEN)


def _ikinci_hafta(value: str, date_index: dict | None) -> int | None:
    """İki haftayı tek etikette veren hücre: "8. Hafta 2-6 Kasım 9. Hafta
    9-13 Kasım" (Türkçe 8). İçerik İKİ haftaya da aittir; ikinci haftanın
    takvim numarası döner. Önce yalnız ilk haftaya yazılıyor, ikinci hafta
    (9-13 Kasım, 7-11 Haziran) planda boş kalıyordu."""
    if not date_index or len(re.findall(r"\d{1,2}\s*\.\s*(?:hafta|week)", clean(value), re.I)) < 2:
        return None
    gunler = list(_DAY_MONTH.finditer(_tarih_metni(value)))
    if len(gunler) < 2:
        return None
    m = gunler[-1]
    return date_index.get((int(m.group(1)), _MONTH_NAMES[m.group(2)]))


def _bitis_gunu(value: str) -> tuple[int, int] | None:
    """Hücredeki SON (gün, ay): '22 Eylül-2 Ekim' -> (2, 10)."""
    eslesmeler = list(_GUN_AY.finditer(_tarih_metni(value)))
    if not eslesmeler:
        return None
    m = eslesmeler[-1]
    return int(m.group(1)), _MONTH_NAMES[m.group(2)]


def parse_week(value: str, date_index: dict[tuple[int, int], int] | None = None) -> int | None:
    """Satırı TAKVİM hafta numarasına eşler.

    Öncelik tarihtedir. Sebebi: DÖGM çerçeve planları haftaları DERS
    haftası olarak numaralandırır (tatiller ayrı satırdır ve sayıya
    girmez), TYMM planları ise takvim haftası kullanır. İki kaynağın
    etiketleri aynı haftada farklı sayılar gösterir; ayrıca DÖGM'ün
    yazdığı tatil tarihleri MEB genelgesiyle birebir örtüşmeyebilir.
    Tarihten eşleyince her iki kaynak da aynı takvime oturur.
    """
    if date_index:
        start = parse_week_start(value)
        if start and start in date_index:
            return date_index[start]
    return parse_week_label(value)


# Satırın tarihi öğretim yılının dışında: blok hiçbir haftaya yazılmaz.
TAKVIM_DISI = -1


def _akademik_sira(gun_ay: tuple[int, int]) -> tuple[int, int]:
    """(gün, ay) -> öğretim yılı içindeki sıra (ağustos başta, temmuz sonda)."""
    gun, ay = gun_ay
    return (ay - 8) % 12, gun


def takvim_disinda(value: str, date_index: dict[tuple[int, int], int] | None) -> bool:
    """Hücrede tarih var ve öğretim yılı takviminin DIŞINDA mı?

    Böyle bir satırda parse_week etikete düşer. Etiket DERS haftasıdır
    (resmî planlar "36. Hafta: 14-18 Haziran" yazar), takvim haftası
    sanılırsa dolu bir haftaya (17-21 Mayıs) çarpar ve ilk gelen
    kazandığı için sessizce atılır. 39 haftalık takvimde 101 planın son
    iki haftası böyle kayboldu. Takvim kısa kalırsa artık uyarı çıkar.
    """
    if not date_index:
        return False
    start = parse_week_start(value)
    if not start or start in date_index:
        return False
    siralar = [_akademik_sira(k) for k in date_index]
    sira = _akademik_sira(start)
    return sira < min(siralar) or sira > max(siralar)



# Turkce beceri parcalarini ayiran isaret.
#
# Dort beceri (dinleme, okuma, konusma, yazma) tek hucrede degil ayri
# sutunlarda gelir ama birlestirildiginde 5900+ karakter olur ve tek
# blok sayilir. Bu isaret, _spread_long_outcomes'in parcalari
# ayirmasini saglar; boylece her hafta bir beceriyi gosterir.
BECERI_AYIRICI = "␟"  # gorunmez birim ayirici


def split_outcome_list(text: str) -> list[str]:
    # Beceri sutunlarindan gelen metin zaten parcalanmis halde
    # isaretlenmistir; kod tahminine gerek yok.
    if BECERI_AYIRICI in text:
        return [p.strip() for p in text.split(BECERI_AYIRICI) if p.strip()]
    """Tek hücreye sığdırılmış kazanım listesini parçalarına ayırır.

    Bazı çerçeve planlarda (Arapça) ünitenin TÜM kazanımları ünitenin ilk
    haftasına tek hücrede yazılır:

        "ARP.10.1.1. DİNLEME... 10.1.1.1. Akrabalar... 10.1.1.2. ..."

    Metin ~1900 karakterdir ve olduğu gibi gösterilince kart okunmaz.
    Kazanım kodlarının BAŞLADIĞI yerlerden bölüp her parçayı ayrı öğe
    yaparız.

    Bölme regex ile YAPILMAZ: '10.1.1.1.' kodunun içinde '1.1.1.' alt
    dizisi de bulunduğu için lookahead kodu ortadan kesiyordu. Bunun
    yerine kod konumları taranıp yalnızca gerçek başlangıçlar kullanılır.
    """
    if not text:
        return []

    # Kod deseni TEK yerde tanımlıdır (outcome_parts). Burada ikinci bir
    # kopya tutmak, 'MARP11.1.1' gibi son noktası olmayan kodların yalnızca
    # bir tarafta tanınmasına yol açıyordu: kayıtlar tek blok kalıp
    # haftalara bölünemiyor, aynı metin 5 hafta tekrar ediyordu.
    starts = [pos for pos, _ in find_code_positions(text)]

    if len(starts) < 2:
        return [text.strip()]

    parts: list[str] = []
    for index, begin in enumerate(starts):
        finish = starts[index + 1] if index + 1 < len(starts) else len(text)
        piece = text[begin:finish].strip()
        if piece:
            parts.append(piece)

    # Yalnızca başlık taşıyan kırıntıyı ('ARP.10.1.1. DİNLEME') bir
    # sonrakine iliştir; tek başına anlamlı bir hafta içeriği değildir.
    merged: list[str] = []
    for part in parts:
        if merged and len(part) < 30:
            merged[-1] = f"{merged[-1]} {part}"
        elif len(part) < 30 and len(merged) == 0:
            merged.append(part)
        else:
            merged.append(part)
    return merged or [text.strip()]


# Turkce planlarinda kazanimlarin dagildigi beceri sutunlari.
# Etiket, hucre icerigi birlestirilirken basa yazilir.
_BECERI_ALANLARI = {
    "skill_listen": "Dinleme/İzleme",
    "skill_read": "Okuma",
    "skill_speak": "Konuşma",
    "skill_write": "Yazma",
}


def locate_header(rows: list[tuple]) -> tuple[int, dict[str, int], str]:
    """Alt başlık satırını bulur; sütun eşlemesi ve PROGRAM DÜZENİ döner.

    Düzen, kaynağın hangi öğretim programına ait olduğunu söyler ve
    ölçümle doğrulandı: MEB aynı dosyada iki programı birden veriyor.

        FEN BİLİMLERİ 3 (TYMM) -> "ÖĞRENME ÇIKTILARI VE SÜREÇ BİLEŞENLERİ"
        FEN BİLİMLERİ 4        -> "KAZANIM" + "KAZANIM AÇIKLAMASI"

    Sayfa adındaki "(TYMM)" işareti tek başına yetmez: lise
    dosyalarında hiç yok, oysa içerikleri Maarif düzeninde. Sütun
    başlığı ise içeriğin kendisinden gelir.

    Dönen düzen: 'maarif' | 'legacy'
    """
    # Sıra ÖNEMLİ ve eşleşme TAM BAŞLIK üzerinden yapılır. Gevşek "içeriyor"
    # eşlemesi yanlış sütun seçiyordu: "ÖLÇME VE DEĞERLENDİRME" başlığı
    # "değerler" ipucuyla eşleşip DEĞERLER sütununun yerine geçiyor, kazanım
    # metni yerine ölçme cümlesi okunuyordu (tüm haftalarda aynı cümle).
    # İpuçları ASCII'ye katlanmış biçimde yazılır; başlık hücreleri de
    # turkish_text.fold() ile katlanır. str.lower() Türkçe 'İ' harfini
    # bozduğu için burada KULLANILMAZ ("HAFTA" -> "hafta" güvenli değil,
    # "ÖLÇME" gibi başlıklarda birleşen nokta kalıyordu).
    hints: list[tuple[str, tuple[str, ...]]] = [
        # Yabanci dil planlarinda (CYDEM, Ingilizce) sutun basliklari
        # INGILIZCE yazilmis: WEEK / LEARNING OUTCOMES / THEME. Yalnizca
        # Turkce ipucu arandigi icin 8 sayfa dusuyordu — 5-8. sinif
        # Ingilizce ve Almanca, yani Maarif'in yururlukte oldugu
        # kademeler.
        # CYDEM Almanca planlarinda basliklar ALMANCA yazilmis:
        # WOCHE / LERNERGEBNISSE / INHALTSRAHMEN. Ingilizce destegi
        # eklenmisti ama Almancasi yoktu ve dosya tamamen dusuyordu
        # (5-8. sinif, Maarif isaretli).
        # Almanca planda ZEIT altında "UNTERRICHTSEINHEITEN" ders saatidir
        # (değeri "2"); THEMA altında "LEKTION" tema, "INHALTSRAHMEN" içerik
        # çerçevesidir. Önce ders saati ünite sanılıyor, pakette tema adı
        # "2" çıkıyordu (Almanca 5-8, 7 Kasım 2026).
        ("hours", ("ders saati", "ders saat", "class hour", "class hours",
                   "lesson hour", "unterrichtsstunde", "stunde", "unterrichtseinheiten",
                   "saat")),  # Arapça: tek başına "SAAT"
        ("week", ("hafta", "week", "woche")),
        ("month", ("ay", "month", "monat")),
        ("unit", ("unite/tema", "unite", "tema", "theme and content frame",
                  "theme", "thema", "lektion")),
        ("text", ("metin",)),
        ("topic", ("konu (icerik cercevesi)", "konu", "icerik cercevesi",
                   "content frame", "sub-theme", "sub-themes", "unterthemen",
                   "inhaltsrahmen")),
        # "learning skills and learning outcomes": Ingilizce planlarinda
        # baslik boyle yaziliyor ve "learning outcomes" ile BASLAMIYOR.
        # Eslesme baslangic uzerinden yapildigi icin 4., 7. ve 8. sinif
        # sayfalari dusuyordu. Gevsek "iceriyor" eslesmesi tehlikeli
        # (bkz. yukaridaki not), o yuzden tam ifade eklendi.
        ("outcome", ("ogrenme ciktilari", "kazanim",
                     "learning skills and learning outcomes",
                     "learning outcomes", "learning outcome",
                     "lernergebnisse", "lernziele")),
        # Turkce planlarinda tek bir "ogrenme ciktilari" sutunu YOK;
        # kazanimlar dort beceriye dagilmis. Ayri alanlar olarak
        # taninir, sonra birlestirilir (bkz. `_BECERI_ALANLARI`).
        ("skill_listen", ("dinleme/izleme", "dinleme")),
        ("skill_read", ("okuma",)),
        ("skill_speak", ("konusma",)),
        ("skill_write", ("yazma",)),
        ("process", ("surec bilesenleri", "kazanim aciklamasi",
                     "indicators for learning", "process components",
                     "prozesskomponenten")),
        ("assessment", ("olcme ve degerlendirme", "olcme",
                        "assessment and evaluation", "assessment")),
        ("sel", ("sosyal - duygusal ogrenme becerileri", "sosyal-duygusal",
                 "sosyal duygusal")),
        ("values", ("degerler",)),
        ("literacy", ("okuryazarlik becerileri", "okuryazarlik", "okur yazarlik")),
        ("days", ("belirli gun ve haftalar", "belirli gun")),
        ("diff", ("farklilastirma",)),
        ("otp", ("okul temelli planlama", "okul temelli")),
    ]

    def match_field(cell: str) -> str | None:
        """Başlık hücresini tek bir alana eşler; en uzun ipucu kazanır."""
        # Sondaki cogul eki esnetilir: MEB ayni dosyada bile yazimi
        # degistiriyor ("learning outcomes" / "learning outcome") ve
        # tek harf yuzunden sayfa tamamen dusuyordu.
        #
        # Gevsek "iceriyor" eslesmesine DONULMEZ: o, "olcme ve
        # degerlendirme" basligini "degerler"e kaydiriyordu.
        def tekillestir(t: str) -> str:
            return t[:-1] if t.endswith("s") else t

        sade = tekillestir(cell)
        best_field, best_len = None, 0
        for field, needles in hints:
            for needle in needles:
                sade_needle = tekillestir(needle)
                if (cell == needle or cell.startswith(needle)
                        or sade == sade_needle
                        or sade.startswith(sade_needle)):
                    if len(needle) > best_len:
                        best_field, best_len = field, len(needle)
        return best_field

    # Hangi ipucunun eslestigi duzeni belirler.
    def duzen_belirle(basliklar: list[str]) -> str:
        for c in basliklar:
            if (c.startswith("ogrenme ciktilari")
                    or c.startswith("surec bilesenleri")
                    or c.startswith("learning outcomes")
                    or c.startswith("learning skills and learning outcomes")
                    or c.startswith("lernergebnisse")
                    or c.startswith("lernziele")
                    # Turkce plani beceri sutunlariyla gelir ama ust
                    # satirda "ogrenme ciktilari ve surec bilesenleri"
                    # birlesik basligi durur; yine de acikca kontrol
                    # edilir.
                    or c.startswith("dinleme/izleme")):
                return "maarif"
        return "legacy"

    # Aday satirin isareti "hafta" sutunudur. Yabanci dil planlarinda
    # bu sutun "WEEK" yazar; yalnizca Turkce arandigi icin o sayfalarin
    # hicbir satiri aday olmuyor ve ipuclarina bakilmadan dusuyorlardi.
    def hafta_sutunu(c: str) -> bool:
        return (c == "hafta" or c.startswith("hafta")
                or c == "week" or c.startswith("week ")
                or c == "woche" or c.startswith("woche ")) and len(c) < 14

    # Birleşik hücreler açıldığından grup başlığı ("KAZANIM" dört sütuna
    # yayılmış) ile alt başlık ("DİNLEME/İZLEME | KONUŞMA | OKUMA |
    # YAZMA") ayrı satırlarda AYNI hafta sütununu taşır. Grup satırı
    # seçilirse alt başlıklar ezilir ve Türkçe 4'ün dört beceri
    # sütunundan yalnız biri okunur. En ALTTAKİ başlık satırı seçilir.
    adaylar = [i for i in range(min(8, len(rows)))
               if any(hafta_sutunu(fold(flatten(c))) for c in rows[i])]
    sirali = []
    for i in adaylar:
        if sirali and i == sirali[-1][-1] + 1:
            sirali[-1].append(i)
        else:
            sirali.append([i])
    for grup in sirali:
        index = grup[-1]
        cells = [fold(flatten(c)) for c in rows[index]]

        # Başlıklar birden fazla satıra yayılabiliyor. Arapça çerçeve
        # planlarında SÜRE/ÜNİTE üst satırda, Ölçme/DEĞERLER bir alt
        # satırda, AY|HAFTA|SAAT ise bir alt satırda duruyor. Tek satıra
        # bakınca 'outcome' bulunamıyor ve dosya tamamen atlanıyordu.
        merged: list[str] = list(cells)
        for extra in (index - 1, index - 2, index + 1, index + 2):
            if not 0 <= extra < len(rows):
                continue
            for col, value in enumerate(rows[extra]):
                text = fold(flatten(value))
                if not text:
                    continue
                while len(merged) <= col:
                    merged.append("")
                if not merged[col]:
                    merged[col] = text

        mapping: dict[str, int] = {}
        for col, cell in enumerate(merged):
            if not cell:
                continue
            field = match_field(cell)
            if field and field not in mapping:
                mapping[field] = col
            elif (field == "unit" and "topic" not in mapping and mapping.get("unit") == col - 1
                  and "icerik cercevesi" in cell):
                # "ÜNİTE/KONU - İÇERİK ÇERÇEVESİ" iki sütuna birleşik (Arapça):
                # ilk sütun ünite, ikincisi içerik çerçevesi (hedef kelimeler).
                # İkinci sütun hiç okunmuyordu.
                mapping["topic"] = col

        # Turkce planinda `outcome` yok ama beceri sutunlari var;
        # onlar da kazanim tasiyor.
        beceri_var = any(k in mapping for k in _BECERI_ALANLARI)
        if "week" in mapping and ("outcome" in mapping or beceri_var):
            # Düzen TÜM başlık satırlarından ölçülür: eski program Türkçe 4
            # alt satırda "DİNLEME/İZLEME" yazar ama üst satırda "KAZANIM"
            # der; yalnız alt satıra bakmak onu Maarif sanıyordu.
            butun = [fold(flatten(c)) for i in range(max(0, index - 2), index + 1) for c in rows[i]]
            if any(c.startswith("kazanim") for c in butun) and not any(
                    c.startswith(("ogrenme ciktilari", "surec bilesenleri", "learning outcomes",
                                  "learning skills and learning outcomes", "lernergebnisse", "lernziele"))
                    for c in butun):
                return index, mapping, "legacy"
            return index, mapping, duzen_belirle(merged)
    return -1, {}, "legacy"


# MEB'in Okul Temelli Planlama haftası yazımı; yabancı dil planları kendi
# dilinde yazıyor. İngilizce "SCHOOL-BASED PLANNING" tanınmıyordu ve o
# haftaya önceki temanın 23 kazanımı taşınıyordu (ÇYDEM 5, 9. hafta).
_OTP_IFADELERI = ("okul temelli planlama", "okul temelli", "school-based planning",
                  "school based planning", "schulbasierte planung")


def otp_yazili(metin: str) -> bool:
    k = fold(metin or "")
    return any(x in k for x in _OTP_IFADELERI)


# İmza bloğu hücresi, TAMAMI bir unvan: "ARAPÇA ÖĞRETMENİ", "Zümre Başkanı",
# "U Y G U N D U R", "OKUL MÜDÜRÜ" (boşluksuz, Türkçe küçük harf).
_IMZA_UNVANI = re.compile(r"[a-zçğıöşü]*öğretmen(?:i|leri)?|zümrebaşkanı|uygundur"
                          r"|(?:okul)?müdürü?(?:yardımcısı)?")


def imza_satiri(row: tuple) -> bool:
    """Plan tablosunun altındaki imza satırı: dolu hücrelerin hepsi unvan ya
    da yer tutucu ("…......", "... / 09 / 2026"), en az biri unvan."""
    hucreler = set()
    for c in row:
        if c is None or not str(c).strip():
            continue
        k = unicodedata.normalize("NFC", str(c)).replace("İ", "i").replace("I", "ı").lower()
        hucreler.add(re.sub(r"\s+", "", k))
    unvan = {h for h in hucreler if _IMZA_UNVANI.fullmatch(h)}
    yer_tutucu = {h for h in hucreler if re.fullmatch(r"[.…/\d]+", h)}
    if not hucreler or unvan | yer_tutucu != hucreler:
        return False
    # Yalnız imza çizgisinden oluşan satır ("…..........") da bloğun parçası.
    return bool(unvan) or any(re.search(r"…|\.{3}", h) for h in yer_tutucu)


_ADIM_SIRASI = "abcçdefgğhıijklmnoöprsştuüvyz"
# Öneksiz kod da kazanım kodudur ("12.1.2.2.", Kimya "9.1.1."): MEB'in lise
# ve eski program planları böyle yazıyor. Önce yalnız harfli kod tanınıyordu;
# öneksiz açıklama hücresi "tekrar eden başlık" sanılıp satır sonuna kadar
# siliniyor, kazanım açıklaması kayboluyordu (Matematik 12: "e sayısının
# irrasyonel olduğu vurgulanarak…").
_KAZANIM_KODU_BASTA = re.compile(
    r"^\s*(?:[A-ZÇĞİÖŞÜ]{1,6}\.?(?:[A-ZÇĞİÖŞÜ]{1,2}\.)?\d{1,2}(?:\.\d{1,2})+"
    r"|\d{1,2}(?:\.\d{1,2}){2,4}\.?(?=\s))")


def _satirlari_koru(metin: str) -> str:
    """Boşlukları sadeleştirir, satır sonlarını korur: madde satır başında
    mı, satır içinde mi (formüldeki "r)") ayrımı bunlara bakar."""
    metin = re.sub(r"[^\S\n]+", " ", metin or "")
    return re.sub(r" ?\n\s*", "\n", metin).strip()


def _adim_basi(metin: str) -> str:
    """Süreç hücresinde ilk maddeden ÖNCEKİ harfsiz metin (açıklama)."""
    bas, _ = split_steps(_satirlari_koru(metin))
    return bas


def _adim_kosulari(metin: str) -> list[list[str]]:
    """Süreç bileşeni hücresini KAZANIM BAŞINA koşulara böler.

    MEB iki kazanımlı haftada kazanımları bir hücreye, adımlarını başka
    hücreye alt alta yazar: "a) .. b) .. c) .. a) .. b) ..". Harf sırası
    geri döndüğünde (ya da tekrarladığında) yeni kazanımın adımları başlar.
    Önce bu sınır görülmüyordu ve iki kazanımın tüm adımları SON koda
    yazılıyordu (Bilişim 5, 3. hafta: 5.1.2 adımsız, 5.1.3 altı adımlı).
    """
    _, adimlar = split_steps(_satirlari_koru(metin))
    kosular: list[list[str]] = []
    onceki = None
    for adim in adimlar:
        harf = adim[0]
        sira = _ADIM_SIRASI.find(harf)
        if not kosular or (onceki is not None and sira <= onceki):
            kosular.append([])
        kosular[-1].append(adim)
        onceki = sira
    return kosular


def _kokler(metin: str) -> set[str]:
    """Kaba Türkçe kök kümesi: 4+ harfli sözcüklerin ilk 5 harfi."""
    return {w[:5] for w in re.findall(r"[a-zçğıöşü]{4,}", fold(metin))}


def _kosuyu_eslestir(kosular: list[list[str]], adaylar: list[dict]) -> list[tuple[dict, list[str]]]:
    """Koşu sayısı kazanım sayısını tutmuyorsa SIRAYA güvenilmez.

    Ölçülen iki karşıt örnek (Beden Eğitimi ve Oyun 2):
      16. hafta: BEO.2.2.1 + 2.2.2, tek koşu → koşu İLK kazanımın
      18. hafta: BEO.2.2.2 + 2.2.3, tek koşu → koşu İKİNCİ kazanımın
    Adımlar kazanım başlığının sözcüklerini tekrar eder ("Oyunlarda
    taktiksel problemi belirler" ↔ "…taktik ve stratejiyi geliştirebilme");
    her koşu, kökleri en çok örtüşen kazanıma verilir. Program PDF'ine
    bakılmaz: denetim onu bağımsız olarak kullanıyor.
    """
    eslesme = []
    for kosu in kosular:
        k = _kokler(" ".join(kosu))
        en_iyi = max(adaylar, key=lambda p: (len(k & _kokler(p["text"])) / (len(_kokler(p["text"])) or 1)))
        eslesme.append((en_iyi, kosu))
    return eslesme


_FARKLILASTIRMA = re.compile(r"(Zenginle[sş]tirme|Destekleme)\s*\d*\s*:", re.IGNORECASE)


def _farklilastirmayi_ayir(metin: str) -> tuple[str, list[str]]:
    """Kazanım/süreç hücresine karışmış farklılaştırma metnini ayırır.

    Sosyal bilimler ve fen lisesi planlarında MEB, zorunlu zenginleştirme
    uygulamasını ("*" ile işaretli) süreç bileşenlerinin altına AYNI hücreye
    yazıyor: "… d) … Zenginleştirme: *Öğrencilere Birinci Coğrafya
    Kongresi…". Bu süreç bileşeni değildir; pakette son adımın sonuna
    yapışıp planda süreç bileşeni gibi basılıyordu (Coğrafya, Matematik,
    Tarih SBL/FL). Ayrılan metin haftanın farklılaştırma alanına gider.
    """
    parcalar: list[str] = []
    m = _FARKLILASTIRMA.search(metin)
    if m:
        parcalar.append(re.sub(r"\s+", " ", metin[m.start():]).strip())
        metin = metin[:m.start()]
    kalan = []
    yildizda = False
    for satir in metin.split("\n"):
        if re.match(r"^\s*\*\s*\S", satir):
            parcalar.append(satir.strip())
            yildizda = True
            continue
        if yildizda:
            # Yıldızlı uygulama alt satıra taşıyor ("… bu önlemler
            # çerçevesinde\nkurulan kurumlar…"); boş satır ya da yeni madde
            # gelene kadar o uygulamanın devamıdır.
            if satir.strip() and not re.match(r"^\s*[a-zçğıöşü]\)", satir):
                parcalar[-1] = f"{parcalar[-1]} {satir.strip()}"
                continue
            yildizda = False
        # Satır içinde başlayan yıldızlı uygulama: "… yapar. *Programlama ile
        # sanal deney hazırlama…" (Fizik FL). Yıldızdan satır sonuna kadarı.
        m = re.search(r"\s\*(?=[A-ZÇĞİÖŞÜ])", satir)
        if m:
            parcalar.append(satir[m.start():].strip())
            satir = satir[:m.start()]
        kalan.append(satir)
    return "\n".join(kalan), parcalar


def _bosluk_esnek(metin: str) -> str:
    return r"\s+".join(re.escape(x) for x in metin.split())


def _tekrar_basligi_sil(surec: str, parcalar: list[dict]) -> str:
    """Süreç hücresinde tekrarlanan kazanım başlığını siler.

    TDE planında süreç hücresi iki kazanımın bileşenlerini alt alta verir
    ve aralarına ikincinin başlığını tekrar yazar: "… c) … TDE3.3. Kural
    Uygulayabilme a) TDE3.3.1. …". Başlık önceki adımın sonuna yapışıyordu.
    Kazanım hücresinde zaten olan kodun başlığı burada silinir; alt kodlar
    (TDE3.3.1) dokunulmaz.

    YALNIZCA kazanım hücresindeki başlığın kendisi silinir. Önceki sürüm
    koddan sonraki her şeyi bir sonraki "a)" ya da HÜCRE SONUNA kadar
    siliyordu; adımsız açıklama hücresinde ("12.1.2.2. … çözer. e sayısının
    irrasyonel olduğu vurgulanarak …") açıklamanın tamamı gidiyordu."""
    for p in parcalar:
        kod, baslik = p.get("code"), (p.get("text") or "").strip()
        if not kod or not baslik:
            continue
        surec = re.sub(rf"(?<![\w.]){re.escape(kod)}\.?(?!\d)\s+{_bosluk_esnek(baslik)}", " ", surec)
    return surec


def _basligi_at(metin: str, baslik: str) -> str:
    """Açıklama hücresi kazanım başlığını tekrar ederek başlıyorsa
    (Matematik 12: "12.1.2.2. 10 ve e tabanında … çözer. e sayısının …")
    tekrar atılır; geriye kalan açıklamadır. Başlıktan ibaretse boş döner."""
    metin = (metin or "").strip()
    baslik = (baslik or "").strip()
    if baslik:
        m = re.match(rf"\s*{_bosluk_esnek(baslik)}", metin)
        if m:
            return metin[m.end():].strip()
    return metin


def _parca_ekle(hedef: list[dict], parca: dict) -> None:
    """Aynı kazanım bir haftanın birden çok satırında (birleşik hücre)
    tekrar gelebilir; ikinci kez eklenmez, adımları birleştirilir."""
    for mevcut in hedef:
        if mevcut.get("code") == parca.get("code") and mevcut.get("text") == parca.get("text"):
            for adim in parca.get("steps") or []:
                if adim not in mevcut["steps"]:
                    mevcut["steps"].append(adim)
            for alan in ("explanation", "programTitle", "groupTitle"):
                if parca.get(alan) and not mevcut.get(alan):
                    mevcut[alan] = parca[alan]
            return
    hedef.append(parca)


def hafta_kazanimlari(w_rows: list[tuple], cell, beceri_alanlari: dict[str, str], ham=None
                      ) -> tuple[list[dict], list[str], list[str]]:
    """Bir haftanın satırlarından YAPILANDIRILMIŞ kazanım listesi üretir.

    Önce bütün hücreler tek metne birleştirilip sonra koddan bölünüyordu;
    hangi adımın hangi kazanıma ait olduğu bilgisi bu birleştirmede
    kayboluyordu. Şimdi satır satır çalışılır:

      - Kazanım hücresi KODDAN bölünür ("BTY.5.1.2. … BTY.5.1.3. …").
      - Süreç hücresi YALNIZCA adımlara bölünür; içindeki kodlar kazanım
        sayılmaz (TDE: "a) TDE2.1.1. İnceler… • …" bir süreç bileşenidir,
        ayrı kazanım değil).
      - Satırdaki adımsız kazanımlara adım koşuları SIRAYLA verilir.
      - Eski program düzeninde ikinci sütun "KAZANIM AÇIKLAMASI"dır ve
        kodla başlar ("F.4.1.1.1. Kayaçların…"); kodu eşleşen kazanıma
        açıklama olarak bağlanır.
      - Türkçe beceri sütunları ayrı ayrı okunur; sütun etiketi ("Okuma:")
        METNE YAZILMAZ. Önce yazılıyordu ve adımın sonuna yapışıp PDF'e
        "…yön verir. Okuma:" olarak basılıyordu.

    Döner: (kazanımlar, uyarılar, hücreden ayrılan farklılaştırma metinleri)
    """
    ham = ham or cell
    parcalar: list[dict] = []
    uyarilar: list[str] = []
    farklar: list[str] = []
    for r in w_rows:
        satir_parcalari: list[dict] = []
        alanlar = ["outcome"] + list(beceri_alanlari)
        for alan in alanlar:
            metin = ham(r, alan)
            if not metin:
                continue
            metin, ayrilan = _farklilastirmayi_ayir(metin)
            farklar.extend(x for x in ayrilan if x not in farklar)
            for p in parse_outcomes(metin):
                if not (p.get("code") or p.get("text") or p.get("steps")):
                    continue
                lead = (p.get("lead") or "").strip(" |:-")
                p = {"code": p.get("code"), "text": p.get("text") or "",
                     "steps": list(p.get("steps") or [])}
                # İlk koddan önceki başlık MEB'in grup başlığıdır ("OKUMA (METNİ
                # ANLAMA VE ÇÖZÜMLEME) KAZANIMLARI", TDE 12); atılıyordu.
                if lead and not otp_yazili(lead) and len(lead) > 3:
                    p["groupTitle"] = lead
                if alan in beceri_alanlari:
                    p["skill"] = beceri_alanlari[alan]
                if not any(x.get("code") == p["code"] and x["text"] == p["text"] for x in satir_parcalari):
                    satir_parcalari.append(p)

        surec = ham(r, "process")
        surec_ham = surec  # boş satırlar (paragraf sınırı) korunmuş hâli
        if surec:
            surec, ayrilan = _farklilastirmayi_ayir(surec)
            farklar.extend(x for x in ayrilan if x not in farklar)
            surec = _satirlari_koru(surec)
            if re.match(r"^\s*TDE", surec):
                # TDE süreç hücresi her kazanımı programdaki RESMÎ adıyla
                # açar ("TDE4.4. Süreci Değerlendirebilme a) TDE4.4.1. …");
                # kazanım hücresi temaya özgü cümleyi verir. Resmî ad
                # düşüyordu; ayrı alanda tutulur, adım sayılmaz.
                kodlar_satir = {(p.get("code") or "").rstrip("."): p for p in satir_parcalari if p.get("code")}

                def _resmi_ad(m):
                    p = kodlar_satir.get(m.group(1))
                    if p is None:
                        return m.group(0)
                    p.setdefault("programTitle", m.group(2).strip())
                    return "\n"
                surec = re.sub(r"(?<![\w.])(TDE\d{1,2}\.\d{1,2})\.?[ \t]+(?![a-zçğıöşü]\))"
                               r"([^\n]+?)(?=\s+[a-zçğıöşü]\)\s|\n|$)", _resmi_ad, surec)
            if not _KAZANIM_KODU_BASTA.match(surec):
                surec = _tekrar_basligi_sil(surec, satir_parcalari)
        if surec:
            # Kodsuz kazanımlı planlar da var (Müzik 11-12, SBÇ, Temel
            # Matematik): kod yoksa satırın kodsuz kazanımı adımları alır.
            # Önce yalnız kodlular aday sayılıyordu ve bu planların süreç
            # bileşenleri sessizce düşüyordu (102 hafta).
            kodlu = [p for p in satir_parcalari if p.get("code")] or list(satir_parcalari)
            if _KAZANIM_KODU_BASTA.match(surec) and not re.match(r"^\s*TDE", surec):
                # Süreç hücresi KODLA başlıyor. İki anlamı var:
                #   Maarif: "FB.6.4.2. a) … b) …" -> o kodun süreç bileşenleri
                #   Eski program: "F.4.1.1.1. Kayaçların…" -> kazanım açıklaması
                # Kod eşleşmesiyle doğrudan bağlanır; önce hepsi açıklama
                # sayılıyordu ve Fen 5-7'nin adımları "açıklama"ya düşüyordu.
                qs = parse_outcomes(surec)
                satir_kodlari = {p["code"] for p in kodlu}
                yabanci = [q for q in qs if q.get("code") not in satir_kodlari]
                paragraflar = [re.sub(r"\s+", " ", x).strip()
                               for x in re.split(r"\n\s*\n", surec_ham or "") if x.strip()]
                if yabanci and len(kodlu) > 1 and len(paragraflar) == len(kodlu):
                    # Eski düzen: açıklama hücresi kazanım başına BOŞ SATIRLA
                    # ayrılmış bir paragraf. Baştaki kod başka kazanıma
                    # göndermedir ("İTA.8.6.1. kazanımı ile ilişkilendirilir.",
                    # İnkılap 8); başlık sanılıp iki açıklama da son kazanıma
                    # yazılıyordu.
                    for p, par in zip(kodlu, paragraflar):
                        par = re.sub(rf"^{re.escape(p['code'])}\.?\s*", "", par) if par.startswith(p["code"]) else par
                        par = _basligi_at(par, p.get("text"))
                        if par:
                            p["explanation"] = " ".join(x for x in (p.get("explanation"), par) if x)
                    qs = []
                for q in qs:
                    hedef = next((p for p in kodlu if p["code"] == q.get("code")), None)
                    if hedef is None and q.get("code"):
                        # Kazanım hücresinde olmayan kod (MEB Almanca 7: H1.1 kodu
                        # kazanım hücresinde düşmüş, başlığı SP3.1'e yapışmış).
                        # Adımlar SON kazanıma yazılıyordu; süreç hücresindeki kod
                        # ve başlıkla kendi kazanımı kurulur.
                        hedef = {"code": q["code"], "text": (q.get("text") or "").lstrip("–- ").strip(),
                                 "steps": []}
                        satir_parcalari.append(hedef)
                        kodlu.append(hedef)
                        uyarilar.append(f"kazanım hücresinde yok, süreç hücresinden alındı: {q['code']}")
                        q = dict(q, text="")
                    if hedef is None:
                        continue
                    for a in q.get("steps") or []:
                        if a not in hedef["steps"]:
                            hedef["steps"].append(a)
                    # Hücre başlığı tekrar ediyorsa ("12.1.1.1. Üstel
                    # fonksiyonu açıklar. a) …") tekrar açıklama sayılmaz.
                    aciklama = _basligi_at(q.get("text"), hedef.get("text"))
                    if aciklama and aciklama not in (hedef.get("explanation") or ""):
                        hedef["explanation"] = (hedef.get("explanation", "") + " " + aciklama).strip()
            else:
                kosular = _adim_kosulari(surec)
                adimsiz = [p for p in kodlu if not p["steps"]]
                bas = _adim_basi(surec) if kosular else ""
                if bas and adimsiz:
                    # Maddeden önceki harfsiz cümle İLK kazanımın açıklamasıdır;
                    # koşular kalan kazanımlara gider. Fizik 12, 8. hafta:
                    # "Bağlanma ve kurtulma enerjisi … durulur. a) Matematiksel
                    # hesaplamalara girilmez." -> 12.1.4.3 açıklama, 12.1.5.1 a).
                    # Cümle atılıyor, "a)" da ilk kazanıma yazılıyordu.
                    ilk = adimsiz[0]
                    ilk["explanation"] = " ".join(x for x in (ilk.get("explanation"), bas) if x)
                    if len(adimsiz) == len(kosular) + 1:
                        adimsiz = adimsiz[1:]
                if not kosular:
                    # Adım işareti yok: düz açıklama metni (eski düzen ya da
                    # yabancı dil "process components").
                    hedef = adimsiz[-1] if adimsiz else (kodlu[-1] if kodlu else None)
                    if hedef is not None:
                        hedef["explanation"] = re.sub(r"\s+", " ", surec).strip()
                elif len(adimsiz) == len(kosular):
                    for p, k in zip(adimsiz, kosular):
                        p["steps"] = k
                elif len(adimsiz) == 1:
                    adimsiz[0]["steps"] = [a for k in kosular for a in k]
                    if len(kosular) > 1:
                        uyarilar.append(f"{adimsiz[0]['code']}: {len(kosular)} adım koşusu tek kazanıma verildi")
                elif adimsiz:
                    for p, k in _kosuyu_eslestir(kosular, adimsiz):
                        p["steps"].extend(a for a in k if a not in p["steps"])
                    uyarilar.append(f"{len(adimsiz)} kazanım, {len(kosular)} adım koşusu: sözcük örtüşmesiyle eşlendi")
                elif not adimsiz:
                    # Satırda kazanım yok (devam satırı) ya da hepsi adımlı:
                    # haftanın son kazanımına eklenir.
                    hedef = (kodlu or parcalar or [None])[-1]
                    if hedef is None:
                        # Hücrede kazanım hiç yok, yalnız süreç metni var:
                        # metin kazanımın kendisidir, kodsuz parça olarak durur.
                        hedef = {"code": None, "text": "", "steps": []}
                        satir_parcalari.append(hedef)
                    if hedef is not None:
                        for k in kosular:
                            for a in k:
                                if a not in hedef["steps"]:
                                    hedef["steps"].append(a)
                    else:
                        uyarilar.append("süreç bileşenleri sahipsiz kaldı")
                else:
                    uyarilar.append("süreç bileşenleri eşlenemedi")

        for p in satir_parcalari:
            _parca_ekle(parcalar, p)

    # Kodlu kazanım varsa kodsuz kırıntılar (konu başlığı, "Okuma"
    # etiketi, OTP yazısı) kazanım değildir.
    if any(p.get("code") for p in parcalar):
        parcalar = [p for p in parcalar if p.get("code")]
    return _beceri_basliklarini_grupla(parcalar), uyarilar, farklar


def _beceri_basliklarini_grupla(parcalar: list[dict]) -> list[dict]:
    """Arapça programı beceri başlığını kodla yazar, öğrenme çıktılarını
    onun altında öneksiz numarayla verir (program PDF'i de böyle):

        ARP.6.1.1. DİNLEME/İZLEME-ANLAMLANDIRMA
        6.1.1.1. Geniş aile bireyleri … hazırlık yapabilme

    Başlık ayrı bir kazanım değildir; altındaki çıktıların grup başlığıdır.
    Önce pakette "DİNLEME/İZLEME-ANLAMLANDIRMA" bir kazanım gibi duruyordu."""
    out: list[dict] = []
    for i, p in enumerate(parcalar):
        m = re.match(r"^[A-ZÇĞİÖŞÜ]{2,5}\.(\d{1,2}\.\d{1,2}\.\d{1,2})$", p.get("code") or "")
        harfler = [c for c in p.get("text") or "" if c.isalpha()]
        buyuk = harfler and sum(c.isupper() for c in harfler) >= 0.8 * len(harfler)
        sonrakiler = [q for q in parcalar[i + 1:] if (q.get("code") or "").startswith(m.group(1) + ".")] if m else []
        if m and buyuk and not p.get("steps") and sonrakiler:
            for q in sonrakiler:
                q.setdefault("groupTitle", f"{p['code']}. {p['text']}".strip())
            continue
        out.append(p)
    return out


def parcalardan_metin(parcalar: list[dict]) -> str:
    """Yapılandırılmış kazanımlardan düz açıklama (kart ve arama için)."""
    out = []
    for p in parcalar:
        bas = " ".join(x for x in (p.get("code") and f"{p['code']}.", p.get("text")) if x)
        govde = " ".join(p.get("steps") or [])
        out.append(" ".join(x for x in (bas, govde, p.get("explanation") or "") if x))
    return " ".join(out).strip()


def build_date_index(academic_year: str) -> dict[tuple[int, int], int]:
    """(gun, ay) -> takvim hafta numarasi eslemesi.

    Bir haftanin pazartesi-cuma araligindaki HER gun o haftaya isaret eder;
    boylece kaynak dosyalar araligi farkli yazsa da ('14-18 Eylul' /
    '15-19 Eylul') dogru haftaya oturur.
    """
    index: dict[tuple[int, int], int] = {}
    for week, info in build_calendar(academic_year).items():
        start = datetime.date.fromisoformat(info["start"])
        for offset in range(5):  # pazartesi..cuma
            day = start + datetime.timedelta(days=offset)
            index.setdefault((day.day, day.month), week)
    return index


def _saat_sayisi(deger: str) -> float:
    """'2+1+1*' -> 4, '3+(2)*' -> 5, '1.0' -> 1; metin -> 0.

    Yalnız SAYISAL hücre ders saatidir; metin içindeki sayılar (tarih,
    madde numarası) toplanmaz (Almanca 5: "2+37+2")."""
    if not re.fullmatch(r"[\d\s+().*,/-]+", deger or ""):
        return 0.0
    return sum(float(x.replace(",", ".")) for x in re.findall(r"\d+(?:[.,]\d+)?", deger or "")
               if float(x.replace(",", ".")) < 40)


def _otp_saati(rows: list[tuple], idx: list[int], sc: int) -> bool:
    """Bloğun ders saatinde OTP payı işareti var mı ("2+(1)*", "1+1*")."""
    return sc != -1 and any(sc < len(rows[i]) and "*" in flatten(rows[i][sc])
                            and re.search(r"\d", flatten(rows[i][sc])) for i in idx)


def _etiketsiz_kararlari(rows: list[tuple], ilk: int, columns: dict[str, int],
                         kok: dict) -> tuple[dict[int, str], list[str]]:
    """Hafta hücresi BOŞ (ve birleşik olmayan) içerik satırlarının hangi
    haftaya ait olduğunu belirler: {satır no: "once" | "sonra" | "atla"}.

    MEB'in tek kuralı yok, üç düzen ölçüldü (7 Kasım 2026):
      - Bilişim 5-6: "7. Hafta" → etiketsiz satırlar → "9. Hafta". Etiket
        ATLIYOR; satırlar atlanan 8. haftanındır ("atla").
      - TDE 10: "17. Hafta" (5 saat) → etiketsiz TDE3.4 (3 saat) → "18. Hafta"
        (2 saat, OTP). Önceki hafta dolu, 3+2 sonraki haftayı tamamlar ("sonra").
      - Fen 6: "33. Hafta 2+1+1*" → etiketsiz satırlar aynı birleşik ders saati
        hücresinde: önceki haftanın parçası ("once").
    Önce satırda OTP yazısı varsa bir sonraki hafta sayılıyordu; TDE'de
    sayfa boyu birleşik açıklama sütunu OTP'yi anlattığı için HER etiketsiz
    satır öne itiliyordu (tesadüfen doğru, başka düzende yanlış)."""
    hc = columns.get("week", -1)
    sc = columns.get("hours", -1)

    def bos_mu(i: int) -> bool:
        # Hafta hücresinde ne etiket ne tarih varsa (boş ya da hafta
        # sütununa da yayılmış "OKUL TEMELLİ PLANLAMA*" şeridi) etiketsizdir.
        if hc == -1 or hc >= len(rows[i]):
            return True
        h = flatten(rows[i][hc])
        return not h or (parse_week_label(h) is None and parse_week_start(h) is None and len(h) <= 70)

    def etiket(i: int) -> int | None:
        return parse_week_label(flatten(rows[i][hc]))

    def saat_toplami(idx: list[int]) -> float:
        gorulen, toplam = set(), 0.0
        for i in idx:
            if sc == -1 or sc >= len(rows[i]):
                continue
            k = kok.get((i, sc), (i, sc))
            if k in gorulen:
                continue
            gorulen.add(k)
            toplam += _saat_sayisi(flatten(rows[i][sc]))
        return toplam

    # Etiketli blokları çıkar (aynı etiket ardışık satırlar tek blok).
    bloklar: list[tuple[int | None, list[int]]] = []
    gruplar: list[tuple[int, list[int]]] = []   # (önceki blok sırası, etiketsiz satırlar)
    for i in range(ilk, len(rows)):
        if not any(rows[i]):
            continue
        if bos_mu(i):
            if gruplar and gruplar[-1][0] == len(bloklar) - 1 and gruplar[-1][1][-1] == i - 1:
                gruplar[-1][1].append(i)
            else:
                gruplar.append((len(bloklar) - 1, [i]))
            continue
        e = etiket(i)
        if bloklar and bloklar[-1][0] == e and bloklar[-1][1][-1] == i - 1 and e is not None:
            bloklar[-1][1].append(i)
        else:
            bloklar.append((e, [i]))

    sayimlar: dict[float, int] = {}
    for _, idx in bloklar:
        t = saat_toplami(idx)
        if t:
            sayimlar[t] = sayimlar.get(t, 0) + 1
    haftalik = max(sayimlar, key=sayimlar.get) if sayimlar else 0.0

    def _bir_hafta_bos(sira: int) -> bool:
        """Blok `sira`dan geriye son ETİKETLİ hafta ile sonraki blok arasında
        tam bir hafta numarası boş mu?"""
        onceki = next((b[0] for b in reversed(bloklar[:sira + 1]) if b[0] is not None), None)
        return onceki is not None and sira + 1 < len(bloklar) and bloklar[sira + 1][0] == onceki + 2

    def otp_seridi_satiri(i: int) -> bool:
        # Aynı OTP metni en az üç hücrede (birleşik şerit). Satırda OTP
        # sözcüğü geçmesi yetmez: sayfa boyu birleşik OTP açıklama sütunu
        # her satırda görünür (Bilişim 5).
        degerler = [flatten(c) for c in rows[i] if c]
        return any(degerler.count(v) >= 3 and otp_yazili(v) for v in set(degerler))

    kararlar: dict[int, str] = {}
    notlar: list[str] = []
    for onceki_sira, idx in gruplar:
        once = bloklar[onceki_sira] if onceki_sira >= 0 else None
        sonra = bloklar[onceki_sira + 1] if onceki_sira + 1 < len(bloklar) else None
        # Şerit ve içerik satırı aynı etiketsiz grupta: Bilişim 5 "25. Hafta
        # 1+1*" → OTP şeridi → etiketsiz 2 saatlik satır → "27. Hafta". Şerit
        # "*" ile OTP payı gösteren 25. haftanın, satır atlanan 26. haftanın;
        # grup tek karar alınca şerit 26. haftaya gidip ona OTP notu basıyordu.
        seritler = [i for i in idx if otp_seridi_satiri(i)]
        icerik = [i for i in idx if i not in seritler]
        if seritler and icerik and once is not None and sonra is not None:
            y_once, y_sonra = _otp_saati(rows, once[1], sc), _otp_saati(rows, sonra[1], sc)
            if y_once != y_sonra:
                for i in seritler:
                    kararlar[i] = "once" if y_once else "sonra"
                idx = icerik
        if once is None:
            # İlk etiketten önceki satırlar alt başlık satırıdır; eskisi gibi atlanır.
            karar = "once"
        elif sonra is None:
            karar = "once"
        elif sc != -1 and kok.get((idx[0], sc)) and kok.get((idx[0], sc)) == kok.get((once[1][-1], sc)):
            karar = "once"
        elif sc != -1 and kok.get((idx[-1], sc)) and kok.get((idx[-1], sc)) == kok.get((sonra[1][0], sc)):
            karar = "sonra"
        elif once[0] is not None and sonra[0] is not None and sonra[0] == once[0] + 2:
            karar = "atla"
        elif (yildiz := _otp_saati(rows, once[1], sc)) != _otp_saati(rows, sonra[1], sc) \
                and all(otp_yazili(" ".join(flatten(c) for c in rows[i])) for i in idx):
            # OTP şeridi, ders saatinde OTP payını "*" ile gösteren haftanındır:
            # SB 5 "9. Hafta 2+(1)*" → şerit → ara tatil; BEO 3 şerit → "7. Hafta
            # 2+(3)*". Şerit tatile itilip kayboluyordu (Sosyal Bilgiler 5-7).
            karar = "once" if yildiz else "sonra"
        elif once[0] is None and sonra[0] is not None and _bir_hafta_bos(onceki_sira):
            # Önceki blok tatil şeridi; şeritten önceki son etiketle sonraki
            # etiket arasında bir numara boş. Bilişim 6: "22. Hafta 1-5 Mart" →
            # ara tatil + Ramazan Bayramı şeritleri → etiketsiz satır → "24.
            # Hafta". Satır 23. haftanındır (15-19 Mart); ders saati sezgisi onu
            # tatil haftasına yazıyor, 15-19 Mart boş kalıyordu.
            karar = "atla"
        elif sonra[0] is None:
            # Sonraki blok hafta değil (tatil şeridi): satır önceki haftanındır.
            karar = "once"
        elif haftalik:
            s_once, s_grup, s_sonra = saat_toplami(once[1]), saat_toplami(idx), saat_toplami(sonra[1])
            if s_once >= haftalik and s_grup + s_sonra <= haftalik:
                karar = "sonra"
            elif s_once + s_grup <= haftalik:
                karar = "once"
            else:
                karar = "once"
                notlar.append(f"etiketsiz satır {idx[0] + 1}: ders saati belirsiz "
                              f"({s_once:g}+{s_grup:g}+{s_sonra:g}, haftalık {haftalik:g}); önceki haftaya yazıldı")
        else:
            # Ders saati sütunu yok: eski davranış (OTP yazılıysa sonraki hafta).
            karar = "atla" if any(otp_yazili(" ".join(flatten(c) for c in rows[i])) for i in idx) else "once"
        for i in idx:
            kararlar[i] = karar
    return kararlar, notlar


def read_sheet(worksheet, sheet_name: str, course_slug: str,
               filename: str,
               date_index: dict[tuple[int, int], int] | None = None,
               portal: str = "tymm",
               eski_programlar: dict[str, dict] | None = None,
               ) -> tuple[list[dict], list[str]]:
    problems: list[str] = []
    grade = detect_grade(sheet_name, filename)
    if grade is None:
        # Hazirlik sinifi bilerek atlanir (1-12 disi) ve uyari uretmez.
        # Ama BASKA bir sebeple kademe okunamiyorsa bu veri kaybidir ve
        # gorunur olmali: Fen Bilimleri'nin tamami boyle sessizce
        # dusmustu, uyari listesinde bile yoktu.
        if not re.search(r"hazırlık|hazirlik", clean(sheet_name), re.IGNORECASE):
            return [], [
                f"{filename} / {sheet_name}: kademe okunamadi, sayfa atlandi"
            ]
        return [], []

    rows = list(worksheet.iter_rows(values_only=True))
    header_index, columns, duzen = locate_header(rows)
    if header_index == -1:
        return [], [f"{filename} / {sheet_name}: baslik satiri bulunamadi"]
    # İmza bloğu satırları boşaltılır (silinmez: birleşik hücre kökleri satır
    # numarasıyla tutuluyor). Etiketsiz satır sayılıp son haftaya ekleniyordu;
    # "Zümre Başkanı" ders saati sütununa birleşik olduğu için Arapça 8'in son
    # haftasının saati "2+(2)*+ARAPÇA ÖĞRETMENİ+Zümre Başkanı" oluyordu.
    rows = [tuple(None for _ in r) if i > header_index and imza_satiri(r) else r
            for i, r in enumerate(rows)]

    subject = detect_subject(course_slug, sheet_name, filename)
    # Yayınevi etiketi grubun kimliğini taşır: aynı sınıf-branşın farklı
    # okul türü ve ders saati planları ayrı gruplar olarak durmalı.
    # Okul turu bulunamazsa BOS kalir; "MEB Yayinlari" uydurulmaz.
    publisher = detect_school_type(filename)
    variant = detect_variant(sheet_name)
    if variant:
        publisher = f"{publisher} · {variant}" if publisher else variant
    # Anadolu İmam Hatip Lisesi planları aynı sınıfın genel planıyla aynı
    # ders adını taşır (Kur'an-ı Kerim 9 ve 10'da iki ayrı resmî plan var).
    # Ayrı etiket almazsa birleştirmede biri ötekinin üstüne yazılıyordu.
    ad_kucuk = fold(filename)
    if "aihl" in ad_kucuk and not publisher:
        publisher = "Anadolu İmam Hatip Lisesi"
    if "mesleki_arapca" in ad_kucuk or "mesleki arapca" in ad_kucuk:
        subject = "Mesleki Arapça"
    # Ders kitabına göre hazırlanmış ayrı resmî plan (ADA gibi): Türkçe 8
    # Hecce Yayınları. Etiket almazsa MEB'in genel Türkçe 8 planıyla aynı
    # anahtara düşüp biri kayboluyordu.
    if "hecce" in ad_kucuk and not publisher:
        publisher = "Hecce Yayınları"
    # Sosyal Bilim Çalışmaları üç ayrı DÜZEY planıdır (SBÇ I, II, III); tek
    # adla toplanınca üçü aynı anahtara düşüp ikisi kayboluyordu.
    duzey = re.match(r"^\s*(?:sbc|scb)\s*(\d)\b", fold(sheet_name))
    if duzey:
        etiket = f"SBÇ {['I', 'II', 'III'][int(duzey.group(1)) - 1]}"
        publisher = f"{publisher} · {etiket}" if publisher else etiket

    def surec_kazanim_kopyasi(row: tuple) -> bool:
        """Kazanım hücresi süreç sütununa YATAY birleşikse (TDE 12: F:G),
        açılan tabloda süreç hücresi kazanımın kopyasıdır. Okununca kazanım
        başlıkları "tekrar" diye silinip grup başlığı ("OKUMA (METNİ ANLAMA
        VE ÇÖZÜMLEME) KAZANIMLARI") son kazanımın AÇIKLAMASINA yazılıyordu
        (A.2.15, 60 kayıt). `birlesik_kok` aşağıda tanımlanır; çağrı ondan
        sonradır."""
        i = satir_indeksi.get(id(row))
        po, pp = columns.get("outcome", -1), columns.get("process", -1)
        if i is None or po < 0 or pp < 0:
            return False
        k = birlesik_kok.get((i, pp))
        return k is not None and k == birlesik_kok.get((i, po))

    def cell(row: tuple, field: str) -> str:
        index = columns.get(field, -1)
        if index == -1 or index >= len(row):
            return ""
        if field == "process" and surec_kazanim_kopyasi(row):
            return ""
        return flatten(row[index])

    def cell_ham(row: tuple, field: str) -> str:
        """Satır sonları KORUNMUŞ hücre metni (yıldızlı satırı ayırmak için)."""
        index = columns.get(field, -1)
        if index == -1 or index >= len(row):
            return ""
        if field == "process" and surec_kazanim_kopyasi(row):
            return ""
        return clean(row[index])

    def serit(row: tuple) -> str:
        """Ay/hafta dışında en az üç sütuna birleşik TEK metin: bayram ya da
        "OKUL TEMELLİ PLANLAMA*" şeridi.

        Birleşik hücre açılınca şerit metni her sütuna düşüyor ve ünite adı,
        konu, ders saati, belirli gün alanına yazılıyordu: "KURBAN BAYRAMI
        TATİLİ (15,16,17,18,19 MAYIS 2027) / 5" ders saati olarak duruyordu
        (1.100+ kayıt). Şerit içerik değildir, haftanın işaretidir."""
        say: dict[str, int] = {}
        for alan in columns:
            # "OKUL TEMELLİ PLANLAMA" başlıklı açıklama sütunu sayfa boyu
            # birleşik olabilir (TDE); şeridin parçası sayılmaz.
            if alan in ("month", "week", "otp"):
                continue
            v = cell(row, alan)
            if v:
                say[v] = say.get(v, 0) + 1
        if say:
            metin, adet = max(say.items(), key=lambda x: x[1])
            if adet >= 3 and adet * 2 > sum(say.values()) and not find_code_positions(metin):
                return metin
        return ""

    # Bir haftanın içeriği birden fazla satıra yayılmış olabilir (Türkçe'de
    # metin alt satırda, yabancı dilde alt kazanımlar ardışık satırlarda gelir).
    # Hafta numarası içeren satırla yeni hafta başlar; numarasız ara satırlar
    # o haftanın devamı olarak toplanır.
    week_blocks: list[tuple[int, list[tuple]]] = []
    current_week_num: int | None = None
    current_rows: list[tuple] = []
    otp_inferred = False
    son_etiket: int | None = None
    toplam_hafta = max(date_index.values()) if date_index else MAX_WEEKS

    birlesik_kok = getattr(worksheet, "birlesik_kok", {})
    # Sayfada "OKUL TEMELLİ PLANLAMA*" dipnotu/şeridi var mı ("*" ancak o
    # zaman OTP payı demektir).
    sayfada_otp = any(otp_yazili(str(c)) for r in rows[header_index + 1:] for c in r if c)
    satir_indeksi = {id(r): i for i, r in enumerate(rows)}
    kararlar, belirsiz = _etiketsiz_kararlari(rows, header_index + 1, columns, birlesik_kok)
    problems.extend(f"{filename} / {sheet_name}: {n}" for n in belirsiz)
    ertelenen: list[tuple] = []
    onceki_hafta_hucresi = ""
    ek_haftalar: dict[int, int] = {}  # iki haftalık etiket: ilk hafta -> ikinci hafta
    son_etiket_haftasi: int | None = None  # son etiketli satırın takvim haftası

    def _sonraki_etiket(i: int) -> int | None:
        """i'den sonraki, metni farklı ilk hafta etiketinin numarası."""
        bu = cell(rows[i], "week")
        for j in range(i + 1, len(rows)):
            h = cell(rows[j], "week")
            if h and h != bu:
                e = parse_week_label(h)
                if e is not None:
                    return e
        return None

    for satir_no in range(header_index + 1, len(rows)):
        row = rows[satir_no]
        if not any(row):
            continue
        hafta_hucresi = cell(row, "week")
        if len(hafta_hucresi) > 70:
            # Sayfa sonundaki dayanak notu ("19.09.2022 tarih ve 58168473
            # sayılı … Yönerge …") bütün satıra birleşik; hafta hücresi de o
            # metni taşır. İçindeki ay adı tarih sanılıp 41. hafta
            # üretiliyor, tarihler de kazanım kodu oluyordu (320 sahte
            # kazanım). Hafta etiketi bu kadar uzun olmaz.
            continue
        if takvim_disinda(hafta_hucresi, date_index):
            problems.append(
                f"{filename} / {sheet_name}: '{hafta_hucresi[:40]}' ogretim yili "
                "takviminin disinda (overrides endDate dogru mu?), atlandi"
            )
            week = TAKVIM_DISI
        elif hafta_hucresi and hafta_hucresi == onceki_hafta_hucresi and current_week_num is not None:
            # Birleşik hafta hücresinin kopyası: aynı haftanın devamı. Türkçe 2
            # "27. Hafta: Nisan" (gün yok) 13 satıra birleşik: ilk satır göreli
            # yerleşip 12-16 Nisan'a gidiyor, kalan 12 satır ham "27" ile
            # takvimin 27. haftasına (15 Mart) yazılıyordu.
            week = current_week_num
        else:
            week = parse_week(hafta_hucresi, date_index)
            etiket = parse_week_label(hafta_hucresi)
            baslangic = parse_week_start(hafta_hucresi)
            if (date_index and etiket is not None and son_etiket is not None and current_week_num
                    and current_week_num > 0 and etiket > son_etiket
                    and not (baslangic and baslangic in date_index)
                    and hafta_hucresi and not _GUN_AY.search(_tarih_metni(hafta_hucresi))):
                # Tarih OKUNAMIYOR (MEB yazımı "21-25 Dezemeb"): etiket takvim
                # haftası sanılırsa araya giren tatil kadar geri düşer ve önceki
                # haftayla birleşir (Almanca 5: 21-25 Aralık boş kalıyordu).
                # Önceki etikete göre GÖRELİ yerleşir.
                week = current_week_num + (etiket - son_etiket)
                problems.append(f"{filename} / {sheet_name}: '{hafta_hucresi[:30]}' tarihi okunamadı, "
                                "önceki etikete göre yerleşti")
            if (week is not None and week == current_week_num and etiket is not None
                    and son_etiket is not None and etiket == son_etiket + 1 and date_index):
                # MEB tarih yazım hatası: Türkçe 4'te "3. Hafta: 22 Eylül-2
                # Ekim" (doğrusu 28 Eylül). Başlangıç 2. haftaya düşüyor ve
                # 3. haftanın içeriği 2. haftaya karışıyordu. Yalnızca BİTİŞ
                # tarihi bir sonraki haftadaysa düzeltilir; daha gevşek bir
                # kural (yalnız etikete bakmak) bayram haftalarında zincirleme
                # kayma üretti.
                bitis = _bitis_gunu(hafta_hucresi)
                if bitis and date_index.get(bitis) == current_week_num + 1:
                    problems.append(f"{filename} / {sheet_name}: '{hafta_hucresi[:30]}' başlangıç "
                                    "tarihi önceki haftada, bitiş tarihi esas alındı")
                    week = current_week_num + 1
            if (week is not None and week > 0 and son_etiket_haftasi is not None and week <= son_etiket_haftasi
                    and etiket is not None and son_etiket is not None and etiket > son_etiket
                    and _sonraki_etiket(satir_no) != etiket):
                # (Sonraki satır AYNI numarayı taşıyorsa hatalı olan numaradır,
                # tarih değil: Bilişim 6 "29. Hafta: 20-24 Nisan" + "29. Hafta:
                # 26-30 Nisan". Satır tarihine göre kalır.)
                # Etiket İLERİ, tarih son ETİKETLİ haftadan geride: tarih yazım
                # hatası. Görsel Sanatlar 6 "22. Hafta 1-5 Mart" → ara tatil → "23.
                # Hafta: 2-6 Mart" (doğrusu 15-19 Mart); 22. haftayla aynı haftaya
                # düşüp 15-19 Mart boş kalıyordu. Araya giren tatil bloğu da
                # sayılarak göreli yerleşir. (Ölçü son etiketli haftadır, önceki
                # blok değil: Beden Eğitimi 8'de yanlış yere konmuş bayram şeridi
                # sonraki bütün haftaları kaydırıyordu.)
                problems.append(f"{filename} / {sheet_name}: '{hafta_hucresi[:30]}' tarihi önceki haftadan "
                                "geride, etikete göre yerleşti")
                week = max(current_week_num or 0, son_etiket_haftasi) + (etiket - son_etiket)
            if (week is not None and week > 0 and current_week_num is not None and week < current_week_num
                    and etiket is not None and etiket == son_etiket and hafta_hucresi != onceki_hafta_hucresi):
                # MEB'in fazladan satırı: numara öncekiyle aynı, etiket farklı,
                # tarih geride (Müzik 1-2-5-6 "14. Hafta: 21-25 Aralık"tan sonra
                # "14. Hafta: 15-19 Aralık", içerik 5. sınıftan kopya "MÜZ.
                # 5.1.6"). Plana alınmaz; denetim de ayrıca raporlar.
                problems.append(f"{filename} / {sheet_name}: '{hafta_hucresi[:30]}' MEB'in fazladan satırı "
                                "(hafta numarası tekrar, tarih geride), alınmadı")
                continue
            if etiket is not None:
                son_etiket = etiket
                if week is not None and week > 0:
                    son_etiket_haftasi = week
            ikinci = _ikinci_hafta(hafta_hucresi, date_index)
            if week is not None and week > 0 and ikinci and ikinci != week:
                ek_haftalar[week] = ikinci
        if hafta_hucresi:
            onceki_hafta_hucresi = hafta_hucresi
        if week is not None:
            otp_inferred = False
        elif satir_no in kararlar:
            # Etiketsiz satır: hangi haftaya ait olduğu ders saati ve
            # birleşik hücreden ölçüldü (bkz. _etiketsiz_kararlari).
            karar = kararlar[satir_no]
            if karar == "sonra":
                ertelenen.append(row)
                continue
            if karar == "atla" and current_week_num is not None and current_week_num > 0 \
                    and not otp_inferred and current_week_num + 1 <= toplam_hafta:
                week = current_week_num + 1
                otp_inferred = True
                if week != current_week_num:
                    # Atlanan hafta açılıyor: sonraki ETİKETLİ haftaya ertelenmiş
                    # satırlar (OTP şeridi) onu beklemeye devam eder. Bilişim 5:
                    # "33. Hafta" → şerit → etiketsiz → "35. Hafta 1+1*"; şerit
                    # 34. haftaya yazılıyordu.
                    week_blocks.append((current_week_num, current_rows))
                    current_week_num = week
                    current_rows = [row]
                    continue

        if week is not None and week == current_week_num:
            # Birleşik hafta hücresi açıldığı için haftanın HER satırı
            # aynı etiketi taşır; yeni blok değil, aynı haftanın devamı.
            current_rows.extend(ertelenen)
            ertelenen = []
            current_rows.append(row)
        elif week is not None:
            if current_week_num is not None:
                week_blocks.append((current_week_num, current_rows))
            current_week_num = week
            current_rows = ertelenen + [row]
            ertelenen = []
        elif current_week_num is not None:
            current_rows.append(row)
    current_rows.extend(ertelenen)
    if current_week_num is not None and current_rows:
        week_blocks.append((current_week_num, current_rows))
    # Aynı takvim haftasına düşen ayrı bloklar birleşir. Beden Eğitimi 8:
    # MEB Kurban Bayramı şeridini (15-19 Mayıs) "31. Hafta: 10-14 Mayıs"ın
    # ÖNÜNE koymuş; şerit 36. haftayı açıyor, "32. Hafta: 17-21 Mayıs"
    # ikinci bir 36. hafta bloğu oluyor ve sonra eleniyordu (BES.8.4.1 kayıp).
    birlesik_bloklar: dict[int, list[tuple]] = {}
    for w, w_rows in week_blocks:
        if w in birlesik_bloklar:
            birlesik_bloklar[w].extend(w_rows)
            if w > 0:
                problems.append(f"{filename} / {sheet_name}: {w}. takvim haftası iki ayrı yerde, birleştirildi")
        else:
            birlesik_bloklar[w] = list(w_rows)
    week_blocks = list(birlesik_bloklar.items())
    # İki haftalık etiketin içeriği ikinci haftaya da yazılır (o hafta
    # kendi satırıyla gelmediyse).
    mevcut_haftalar = {w for w, _ in week_blocks}
    for w, w_rows in list(week_blocks):
        ek = ek_haftalar.get(w)
        if ek and ek not in mevcut_haftalar:
            week_blocks.append((ek, w_rows))
            mevcut_haftalar.add(ek)
            problems.append(f"{filename} / {sheet_name}: iki haftalık etiket, içerik {ek}. takvim "
                            "haftasına da yazıldı")

    records: list[dict] = []
    seen: set[int] = set()
    last_unit = ""
    last_topic = ""
    last_parts: list[dict] = []
    last_values = ""
    last_skills = ""
    last_diff = ""

    for week, w_rows in week_blocks:
        if week == TAKVIM_DISI or week in seen:
            continue
        seen.add(week)

        units: list[str] = []
        texts: list[str] = []
        topics: list[str] = []
        values_list: list[str] = []
        skills_list: list[str] = []
        diff_list: list[str] = []
        hours_list: list[str] = []
        assessment_list: list[str] = []
        days_list: list[str] = []
        ham_metin: list[str] = []
        otp_seridi = False
        takvim_notlari: list[str] = []
        icerik_satirlari = []
        saat_kokleri: set = set()

        for r in w_rows:
            s = serit(r)
            if s:
                if otp_yazili(s):
                    otp_seridi = True
                elif s not in takvim_notlari:
                    takvim_notlari.append(s)
                # Şeridin kendi ders saati hücresi (şeride birleşik değilse) MEB'in
                # o satıra yazdığı saattir ve OLDUĞU GİBİ alınır. Önce yalnız OTP
                # şeridinin saati "(2)*" biçimine çevrilerek ve birleşik hücre her
                # satırda yeniden sayılarak ("(2)*+(2)*+(2)*") alınıyor, öteki
                # şeritlerinki atılıyordu: ÇYDEM 8 "ORIENTATION" haftasında MEB 5
                # saat yazmışken PDF'e ders çizelgesi haritasından "2" basılıyordu.
                v = cell(r, "hours")
                if v and v != s and re.search(r"\d", v) and "hours" in columns:
                    kok = birlesik_kok.get((satir_indeksi.get(id(r), -1), columns["hours"]),
                                           (satir_indeksi.get(id(r), -1), columns["hours"]))
                    if kok not in saat_kokleri:
                        saat_kokleri.add(kok)
                        hours_list.append(v)
                continue
            icerik_satirlari.append(r)
            u = cell(r, "unit")
            if u and u not in units:
                units.append(u)

            t = cell(r, "text")
            if t and t not in texts:
                texts.append(t)

            top = cell(r, "topic")
            if top and top not in topics and top not in texts:
                topics.append(top)

            for alan in ["outcome", "process", *_BECERI_ALANLARI]:
                m = cell(r, alan)
                if m and m not in ham_metin:
                    ham_metin.append(m)

            for alan, liste in (("values", values_list), ("diff", diff_list),
                                ("assessment", assessment_list), ("days", days_list)):
                v = cell(r, alan)
                if v and v not in liste:
                    liste.append(v)
            # Ders saati SATIR başına: aynı birleşik hücre bir kez, ayrı
            # hücredeki aynı sayı ayrı sayılır ("2" + "2" = "2+2"). Önce değer
            # tekilleştiriliyor ve " / " ile birleşiyordu ("4 / 2" iki
            # kazanımın 4 ve 2 saati; "4 ya da 2" diye okunuyordu).
            v = cell(r, "hours")
            if v and "hours" in columns:
                kok = birlesik_kok.get((satir_indeksi.get(id(r), -1), columns["hours"]),
                                       (satir_indeksi.get(id(r), -1), columns["hours"]))
                if kok not in saat_kokleri:
                    saat_kokleri.add(kok)
                    hours_list.append(v)

            sel = cell(r, "sel")
            lit = cell(r, "literacy")
            sk = ", ".join(p for p in (sel, lit) if p)
            if sk and sk not in skills_list:
                skills_list.append(sk)

        if not icerik_satirlari and (otp_seridi or takvim_notlari):
            # Yalnız şeritten oluşan hafta: MEB'in tema hücresinde şerit
            # yazar. Önceki temanın adı taşınıyordu ("OKUL TEMELLİ
            # PLANLAMA*" haftasında "MİLLÎ DEĞERLER VE SANAT", Görsel 1-8).
            unit = "Okul Temelli Planlama" if otp_seridi else takvim_notlari[0]
            tema_degisti = False
        else:
            unit = " / ".join(units) if units else last_unit
            tema_degisti = bool(units) and unit != last_unit
            last_unit = unit or last_unit

        topic_parts = []
        if texts:
            topic_parts.append(" / ".join(texts))
        if topics:
            topic_parts.append(" - ".join(topics))
        topic = " - ".join(topic_parts) if topic_parts else ""

        parcalar, uyarilar, ayrilan_fark = hafta_kazanimlari(icerik_satirlari, cell, _BECERI_ALANLARI, cell_ham)
        for x in ayrilan_fark:
            if x not in diff_list:
                diff_list.append(x)
        for u in uyarilar:
            problems.append(f"{filename} / {sheet_name} / {week}. hafta: {u}")
        # Eski programlı plan kazanımı yazmayıp programa gönderiyorsa ("C.1.2
        # -C.1.17 kazanım ve açıklamaları için bkz. EK 6", TDE 12) kazanımlar
        # programın kendisinden açılır. Gönderme cümlesi kazanım değildir.
        atif_metni = " ".join(ham_metin)
        if eski_tde.EK_ATIF.search(atif_metni):
            program = (eski_programlar or {}).get(subject)
            if program:
                acilan, eksik = eski_tde.ataflari_ac(atif_metni, program)
                parcalar = [p for p in parcalar if not re.search(
                    r"bkz\.?\s*EK\s*\d", " ".join([p.get("text") or "", p.get("explanation") or ""]), re.I)]
                for a in acilan:
                    if not any(p.get("code") == a["code"] for p in parcalar):
                        parcalar.append(a)
                problems.extend(f"{filename} / {sheet_name} / {week}. hafta: EK atfı programda yok: {e}"
                                for e in eksik)
            else:
                problems.append(f"{filename} / {sheet_name} / {week}. hafta: programa atıf (bkz. EK) "
                                "açılamadı, eski program PDF'i verilmedi")
        # "(Kazanım açıklamaları için bkz. EK 2)": kazanımlar planda yazılı,
        # açıklamaları programda. Not son kazanımın metnine yapışıyordu.
        ek_aciklama = eski_tde.EK_ACIKLAMA.search(atif_metni)
        if ek_aciklama:
            program = (eski_programlar or {}).get(subject)
            for p in parcalar:
                for alan in ("text", "explanation"):
                    if p.get(alan):
                        p[alan] = re.sub(r"\s+", " ", eski_tde.EK_ACIKLAMA.sub(" ", p[alan])).strip()
                k = program.get(p.get("code")) if program else None
                if k and not p.get("steps") and not p.get("explanation") and (k["steps"] or k["explanation"]):
                    p["steps"] = list(k["steps"])
                    if k["explanation"]:
                        p["explanation"] = k["explanation"]
                    p["explanationRef"] = f"EK {ek_aciklama.group(1)}"
            if not program:
                problems.append(f"{filename} / {sheet_name} / {week}. hafta: kazanım açıklamaları programda "
                                "(bkz. EK), eski program PDF'i verilmedi")
        ham = fold(" ".join(ham_metin))
        # Hücreye yazılmış "OKUL TEMELLİ PLANLAMA*" kodsuz kazanım değildir.
        parcalar = [p for p in parcalar
                    if p.get("code") or p.get("steps") or not otp_yazili(p.get("text") or "")]
        kodlu = any(p.get("code") for p in parcalar)
        # Okul Temelli Planlama haftası MEB'in planında YAZILIDIR
        # ("OKUL TEMELLİ PLANLAMA*"); takvim dosyasından tahmin edilmez.
        # İçeriği olan hafta TAM OTP sayılmaz: kod okunamasa bile metin
        # kalır, OTP not olarak eklenir (TDE 10, 27. hafta içeriği atılıyordu).
        # Tema/konu sütununa yazılmış OTP de sayılır: Görsel Sanatlar 6, 36-37.
        # hafta kazanım boş, tema "OKUL TEMELLİ PLANLAMA"; 37. haftaya önceki
        # kazanım "devam" diye basılıyordu.
        otp_var = otp_seridi or otp_yazili(ham) or otp_yazili(topic) or otp_yazili(" ".join(units))
        if parcalar and not kodlu and (otp_yazili(topic) or otp_yazili(" ".join(units))):
            # Tema "Okul Temelli Planlama", kazanım hücresinde OTP'nin TANIMI
            # ("Zümre öğretmenler kurulu tarafından … kararlaştırılan çalışmalar",
            # Teknoloji ve Tasarım 7, 36. hafta): kazanım değildir, hafta OTP'dir.
            parcalar = []
        otp = (not parcalar) and otp_var
        if parcalar and not kodlu and otp_var:
            problems.append(f"{filename} / {sheet_name} / {week}. hafta: kodsuz içerik + OTP")
        devam = False
        # Şerit ("SOSYAL ETKİNLİK", bayram) haftanın MEB'ce belirlenmiş
        # durumudur; o hafta önceki kazanımla doldurulmaz (Görsel Sanatlar
        # 3, 37. hafta "SOSYAL ETKİNLİK" iken G.3.3.7 taşınıyordu).
        # Devamın KANITI gerekir: MEB konu ya da ünite yazıp öncekiyle aynı
        # bırakmış olmalı. Hiçbir şey yazılmamış satır (Müzik 9, 36. hafta:
        # boş birleşik şerit) devam sayılmaz; önce MÜZ.9.3.2 oraya basılıyordu.
        devam_kaniti = (topic and topic == last_topic) or (not topic and units and unit == last_unit)
        if not parcalar and not otp and not takvim_notlari and last_parts and not tema_degisti \
                and devam_kaniti:
            # Birleşik olmayan boş hücre, aynı tema ve konu sürüyorsa MEB'in
            # devam kastıdır (ör. Peygamberimizin Hayatı 10: ara tatilden
            # sonraki iki hafta boş, konu sütunu aynı). Konu değiştiyse
            # TAŞINMAZ: boş hafta boş kalır, öğretmene öyle gösterilir.
            parcalar = [dict(p, steps=list(p["steps"])) for p in last_parts]
            devam = True
        if parcalar and not otp:
            last_parts = parcalar
            last_topic = topic or last_topic

        description = parcalardan_metin(parcalar)
        if otp:
            description = "Okul Temelli Planlama"

        # Programlar arası bileşenler MEB planında temanın İLK haftasına
        # yazılır, tema boyunca geçerlidir; yalnızca aynı tema içinde taşınır.
        values = ", ".join(values_list) or ("" if tema_degisti else last_values)
        skills = ", ".join(skills_list) or ("" if tema_degisti else last_skills)
        diff = " ".join(diff_list) or ("" if tema_degisti else last_diff)
        last_values, last_skills, last_diff = values, skills, diff

        records.append({
            "gradeLevel": grade,
            "subjectName": subject,
            "publisher": publisher,
            "weekNumber": week,
            "unitTitle": unit,
            "topicTitle": topic or unit,
            "outcomeDescription": description,
            "outcomeParts": [] if otp else parcalar,
            "outcomeCode": next((p["code"] for p in parcalar if p.get("code")), None) if not otp else None,
            "isOtpWeek": otp,
            # MEB bazı haftalarda kazanımla BİRLİKTE "OKUL TEMELLİ
            # PLANLAMA*" satırı koyuyor (Beden Eğitimi ve Oyun 2, 16. hafta):
            # haftanın bir kısmı okul temelli planlamaya ayrılmış.
            # Ders saatindeki "*" sayfanın "OKUL TEMELLİ PLANLAMA*" dipnotudur:
            # SB 7 "8. Hafta 2+1*" OTP payı taşıyor, şerit ise tatilden sonraya
            # konmuş; not düşüyordu.
            "hasOtpNote": bool(parcalar) and (otp_var or (sayfada_otp and "*" in "".join(hours_list))),
            "isContinuation": devam,
            # Bayram şeridi: tatil bilgisi uygulamanın takviminden gelir;
            # burada yalnız denetim (MEB planı ↔ takvim) için tutulur.
            "calendarNotes": takvim_notlari or None,
            "lessonHours": "+".join(hours_list) or None,
            "assessment": " ".join(assessment_list) or None,
            "specialDays": " ".join(days_list) or None,
            "maarifValues": values or None,
            "maarifSkills": skills or None,
            "differentiation": diff or None,
            "sourcePortal": portal,
            "sourceProgram": "maarif" if duzen == "maarif" else "legacy",
            "source": portal if duzen == "maarif" else "legacy",
            "sourceFile": filename,
            "sourceSheet": sheet_name,
        })

    # Beceri ayiricisi YALNIZCA parcalama icin vardi; nihai metne
    # sizmamali. Gorunmez bir karakter resmi evraga ve ogretmenin
    # gordugu karta girerse teshisi zor bir kusur olur.
    for kayit in records:
        metin = kayit.get("outcomeDescription") or ""
        if BECERI_AYIRICI in metin:
            kayit["outcomeDescription"] = re.sub(
                r"\s+", " ", metin.replace(BECERI_AYIRICI, " ")
            ).strip()

    if records and len(records) < 20:
        problems.append(
            f"{filename} / {sheet_name}: yalnizca {len(records)} hafta okundu"
        )
    return records, problems


def _spread_long_outcomes(records: list[dict], total_weeks: int = MAX_WEEKS) -> list[dict]:
    """Ünite başına tek hücrede toplanmış kazanımları haftalara dağıtır.

    Kaynak, ünitenin tüm kazanımlarını ilk haftaya yazıp sonraki haftaları
    boş bırakabiliyor. O blok bir sonraki dolu haftaya kadar sürer; listeyi
    o aralığa eşit dağıtırsak her hafta kendi kazanımını gösterir.
    """
    if not records:
        return records

    ordered = sorted(records, key=lambda r: r["weekNumber"])
    result: list[dict] = []

    for index, record in enumerate(ordered):
        description = record.get("outcomeDescription") or ""
        if len(description) <= MAX_CARRIED_OUTCOME:
            result.append(record)
            continue

        parts = split_outcome_list(description)
        if len(parts) < 2:
            result.append(record)
            continue

        # Blok, bir sonraki kayda kadar sürer.
        start = record["weekNumber"]
        end = (ordered[index + 1]["weekNumber"] if index + 1 < len(ordered)
               else total_weeks + 1)
        # Blok kendi aralığının dışına taşmamalı: takvimde 52. hafta diye
        # bir şey yok ve boru hattı böyle kayıtları eler.
        span = max(1, min(end - start, len(parts), total_weeks + 1 - start))

        # Parçaları span kadar gruba böl.
        per = max(1, -(-len(parts) // span))
        for offset in range(span):
            chunk = parts[offset * per:(offset + 1) * per]
            if not chunk:
                break
            clone = dict(record)
            clone["weekNumber"] = start + offset
            clone["outcomeDescription"] = " ".join(chunk)
            result.append(clone)

    # Aynı haftaya iki kayıt düşmesin.
    seen: set[int] = set()
    unique: list[dict] = []
    for record in sorted(result, key=lambda r: r["weekNumber"]):
        if record["weekNumber"] in seen:
            continue
        seen.add(record["weekNumber"])
        unique.append(record)
    return unique


def extract_code(text: str) -> str | None:
    """'FEL.10.1.1. Felsefenin anlamını...' -> 'FEL.10.1.1'"""
    match = re.match(r"\s*([A-ZÇĞİÖŞÜ]{2,6}\.\d{1,2}(?:\.\d{1,2})+)", clean(text))
    return match.group(1) if match else None


def import_directory(root: str, academic_year: str = "2026-2027",
                     eski_programlar: dict[str, str] | None = None,
                     ) -> tuple[list[dict], list[str]]:
    """`eski_programlar`: {ders adı: eski öğretim programı PDF'i}. MEB'in eski
    programlı yıllık planı kazanımı yazmayıp programa gönderiyorsa ("bkz. EK
    6") kazanımlar o PDF'ten açılır (bkz. eski_tde.py)."""
    # Portal klasor yolundan okunur: "data_sources/dogm_plans" -> dogm.
    # Ayri bir bayrak istemek riskli olurdu; unutulursa kayitlar yanlis
    # kaynakla etiketlenirdi.
    portal = "dogm" if "dogm" in os.path.basename(
        os.path.normpath(root)).lower() else "tymm"
    records: list[dict] = []
    problems: list[str] = []
    date_index = build_date_index(academic_year)
    programlar = {ad: eski_tde.kazanimlar(yol) for ad, yol in (eski_programlar or {}).items()}

    for course_slug in sorted(os.listdir(root)):
        course_dir = os.path.join(root, course_slug)
        if not os.path.isdir(course_dir) or course_slug.startswith("_"):
            continue

        for filename in sorted(os.listdir(course_dir)):
            if not filename.endswith((".xlsx", ".xls")):
                continue
            # macOS arşiv artıkları ('._' önekli) gerçek Excel değildir.
            if filename.startswith("._"):
                continue

            path = os.path.join(course_dir, filename)
            try:
                workbook = open_plan_workbook(path)
            except Exception as error:
                problems.append(f"{filename}: acilamadi ({error})")
                continue

            for sheet_name in workbook.sheetnames:
                sheet_records, sheet_problems = read_sheet(
                    workbook[sheet_name], sheet_name, course_slug, filename,
                    date_index, portal, programlar)
                # TEMEL DİNÎ BİLGİLER (İslam 1-2) SINIF DEĞİL DÜZEY PLANIDIR.
                #
                # "temeldinibilgiler_ortaokul1" adındaki 1 sınıf değil, İslam 1
                # düzeyidir; ortaokulun seçmeli dersidir. Sayı sınıf sanılınca
                # 1. ve 2. sınıf öğretmeninin ders listesine Temel Dinî Bilgiler
                # giriyordu. Düzey planı, okutulabileceği her sınıfa
                # "İslam N" etiketiyle yazılır; hangi sınıfta okutulacağı
                # okulun seçmeli ders kararıdır.
                tdb = re.search(r"temeldinibilgiler_(ortaokul|ortaogretim|ortaoogretim)(\d)", fold(filename))
                if tdb and sheet_records:
                    siniflar = range(5, 9) if tdb.group(1) == "ortaokul" else range(9, 13)
                    etiket = f"İslam {tdb.group(2)}"
                    kopyalar = []
                    for sinif in siniflar:
                        for kayit in sheet_records:
                            kopya = json.loads(json.dumps(kayit))
                            kopya["gradeLevel"] = sinif
                            kopya["publisher"] = etiket
                            kopyalar.append(kopya)
                    sheet_records = kopyalar
                records.extend(sheet_records)
                problems.extend(sheet_problems)
            workbook.close()

    return records, problems


def main() -> int:
    parser = argparse.ArgumentParser(description="TYMM taslak yıllık plan içe aktarıcı")
    parser.add_argument("--dir", default=DEFAULT_DIR)
    parser.add_argument("--output", default=DEFAULT_OUTPUT)
    parser.add_argument("--year", default="2026-2027",
                        help="Takvim eslemesi icin egitim ogretim yili")
    args = parser.parse_args()

    if not os.path.isdir(args.dir):
        print(f"HATA: Klasor yok: {args.dir}")
        print("Once indirin: python scripts/maarif/fetch_tymm_plans.py")
        return 1

    records, problems = import_directory(args.dir, args.year)
    if not records:
        print("HATA: Hicbir plan okunamadi.")
        return 1

    groups = {(r["gradeLevel"], r["subjectName"], r["publisher"]) for r in records}
    grades = sorted({r["gradeLevel"] for r in records})

    print(f"Okunan kayit  : {len(records)}")
    print(f"Ders grubu    : {len(groups)}")
    print(f"Siniflar      : {grades}")

    # Benzersizlik: asil mesele buydu
    by_group: dict[tuple, list[str]] = {}
    for record in records:
        key = (record["gradeLevel"], record["subjectName"], record["publisher"])
        by_group.setdefault(key, []).append(record["outcomeDescription"])
    ratios = [(len(set(v)) / len(v)) for v in by_group.values() if v]
    if ratios:
        strong = sum(1 for r in ratios if r >= 0.9)
        print(f"Benzersizlik  : {strong}/{len(ratios)} grup %90 uzeri")

    if problems:
        print(f"\n{len(problems)} uyari:")
        for problem in problems[:10]:
            print(f"  - {problem}")
        if len(problems) > 10:
            print(f"  ... {len(problems) - 10} uyari daha")

    os.makedirs(os.path.dirname(args.output), exist_ok=True)
    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(records, handle, ensure_ascii=False, indent=2)
    print(f"\nYazildi: {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
