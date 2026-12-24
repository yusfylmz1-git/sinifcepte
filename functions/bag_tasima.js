/**
 * Öğretmenin kendi öğrencileri arasında veli bağı taşıma ve sınıf erişimi
 * güvencesi (A5, 23 Aralık 2026).
 *
 * ## baglariTasi: iki iş, tek fonksiyon
 * 1. Yeniden eşleştirme (Ö3, H2, H3): telefon yedeksiz değişti, sınıf
 *    silinip Excel'den yeniden yüklendi ya da eski yedek geri yüklendi.
 *    Öğrenci telefonda YENİ kimlik aldı; veliler eski kimliğe bağlı kaldı
 *    ("Eski kayıtlar"). Eşleşen öğrenciye taşınır, veli kod girmez.
 * 2. Şube taşıma (Ö4): öğrenci aynı öğretmenin başka şubesine geçti.
 *    Öğrenci aynı (`eski == yeni`), bağın sınıfı ve erişim değişir.
 *    Ad/numara düzeltme (Ö11, 24 Aralık 2026) da bu yoldan gelir: öğrenci
 *    ve sınıf aynı, bağdaki ad ve numara ile koddaki ad güncellenir
 *    (yoksa veli çocuğunu eski, yanlış adıyla görmeye devam ediyordu).
 *    Eskiden telefon bağları kendi YEREL listesinde arıyordu (öğretmende
 *    boş; bağ velinin telefonunda) ve kural da öğretmene velinin bağını
 *    değiştirtmiyordu: taşıma hiç olmuyor, veli eski şubede kalıyordu.
 *
 * Kurallar öğretmenin velinin adına bağ yazmasına izin vermez (doğru
 * olarak); taşımayı iki öğrencinin de çağıranın olduğunu denetleyen
 * sunucu yapar. Öğrenci listesi buluta gitmez: eşleştirme telefonda
 * yapılır, buraya yalnız kimlik çiftleri gelir.
 *
 * Kullanıcı kararı (23 Aralık 2026): yeniden eşleştirmede veli hiçbir şey
 * görmez. Eski bağın notu `tasindi` sebebiyle yazılır; veli uygulaması bu
 * sebepte pencere açmadan eski kaydı siler.
 *
 * Tekrar çağrılabilir: taşınmış bağ bir daha taşınmaz, yerindeki bağa
 * aynı değer yazılır. Telefon internetsizken işi saklayıp sonra yeniden
 * dener (bekleyen işler).
 *
 * ## bagSilindi: erişim güvencesi (İ6)
 * Bir bağ silinince velinin o sınıfta başka etkin bağı var mı bakılır:
 * yoksa duyuru erişimi silinir, varsa erişimin durduğundan emin olunur.
 * Telefonların "kardeşi var mı" hesabı yanlış çıksa ya da yarıda kalsa
 * bile erişim bağlarla tutarlı kalır.
 */
import { DevirHatasi } from './devir.js';

const TOPLU_SINIR = 400;
const EN_COK_TASIMA = 300;
const ANAHTAR = '[A-Za-z0-9]+';

const etkin = (v) => (v?.status ?? 'active') === 'active';

/** Girdiyi denetler: her kimlik çağıranın, liste tekrarsız. */
function tasimalariOku(uid, girdi) {
  const liste = Array.isArray(girdi?.tasimalar) ? girdi.tasimalar : null;
  if (!liste || liste.length === 0 || liste.length > EN_COK_TASIMA) {
    throw new DevirHatasi('gecersiz-tasima', 'Taşıma listesi geçersiz.');
  }
  const stu = new RegExp(`^stu_${uid}_${ANAHTAR}$`);
  const cls = new RegExp(`^cls_${uid}_${ANAHTAR}$`);
  const harita = new Map();
  const yeniler = new Set();
  for (const t of liste) {
    const eski = String(t?.eski ?? '');
    const yeni = String(t?.yeni ?? '');
    const sinif = String(t?.sinif ?? '');
    if (!stu.test(eski) || !stu.test(yeni) || harita.has(eski) || yeniler.has(yeni)) {
      throw new DevirHatasi('gecersiz-tasima', 'Taşıma listesi geçersiz.');
    }
    if (!cls.test(sinif)) {
      throw new DevirHatasi('gecersiz-sinif', 'Sınıf size ait değil.');
    }
    const okulNo = Number(t?.okulNo ?? 0);
    harita.set(eski, {
      yeni,
      sinif,
      sinifAdi: String(t?.sinifAdi ?? '').slice(0, 40),
      ogrenciAdi: String(t?.ogrenciAdi ?? '').slice(0, 80),
      okulNo: Number.isInteger(okulNo) && okulNo > 0 ? okulNo : 0,
    });
    yeniler.add(yeni);
  }
  return harita;
}

export async function baglariTasi(db, uid, girdi, simdi = new Date()) {
  const harita = tasimalariOku(uid, girdi);

  // Hedef odalar var ve çağıranın (telefon önce odayı kurar).
  for (const sinif of new Set([...harita.values()].map((t) => t.sinif))) {
    const oda = await db.collection('class_rooms').doc(sinif).get();
    if (!oda.exists || oda.data().teacherUid !== uid) {
      throw new DevirHatasi('oda-yok', 'Sınıfın bulut odası yok.');
    }
  }

  // Öğretmenin bütün bağları: sınıf erişimi bunlardan hesaplanır (bir
  // sınıftaki bütün bağlar o sınıfın öğretmenine aittir).
  const bagSnap = await db.collection('parent_links').where('teacherUid', '==', uid).get();
  const once = new Map();
  for (const d of bagSnap.docs) {
    if (etkin(d.data())) once.set(d.id, d.data());
  }

  const zaman = simdi.toISOString();
  const sonra = new Map(once);
  const yazilacak = [];
  const silinecek = [];
  const etkilenenVeli = new Set();
  const tasinanOgrenci = new Set();
  let tasinan = 0;

  for (const [id, v] of once) {
    const t = harita.get(v.studentCloudId);
    const veli = String(v.parentUid ?? '');
    if (!t || !veli) continue;
    const ad = t.ogrenciAdi || String(v.studentName ?? '');
    const no = t.okulNo || Number(v.studentNumber ?? 0);
    const sinifAdi = t.sinifAdi || String(v.className ?? '');

    if (t.yeni === v.studentCloudId) {
      // Şube taşıma ya da ad/numara düzeltme: bağ yerinde, değişen alanlar
      // yazılır.
      const degisen = {};
      if (v.classCloudId !== t.sinif) degisen.classCloudId = t.sinif;
      if (v.className !== sinifAdi) degisen.className = sinifAdi;
      if (t.ogrenciAdi && v.studentName !== t.ogrenciAdi) degisen.studentName = t.ogrenciAdi;
      if (t.okulNo && Number(v.studentNumber ?? 0) !== t.okulNo) degisen.studentNumber = t.okulNo;
      if (Object.keys(degisen).length === 0) continue;
      sonra.set(id, { ...v, ...degisen });
      yazilacak.push([db.collection('parent_links').doc(id), degisen, true]);
    } else {
      // Yeniden eşleştirme: yeni öğrenciye yeni bağ, eskisi silinir.
      const yeniId = `${veli}_${t.yeni}`;
      if (!sonra.has(yeniId)) {
        const yeniBag = {
          ...v,
          studentCloudId: t.yeni,
          studentName: ad,
          studentNumber: no,
          classCloudId: t.sinif,
          className: sinifAdi,
          teacherUid: uid,
          codeHash: '',
          status: 'active',
          tasindiFrom: v.studentCloudId,
          tasindiAt: zaman,
        };
        sonra.set(yeniId, yeniBag);
        yazilacak.push([db.collection('parent_links').doc(yeniId), yeniBag, false]);
      }
      sonra.delete(id);
      silinecek.push(db.collection('parent_links').doc(id));
      yazilacak.push([
        db.collection('parent_link_endings').doc(id),
        {
          parentUid: veli,
          studentCloudId: v.studentCloudId,
          teacherUid: uid,
          studentName: String(v.studentName ?? ''),
          reason: 'tasindi',
          at: zaman,
        },
        false,
      ]);
    }
    etkilenenVeli.add(veli);
    tasinanOgrenci.add(t.yeni);
    tasinan += 1;
  }

  // Sınıf erişimi: etkilenen her veli için önceki ve sonraki sınıflar.
  const siniflar = (harita2, veli) => {
    const m = new Map();
    for (const v of harita2.values()) {
      if (v.parentUid === veli && v.classCloudId) m.set(v.classCloudId, v.studentCloudId);
    }
    return m;
  };
  for (const veli of etkilenenVeli) {
    const onceki = siniflar(once, veli);
    const sonraki = siniflar(sonra, veli);
    for (const [sinif, ogrenci] of sonraki) {
      if (onceki.has(sinif)) continue;
      yazilacak.push([
        db.collection('parent_class_access').doc(`${veli}_${sinif}`),
        { parentUid: veli, classCloudId: sinif, studentCloudId: ogrenci, grantedAt: zaman },
        false,
      ]);
    }
    for (const sinif of onceki.keys()) {
      if (!sonraki.has(sinif)) silinecek.push(db.collection('parent_class_access').doc(`${veli}_${sinif}`));
    }
  }

  // Kodlar: yeniden eşleştirmede eski öğrencinin kodu kapanır (o kodla
  // bir daha eski kimliğe bağ kurulmasın); şube taşımada kod yeni şubeye
  // geçer (kodu sonra giren veli doğru sınıfa bağlansın).
  const kodSnap = await db.collection('parent_tokens').where('teacherUid', '==', uid).get();
  let kod = 0;
  for (const d of kodSnap.docs) {
    const t = harita.get(d.data().studentCloudId);
    if (!t) continue;
    if (t.yeni === d.data().studentCloudId) {
      const degisen = {};
      if (d.data().classCloudId !== t.sinif) {
        degisen.classCloudId = t.sinif;
        degisen.className = t.sinifAdi || d.data().className || '';
      }
      // Kodu sonra giren veli doğru adı görsün (numara koda yazılmaz).
      if (t.ogrenciAdi && d.data().studentName !== t.ogrenciAdi) degisen.studentName = t.ogrenciAdi;
      if (Object.keys(degisen).length === 0) continue;
      yazilacak.push([d.ref, degisen, true]);
    } else {
      silinecek.push(d.ref);
    }
    kod += 1;
  }

  // Önce yeni kayıtlar, sonra silmeler: yarıda kalırsa veli kaybolmaz,
  // yeniden çağrılınca kalanlar tamamlanır.
  const islemler = [
    ...yazilacak.map(([r, veri, birlestir]) => (b) => (birlestir ? b.set(r, veri, { merge: true }) : b.set(r, veri))),
    ...silinecek.map((r) => (b) => b.delete(r)),
  ];
  for (let i = 0; i < islemler.length; i += TOPLU_SINIR) {
    const toplu = db.batch();
    for (const f of islemler.slice(i, i + TOPLU_SINIR)) f(toplu);
    await toplu.commit();
  }

  return { tasinan, ogrenci: tasinanOgrenci.size, kod };
}

/**
 * Silinen bağdan sonra velinin o sınıftaki duyuru erişimini bağlarla
 * eşitler. Dönüş, test ve günlük için ne yapıldığını söyler.
 *
 * İşlem (transaction) içinde: aynı velinin aynı sınıftaki iki bağı aynı
 * anda silinince (hesap silme, toplu kaldırma) bir tetik ötekinin
 * silindiğini görmeden erişimi geri kurabilirdi; sonuç, bağı olmayan bir
 * erişim olurdu. İşlem okuduğu bağlar değişirse baştan çalışır.
 */
export async function bagSilindi(db, silinen, simdi = new Date()) {
  const veli = String(silinen?.parentUid ?? '');
  const sinif = String(silinen?.classCloudId ?? '');
  if (!veli || !sinif) return 'eksik';
  const sorgu = db
    .collection('parent_links')
    .where('parentUid', '==', veli)
    .where('classCloudId', '==', sinif);
  const ref = db.collection('parent_class_access').doc(`${veli}_${sinif}`);
  return db.runTransaction(async (t) => {
    const kalan = await t.get(sorgu);
    const etkinler = kalan.docs.filter((d) => etkin(d.data()));
    const erisim = await t.get(ref);
    if (etkinler.length === 0) {
      if (erisim.exists) t.delete(ref);
      return 'silindi';
    }
    if (erisim.exists) return 'yerinde';
    t.set(ref, {
      parentUid: veli,
      classCloudId: sinif,
      studentCloudId: String(etkinler[0].data().studentCloudId ?? ''),
      grantedAt: simdi.toISOString(),
    });
    return 'kuruldu';
  });
}
