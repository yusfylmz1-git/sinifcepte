"""
SınıfCepte - Kazanım metnini yapılandırılmış parçalara ayırır.

Kaynak planlarda bir haftanın hücresi çoğu zaman TEK bir düz metindir ve
içinde birden fazla kazanım ile onların süreç bileşenleri iç içe geçer:

    "Temel Geometrik Çizimler | MAT.5.1.2. ... a) Nokta, doğru ...
     b) ... MAT.5.1.3. ... a) ... b) ..."

Kart bunu tek paragraf olarak basınca hangi maddenin hangi kazanıma ait
olduğu anlaşılmıyordu. Burada metin şu yapıya çevrilir:

    [
      {"code": "MAT.5.1.2", "text": "...", "steps": ["a) ...", "b) ..."]},
      {"code": "MAT.5.1.3", "text": "...", "steps": [...]},
    ]

Böylece uygulama her kazanımı ayrı bir blok olarak gösterebilir.
"""

from __future__ import annotations

import re

# Kazanım kodu biçimleri kaynaktan kaynağa değişiyor:
#   'MAT.5.1.2.'  (branş öneki + son nokta)
#   'BEO.1.1.4'   (son nokta yok)
#   'MARP11.1.1'  (önek ile sınıf bitişik, son nokta yok)
#   '5.1.2.'      (önek yok)
# Sondaki noktayı ZORUNLU tutmak MARP/BEO gibi kodları görünmez yapıyordu;
# o kayıtlar tek blok kalıp haftalara bölünemiyordu.
_CODE = re.compile(
    # Yabancı dil Maarif kodu: 'ENG.2.1.L1.', 'ENG.5.3.SP2', 'DE.6.1.R1'.
    #
    # EN ÖNDE durmalı: alternatifler soldan denenir ve aşağıdaki tek
    # harfli önek dalı 'ENG.2.1' kısmını kod sanıp '.L1'i metne atıyordu.
    # Pakette bütün İngilizce kazanımlar 'ENG.2.1' koduyla, metinleri
    # 'L1. Pupils can…' diye duruyordu; aynı haftanın tüm kazanımları
    # aynı kodu taşıyordu (7 Kasım 2026 denetimi).
    #
    # Almanca bir alt basamak daha taşır: 'DE.5.1.H1.1.' Önce 'DE.5.1.H1.'
    # eşleşip ardından rakam geldiği için tarih sanılıp atılıyordu; bütün
    # Almanca kazanımlar kodsuz tek blok kalıyordu.
    r"[A-ZÇĞİÖŞÜ]{2,4}\.\d{1,2}\.\d{1,2}\.[A-Z]{1,3}\d{1,2}(?:\.\d{1,2})?\.?"
    # Sayısal önek: 'MAT.11.1.1.', 'BTY.5.1.1.', 'MARP11.1.1', '5.1.2.'
    r"|(?:[A-ZÇĞİÖŞÜ]{2,6}\.?)?\d{1,2}(?:\.\d{1,2}){2,}\.?"
    # Tek harfli önek: 'T.D.5.3.' (yeni Maarif) ve 'T.4.3.1.' (eski).
    #
    # İki ayrı kusuru birden kapatır:
    #  - Türkçe'nin Maarif kodlarında önekten sonra RAKAM değil beceri
    #    harfi gelir (D=dinleme, O=okuma, K=konuşma, Y=yazma). Yalnızca
    #    sayısal desen arandığı için bu kodların HİÇBİRİ görülmüyordu;
    #    `outcomeParts` tek bloğa düşüyor ve PDF haftanın tüm
    #    kazanımlarını tek paragraf hâlinde basıyordu.
    #  - Üstteki sayısal dal en az İKİ harflik önek istiyor, bu yüzden
    #    'T.4.3.1.' de kapsam dışıydı: kalan '4.3.1.' parçasının
    #    önündeki karakter '.' olduğu için konum süzgecine takılıp
    #    eleniyordu (bkz. find_code_positions).
    #  - Temel Matematik 'T.MAT.11.2.1.': ortadaki harf öbeği ÜÇ harf;
    #    {1,2} iken kod görünmüyor, 12 hafta kodsuz kalıyordu.
    r"|[A-ZÇĞİÖŞÜ]{1,4}\.(?:[A-ZÇĞİÖŞÜ]{1,3}|\d{1,2})\.\d{1,2}(?:\.\d{1,2})*\.?"
    # Küçük harfli önek: 'Mü.3.A.4.' (Müzik), 'Mü.8.B.2.'
    #
    # MEB müzik planlarında önek küçük harf taşır ('Mü'). Yalnızca büyük
    # harf arandığı için 140 kayıtta kazanım kodu görünmüyordu.
    r"|M[üÜuU]\.\d{1,2}\.[A-ZÇĞİÖŞÜ]\.\d{1,2}\.?"
    # Önek ile sınıf bitişik + ortada harf: 'ENG5.7.L1.' (İngilizce)
    #
    # İlkokul/ortaokul İngilizce planlarında kod 'ENG5.7.L1' biçiminde:
    # önekten sonra sınıf bitişik, son segment harfle başlıyor. 22 kayıt.
    r"|[A-ZÇĞİÖŞÜ]{1,4}\d{1,2}\.\d{1,2}\.[A-ZÇĞİÖŞÜ]{1,2}\d{0,2}\.?"
    # İki segmentli kod: 'TDE2.2.' (Edebiyat), '1.1.' (İnkılap Tarihi)
    #
    # Üstteki sayısal dal en az ÜÇ segment istiyor ({2,} tekrar); bu
    # yüzden iki segmentli eski kodlar görünmüyordu. 99 kayıt.
    #
    # Önekliyse son nokta isteğe bağlı: MEB TDE 10'da "TDE4.4 Dinleme/
    # izlemede…" yazmış. Kod görünmeyince hafta kodsuz sayılıp aynı
    # haftadaki OTP şeridiyle tam OTP haftasına çevriliyor, içerik
    # atılıyordu. Öneksiz iki parçada nokta şart ("2.5 cm" kod değil).
    # Noktadan sonra tırnak da gelebilir: TDE 11 "TDE1.4.“Bir Diyeceğim
    # Var!” temasında…". Kod görünmeyince TDE1.4 metni TDE1.3'e yapışıyor,
    # TDE1.4 ve TDE4.1'in adımları TDE1.3'ün altına düşüyordu.
    r"|[A-ZÇĞİÖŞÜ]{2,4}\d{1,2}\.\d{1,2}(?:\.(?=[\s“\"‘]|$)|(?=\s|$))"
    # İnkılap 12: "3.8.Atatürk ilke ve inkılaplarını…" (boşluksuz). Kod
    # görünmüyor; 3.8 paketten düşüyor, 4.3 ve 5.1 kodsuz kalıyordu. Bu
    # bitişik biçim yalnız SATIR BAŞINDA kabul edilir (find_code_positions).
    r"|\d{1,2}\.\d{1,2}\.(?=\s|$|[A-ZÇĞİÖŞÜ])"
)
_BITISIK_IKILI = re.compile(r"\d{1,2}\.\d{1,2}\.")

# Süreç bileşeni maddesi: 'a)' 'b)' 'ç)' — Türkçe harfler dâhil.
_STEP = re.compile(r"(?:^|\s)([a-zçğıöşü])\s*\)\s*")


def find_code_positions(text: str) -> list[tuple[int, str]]:
    """Metindeki gerçek kazanım kodu başlangıçlarını döner.

    Kodun ORTASINDAN eşleşme elenir: '10.1.1.1.' içinde '1.1.1.' de
    desene uyar; önündeki karakter rakam veya nokta ise atlanır.
    """
    positions: list[tuple[int, str]] = []
    for match in _CODE.finditer(text):
        begin = match.start()
        if begin > 0 and text[begin - 1] not in " \t\n|(":
            continue
        # Ardından rakam geliyorsa kod değil TARİHTİR: "19.09.2022" içinde
        # "19.09.20" desene uyuyordu (pakette 320 sahte kazanım).
        if match.end() < len(text) and text[match.end()].isdigit():
            continue
        # Bitişik iki parçalı öneksiz kod ("3.8.Atatürk") yalnız satır başında:
        # metin içi "Şekil 1.2.Tablo" kod değildir.
        if (_BITISIK_IKILI.fullmatch(match.group()) and match.end() < len(text)
                and text[match.end()].isalpha() and begin > 0 and text[begin - 1] != "\n"):
            continue
        positions.append((begin, match.group().rstrip(".")))
    return positions


def split_steps(text: str) -> tuple[str, list[str]]:
    """Gövdeyi 'a) ... b) ...' maddelerine ayırır.

    Döner: (maddelerden önceki açıklama, madde listesi)
    """
    # Yalnızca SIRASI UYAN harf yeni madde başlatır: "a" (yeni kazanımın
    # ilk maddesi) ya da bir öncekinden en çok üç harf ileride olan harf
    # (MEB temaya göre madde seçip harfi korur: a, c, ç). Matematik
    # formüllerindeki "(x − r) ± s" içindeki "r)" madde sanılıyordu ve
    # formül ortasından bölünüyordu (Matematik 10-11 FL).
    #
    # SATIR BAŞINDAKİ (ya da metnin başındaki) madde hangi harfle olursa
    # olsun maddedir. MEB bir kazanımın adımlarını haftalara ve temalara
    # böler, harfi korur: bir haftaya yalnız "h)" düşebilir (Matematik 3:
    # MAT.3.2.6 "h) Genellemenin geçerliliğini…"), Türkçe 1'de bir temanın
    # ilk adımı "e)" olabilir. Önce ilk madde a–ç olmalıydı ve bu adımlar
    # sessizce düşüyordu. Formül içindeki "r)" satır ortasındadır; satır
    # içi maddeler için eski sıra kuralı korunur. Satır bilgisi için metin
    # satır sonlarıyla gelmeli (parse_outcomes korur).
    sira = "abcçdefgğhıijklmnoöprsştuüvyz"
    marks = []
    onceki = None
    for m in _STEP.finditer(text):
        s = sira.find(m.group(1))
        satir_basi = not text[:m.start(1)].strip(" \t") or text[:m.start(1)].rstrip(" \t").endswith("\n")
        # Açık parantez içindeki "b)" formül parçasıdır: Matematik 8 "a) (a ± b)²
        # = a² ± 2ab + b²…" adımı "a) (a ±" ve "b) ² = …" diye bölünüyordu.
        if not satir_basi:
            onceki_metin = text[marks[-1].end() if marks else 0: m.start(1)]
            if onceki_metin.count("(") > onceki_metin.count(")"):
                continue
        if m.group(1) == "a" or (onceki is not None and onceki < s <= onceki + 3) \
                or (onceki is None and (s <= 3 or satir_basi)) \
                or (satir_basi and onceki is not None and s > onceki):
            marks.append(m)
            onceki = s
    if not marks:
        return re.sub(r"\s+", " ", text).strip(), []

    head = re.sub(r"\s+", " ", text[:marks[0].start()]).strip()
    steps: list[str] = []
    for index, match in enumerate(marks):
        finish = marks[index + 1].start() if index + 1 < len(marks) else len(text)
        piece = text[match.start():finish].strip(" |\n\t")
        if piece:
            # "b)Birimleri" (MEB yazımı, Fizik 9) -> "b) Birimleri"
            # "a) a) Die Schüler…" (Almanca 6, işaret iki kez yazılmış) -> "a) Die…"
            steps.append(re.sub(r"^([a-zçğıöşü])\s*\)\s*(?:\1\s*\)\s*)*", r"\1) ", re.sub(r"\s+", " ", piece)))
    return head, steps


def parse_outcomes(text: str) -> list[dict]:
    """Kazanım metnini yapılandırılmış bloklara ayırır."""
    if not text or not text.strip():
        return []

    # Satır sonları KORUNUR (madde satır başında mı? bkz. split_steps);
    # çıktı metinleri yine tek satırdır.
    cleaned = re.sub(r"[^\S\n]+", " ", text)
    cleaned = re.sub(r" ?\n\s*", "\n", cleaned).strip()
    positions = find_code_positions(cleaned)

    # Kod yoksa: tüm metin tek blok, yine de maddelere ayrılır.
    if not positions:
        head, steps = split_steps(cleaned)
        return [{"code": None, "text": head, "steps": steps}]

    blocks: list[dict] = []

    # İlk kodun önündeki metin ünite/konu başlığıdır; ayrı tutulur.
    lead = re.sub(r"\s+", " ", cleaned[:positions[0][0]]).strip(" |")

    for index, (begin, code) in enumerate(positions):
        finish = positions[index + 1][0] if index + 1 < len(positions) else len(cleaned)
        chunk = cleaned[begin:finish].strip(" |\n")
        # Kodun kendisini gövdeden düş.
        body = chunk[len(code):].lstrip(" .|").strip()
        head, steps = split_steps(body)
        blocks.append({"code": code, "text": head, "steps": steps})

    if lead and blocks:
        blocks[0]["lead"] = lead
    return blocks


def outcome_codes(text: str) -> list[str]:
    """Metindeki benzersiz kazanım kodları (sırayı korur). Satır sonları
    korunur: bitişik kod ("3.8.Atatürk") yalnız satır başında kabul edilir."""
    return list(dict.fromkeys(code for _, code in find_code_positions(
        re.sub(r"[^\S\n]+", " ", text or ""))))


__all__ = ["parse_outcomes", "outcome_codes", "find_code_positions", "split_steps"]
