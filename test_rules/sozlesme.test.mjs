/**
 * Uygulama ↔ kural sözleşmesi.
 *
 * `rules.test.mjs` kural motoruna kendi elle yazdığı belgeleri verir;
 * uygulamanın gerçekte ne gönderdiğini bilmez. Bu dosya ise Dart
 * tarafının ÜRETTİĞİ yazımları (`fixtures/*.json`) olduğu gibi gönderir.
 *
 * 23 Kasım 2026: veli kodu girince bağ buluta yazılamıyordu; uygulama
 * bağ belgesine `codeHash` koymuyor, kural onu şart koşuyordu. İki taraf
 * da kendi testinden geçiyordu. Fixture'ı üreten Dart testi:
 * `test/veli_bag_sozlesme_test.dart`.
 *
 * Ayrı proje kimliği: `rules.test.mjs` ile paralel koşarken birbirinin
 * verisini silmesin.
 */
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  limit,
  query,
  serverTimestamp,
  setDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const sozlesme = JSON.parse(
  readFileSync(new URL('./fixtures/veli_bag_yazimlari.json', import.meta.url), 'utf8'),
);
const KOD = sozlesme.kod;
const TOKEN = sozlesme.token;
const OGRETMEN = TOKEN.teacherUid;
const SINIF = TOKEN.classCloudId;
const OGRENCI = TOKEN.studentCloudId;
const [ILK, IKINCI] = sozlesme.senaryolar;

let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: 'sinifcepte-sozlesme',
    firestore: {
      rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8'),
      host: '127.0.0.1',
      port: 8080,
    },
  });
});

after(async () => {
  await testEnv?.cleanup();
});

const db = (uid) => testEnv.authenticatedContext(uid).firestore();

/** Uygulamanın `commitBatch`'i gibi: null silme, kalanı merge ile set. */
function topluYaz(firestore, yazimlar) {
  const b = writeBatch(firestore);
  for (const { yol, veri } of yazimlar) {
    const ref = doc(firestore, yol);
    if (veri === null) b.delete(ref);
    else b.set(ref, veri, { merge: true });
  }
  return b.commit();
}

/** Öğretmenin kod üretince yazdıkları (sınıf odası, kadro, token). */
async function ogretmenKodYayimlar() {
  const t = db(OGRETMEN);
  await assertSucceeds(
    topluYaz(t, [
      { yol: `class_rooms/${SINIF}`, veri: { classCloudId: SINIF, teacherUid: OGRETMEN } },
      {
        yol: `class_rooms/${SINIF}/staff/${OGRETMEN}`,
        veri: { teacherUid: OGRETMEN, isHomeroom: true, branch: 'Sınıf Öğretmeni' },
      },
      { yol: `parent_tokens/${KOD}`, veri: { ...TOKEN } },
    ]),
  );
}

function mesaj(veli) {
  return {
    studentCloudId: OGRENCI,
    parentUserId: veli,
    authorRole: 'parent',
    authorName: 'Ayşe YILMAZ',
    authorUid: veli,
    teacherUid: OGRETMEN,
    body: 'Merhaba hocam',
    createdAt: '2026-11-23T12:01:00.000Z',
  };
}

describe('Veli bağlantısı: uygulamanın gönderdiği yazımlar', () => {
  beforeEach(async () => {
    await testEnv.clearFirestore();
    await ogretmenKodYayimlar();
  });

  it('ilk veli bağlanır, öğretmen görür, veli mesaj yazar', async () => {
    const v = db(ILK.veli);
    await assertSucceeds(topluYaz(v, ILK.yazimlar));

    // Öğretmenin "bağlı veliler" sorgusu (fetchClassParentLinks).
    const snap = await assertSucceeds(
      getDocs(
        query(
          collection(db(OGRETMEN), 'parent_links'),
          where('classCloudId', '==', SINIF),
          where('teacherUid', '==', OGRETMEN),
        ),
      ),
    );
    assert.deepEqual(snap.docs.map((d) => d.id), [`${ILK.veli}_${OGRENCI}`]);

    await assertSucceeds(
      setDoc(doc(v, `class_rooms/${SINIF}/messages/m1`), mesaj(ILK.veli)),
    );
  });

  it('ikinci veli de bağlanır (anne ve baba aynı kod)', async () => {
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
    await assertSucceeds(topluYaz(db(IKINCI.veli), IKINCI.yazimlar));
    await assertSucceeds(
      setDoc(doc(db(IKINCI.veli), `class_rooms/${SINIF}/messages/m2`), mesaj(IKINCI.veli)),
    );
  });
});

describe('Veli bağlantısı: kuralın kapattığı yollar', () => {
  beforeEach(async () => {
    await testEnv.clearFirestore();
    await ogretmenKodYayimlar();
  });

  const bagYazimi = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_links/'));
  const sayacYazimi = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_tokens/'));

  it('KRİTİK: sayaç artırılmadan bağ kurulamaz (veli sınırı aşılmasın)', async () => {
    await assertFails(topluYaz(db(ILK.veli), [bagYazimi()]));
  });

  it('KRİTİK: sayaç birden fazla atlatılamaz', async () => {
    const sayac = { ...sayacYazimi(), veri: { ...sayacYazimi().veri, linkedParentCount: 2 } };
    await assertFails(topluYaz(db(ILK.veli), [bagYazimi(), sayac]));
  });

  it('KRİTİK: sınır doluysa üçüncü veli bağlanamaz', async () => {
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
    await assertSucceeds(topluYaz(db(IKINCI.veli), IKINCI.yazimlar));
    const ucuncu = 'parentZeynep';
    const yazimlar = IKINCI.yazimlar.map((y) => {
      const yol = y.yol.replace(IKINCI.veli, ucuncu);
      if (y.veri === null) return { yol, veri: null };
      const veri = { ...y.veri };
      if ('parentUid' in veri) veri.parentUid = ucuncu;
      if ('linkedParentCount' in veri) veri.linkedParentCount = 3;
      return { yol, veri };
    });
    await assertFails(topluYaz(db(ucuncu), yazimlar));
  });

  it('KRİTİK: veli token belgesinin başka alanını değiştiremez', async () => {
    const sayac = {
      ...sayacYazimi(),
      veri: { ...sayacYazimi().veri, maxLinkedParents: 99 },
    };
    await assertFails(topluYaz(db(ILK.veli), [bagYazimi(), sayac, ILK.yazimlar[1]]));
  });

  it('KRİTİK: bağ kurmadan sayaç artırılamaz', async () => {
    await assertFails(topluYaz(db(ILK.veli), [sayacYazimi()]));
  });

  it('bağdan sonra token hâlâ okunabilir (sınır mesajı için)', async () => {
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
    const t = await assertSucceeds(getDoc(doc(db(ILK.veli), `parent_tokens/${KOD}`)));
    assert.equal(t.data().linkedParentCount, 1);
  });
});

describe('Öğretmen: eski kayda bağlı velileri bulur ve kaldırır (1 Aralık 2026)', () => {
  // Sınıf silinince bağlar bulutta kalıyordu; öğretmen yalnız bugünkü
  // sınıflarını sorguladığı için göremiyordu. Uygulama artık bağları
  // `teacherUid == kendisi` ile sorgular ve bağ, erişim, kodu AYRI
  // yazmalarla siler (cloud_token_repository.dart: ogretmeninBaglari,
  // bagiKaldir).
  beforeEach(async () => {
    await testEnv.clearFirestore();
    await ogretmenKodYayimlar();
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
  });

  const bagYolu = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_links/')).yol;
  const erisimYolu = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_class_access/')).yol;

  it('öğretmen bütün bağlarını yalnız kendi kimliğiyle sorgular', async () => {
    const snap = await assertSucceeds(
      getDocs(query(collection(db(OGRETMEN), 'parent_links'), where('teacherUid', '==', OGRETMEN))),
    );
    assert.equal(snap.size, 1);
  });

  it('KRİTİK: başka öğretmen bu sorguyu yapamaz', async () => {
    await assertFails(
      getDocs(query(collection(db('teacherMehmet'), 'parent_links'), where('teacherUid', '==', OGRETMEN))),
    );
  });

  it('öğretmen bağı, erişimi ve kodu silebilir; veli artık mesaj yazamaz', async () => {
    const t = db(OGRETMEN);
    await assertSucceeds(topluYaz(t, [{ yol: bagYolu(), veri: null }]));
    await assertSucceeds(topluYaz(t, [{ yol: erisimYolu(), veri: null }]));
    await assertSucceeds(topluYaz(t, [{ yol: `parent_tokens/${KOD}`, veri: null }]));
    await assertFails(
      setDoc(doc(db(ILK.veli), `class_rooms/${SINIF}/messages/m9`), mesaj(ILK.veli)),
    );
  });

  it('olmayan belgeyi silmek reddedilir (bu yüzden yazmalar ayrı)', async () => {
    const t = db(OGRETMEN);
    await assertSucceeds(topluYaz(t, [{ yol: erisimYolu(), veri: null }]));
    await assertFails(topluYaz(t, [{ yol: erisimYolu(), veri: null }]));
  });
});

describe('Aynı velinin aynı sınıfta ikinci çocuğu (1 Aralık 2026)', () => {
  // Sahada: Abdullatif'e bağlı veli, aynı 5-A'daki Yusuf Emre'nin yeni
  // kodunu girince "Bağlantı kaydedilemedi (IZIN)" gördü. Erişim kaydı
  // ilk çocuktan zaten vardı; yeniden yazmak güncelleme sayılıyor ve
  // kural veliye güncelleme izni vermiyor. Uygulama artık var olan erişimi
  // yazmıyor (cloud_token_repository.dart: erisimVar).
  const IK = sozlesme.ikinciCocuk;

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await ogretmenKodYayimlar();
    await assertSucceeds(
      topluYaz(db(OGRETMEN), [{ yol: `parent_tokens/${IK.kod}`, veri: { ...IK.token } }]),
    );
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
  });

  it('ikinci çocuğa bağlanır ve ona mesaj yazar', async () => {
    const v = db(IK.veli);
    await assertSucceeds(topluYaz(v, IK.yazimlar));
    await assertSucceeds(
      setDoc(doc(v, `class_rooms/${SINIF}/messages/m_ikinci`), {
        ...mesaj(IK.veli),
        studentCloudId: IK.token.studentCloudId,
      }),
    );
  });

  it('eski davranış: var olan erişimi yeniden yazmak bütün bağı düşürür', async () => {
    const erisim = ILK.yazimlar.find((y) => y.yol.startsWith('parent_class_access/'));
    await assertFails(
      topluYaz(db(IK.veli), [
        ...IK.yazimlar,
        { yol: erisim.yol, veri: { ...erisim.veri, studentCloudId: IK.token.studentCloudId } },
      ]),
    );
  });
});

describe('Kalıcı rastgele bulut kimliği (A1, 1 Aralık 2026)', () => {
  // Yeni sınıf ve öğrenciler `cls_{uid}_r…` kimliği alır (yerel numaradan
  // türemez). Kurallar yalnız öğretmen önekine bakar; uygulamanın aynı
  // yazımları bu kimlikle de geçmeli, sahiplik de aynen korunmalı.
  const RA = sozlesme.rastgeleAnahtar;
  const SINIF_R = RA.token.classCloudId;
  const OGRENCI_R = RA.token.studentCloudId;

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await assertSucceeds(
      topluYaz(db(OGRETMEN), [
        { yol: `class_rooms/${SINIF_R}`, veri: { classCloudId: SINIF_R, teacherUid: OGRETMEN } },
        {
          yol: `class_rooms/${SINIF_R}/staff/${OGRETMEN}`,
          veri: { teacherUid: OGRETMEN, isHomeroom: true, branch: 'Sınıf Öğretmeni' },
        },
        { yol: `parent_tokens/${RA.kod}`, veri: { ...RA.token } },
      ]),
    );
  });

  it('KRİTİK: veli rastgele kimlikli sınıfa bağlanır, öğretmen görür, veli mesaj yazar', async () => {
    const v = db(RA.veli);
    await assertSucceeds(topluYaz(v, RA.yazimlar));
    const snap = await assertSucceeds(
      getDocs(
        query(
          collection(db(OGRETMEN), 'parent_links'),
          where('classCloudId', '==', SINIF_R),
          where('teacherUid', '==', OGRETMEN),
        ),
      ),
    );
    assert.deepEqual(snap.docs.map((d) => d.id), [`${RA.veli}_${OGRENCI_R}`]);
    await assertSucceeds(
      setDoc(doc(v, `class_rooms/${SINIF_R}/messages/m_r`), {
        ...mesaj(RA.veli),
        studentCloudId: OGRENCI_R,
      }),
    );
  });

  it('KRİTİK: başka öğretmen rastgele kimlikli odayı sahiplenemez', async () => {
    await assertFails(
      setDoc(doc(db('teacherMehmet'), `class_rooms/${SINIF_R}`), {
        classCloudId: SINIF_R,
        teacherUid: 'teacherMehmet',
      }),
    );
  });
});

describe('Veli kendi bağlarını buluttan okur ve kaldırır (A2, 1 Aralık 2026)', () => {
  // V2: çocuk listesi yalnız telefondan okunuyordu; veli telefon
  // değiştirince çocukları görünmüyordu. V1: velinin "kaldır"ı yalnız
  // telefonda kalıyordu, öğretmen veliyi hâlâ bağlı görüyordu.
  // Uygulamanın sorgusu: velininBaglari (cloud_token_repository.dart).
  const bagYolu = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_links/')).yol;
  const erisimYolu = () => ILK.yazimlar.find((y) => y.yol.startsWith('parent_class_access/')).yol;

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await ogretmenKodYayimlar();
    await assertSucceeds(topluYaz(db(ILK.veli), ILK.yazimlar));
  });

  it('KRİTİK: veli kendi bağlarını parentUid sorgusuyla listeler', async () => {
    const snap = await assertSucceeds(
      getDocs(
        query(collection(db(ILK.veli), 'parent_links'), where('parentUid', '==', ILK.veli), limit(50)),
      ),
    );
    assert.deepEqual(snap.docs.map((d) => d.id), [`${ILK.veli}_${OGRENCI}`]);
  });

  it('KRİTİK: başkası velinin bağlarını listeleyemez', async () => {
    await assertFails(
      getDocs(query(collection(db('kotuNiyetli'), 'parent_links'), where('parentUid', '==', ILK.veli))),
    );
  });

  it('KRİTİK: süzgeçsiz sorgu reddedilir (bütün bağlar taranamaz)', async () => {
    await assertFails(getDocs(query(collection(db(ILK.veli), 'parent_links'), limit(50))));
  });

  it('veli bağını ve erişimini bulutta kaldırır; öğretmen görmez, veli yazamaz', async () => {
    const v = db(ILK.veli);
    await assertSucceeds(topluYaz(v, [{ yol: bagYolu(), veri: null }]));
    await assertSucceeds(topluYaz(v, [{ yol: erisimYolu(), veri: null }]));
    const snap = await assertSucceeds(
      getDocs(
        query(
          collection(db(OGRETMEN), 'parent_links'),
          where('classCloudId', '==', SINIF),
          where('teacherUid', '==', OGRETMEN),
        ),
      ),
    );
    assert.equal(snap.size, 0);
    await assertFails(setDoc(doc(v, `class_rooms/${SINIF}/messages/m_k`), mesaj(ILK.veli)));
  });

  it('veli kodu kapatamaz (kod yalnız öğretmende kapanır)', async () => {
    await assertFails(topluYaz(db(ILK.veli), [{ yol: `parent_tokens/${KOD}`, veri: null }]));
  });

  it('öğretmen tek veliyi kaldırmadan önce bağ belgesinden kodun özetini okur', async () => {
    const d = await assertSucceeds(getDoc(doc(db(OGRETMEN), bagYolu())));
    assert.equal(d.data().codeHash, KOD);
  });
});

describe('Kapanan bağın sebep notu (V9, 22 Aralık 2026)', () => {
  // Öğretmen bağı kapatırken sebebi yazar (mezun, nakil, kayıt silindi,
  // kaldırıldı); veli okur, sebebi söyler ve siler. Uygulama:
  // CloudTokenRepository.bagiKaldir(sebep:) ve bagKapanisi/bagKapanisiniSil.
  const id = () => `${ILK.veli}_${OGRENCI}`;
  const not = (ek = {}) => ({
    parentUid: ILK.veli,
    studentCloudId: OGRENCI,
    teacherUid: OGRETMEN,
    studentName: 'Ali YILMAZ',
    reason: 'mezun',
    at: '2027-06-20T10:00:00.000Z',
    ...ek,
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
  });

  it('KRİTİK: öğretmen kendi öğrencisi için sebep yazar; veli okur ve siler', async () => {
    await assertSucceeds(setDoc(doc(db(OGRETMEN), `parent_link_endings/${id()}`), not()));
    const d = await assertSucceeds(getDoc(doc(db(ILK.veli), `parent_link_endings/${id()}`)));
    assert.equal(d.data().reason, 'mezun');
    await assertSucceeds(deleteDoc(doc(db(ILK.veli), `parent_link_endings/${id()}`)));
  });

  it('KRİTİK: başka öğretmen bu öğrenci için not yazamaz', async () => {
    await assertFails(
      setDoc(doc(db('teacherMehmet'), `parent_link_endings/${id()}`), not({ teacherUid: 'teacherMehmet' })),
    );
  });

  it('KRİTİK: başka veli notu okuyamaz, kimse listeleyemez', async () => {
    await assertSucceeds(setDoc(doc(db(OGRETMEN), `parent_link_endings/${id()}`), not()));
    await assertFails(getDoc(doc(db(IKINCI.veli), `parent_link_endings/${id()}`)));
    await assertFails(getDocs(query(collection(db(ILK.veli), 'parent_link_endings'), limit(10))));
  });

  it('başka öğretmenin şubesine geçiş ("sube", Ö5) sebebi yazılabilir', async () => {
    await assertSucceeds(setDoc(doc(db(OGRETMEN), `parent_link_endings/${id()}`), not({ reason: 'sube' })));
    await assertSucceeds(setDoc(doc(db(OGRETMEN), `parent_link_endings/${id()}`), not({ reason: 'tayin' })));
  });

  it('bilinmeyen sebep, fazla alan ve kimlik uyuşmazlığı reddedilir', async () => {
    const t = db(OGRETMEN);
    await assertFails(setDoc(doc(t, `parent_link_endings/${id()}`), not({ reason: 'baska' })));
    await assertFails(setDoc(doc(t, `parent_link_endings/${id()}`), not({ telefon: '0555' })));
    await assertFails(setDoc(doc(t, `parent_link_endings/${IKINCI.veli}_${OGRENCI}`), not()));
  });
});

describe('Sınıf devri (Ö10, 22 Aralık 2026)', () => {
  // Eski öğretmen devir kodu belgesini yazar; yeni öğretmen kodu girer,
  // fonksiyon (Admin SDK) velileri taşır. Buradaki testler kuralı ve
  // taşınan bağın gerçek kurallarla çalıştığını sınar.
  const KOD_OZETI = 'f'.repeat(64);
  const YENI = 'teacherZeynep';
  const YENI_SINIF = `cls_${YENI}_rk3m9q2x7v1pz`;
  const YENI_OGRENCI = `stu_${YENI}_rali00000001`;
  const devir = (ek = {}) => ({
    fromUid: OGRETMEN,
    fromName: 'Ahmet Öğretmen',
    schoolId: '999999',
    classCloudId: SINIF,
    className: '7-A',
    createdAt: serverTimestamp(),
    status: 'acik',
    ...ek,
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
  });

  it('KRİTİK: eski öğretmen kendi sınıfı için devir kodu yazar, görür ve iptal eder', async () => {
    const t = db(OGRETMEN);
    await assertSucceeds(setDoc(doc(t, `class_handovers/${KOD_OZETI}`), devir()));
    await assertSucceeds(getDoc(doc(t, `class_handovers/${KOD_OZETI}`)));
    await assertSucceeds(deleteDoc(doc(t, `class_handovers/${KOD_OZETI}`)));
  });

  it('KRİTİK: başkasının sınıfı için devir kodu yazılamaz; başkası okuyamaz, listeleyemez', async () => {
    await assertFails(
      setDoc(doc(db(YENI), `class_handovers/${KOD_OZETI}`), devir({ fromUid: YENI })),
    );
    await assertSucceeds(setDoc(doc(db(OGRETMEN), `class_handovers/${KOD_OZETI}`), devir()));
    await assertFails(getDoc(doc(db(YENI), `class_handovers/${KOD_OZETI}`)));
    await assertFails(getDocs(query(collection(db(YENI), 'class_handovers'), limit(5))));
  });

  it('KRİTİK: kod kullanıldı yapılamaz, süresi uzatılamaz, fazla alan yazılamaz', async () => {
    const t = db(OGRETMEN);
    await assertFails(setDoc(doc(t, `class_handovers/${KOD_OZETI}`), devir({ status: 'kullanildi' })));
    await assertFails(
      setDoc(doc(t, `class_handovers/${KOD_OZETI}`), devir({ createdAt: '2099-01-01T00:00:00.000Z' })),
    );
    await assertFails(setDoc(doc(t, `class_handovers/${KOD_OZETI}`), devir({ ogrenciler: [1, 2] })));
    await assertSucceeds(setDoc(doc(t, `class_handovers/${KOD_OZETI}`), devir()));
    await assertFails(
      setDoc(doc(t, `class_handovers/${KOD_OZETI}`), { status: 'kullanildi' }, { merge: true }),
    );
  });

  it('KRİTİK: taşınan bağla veli yeni öğretmene yazar, yeni öğretmen görür; eski odaya yazamaz', async () => {
    // Fonksiyonun yazdıkları (Admin SDK, kural dışı): yeni oda, yeni bağ,
    // yeni erişim; eski bağ ve erişim yok.
    await testEnv.withSecurityRulesDisabled(async (c) => {
      const a = c.firestore();
      await setDoc(doc(a, `class_rooms/${YENI_SINIF}`), { classCloudId: YENI_SINIF, teacherUid: YENI });
      await setDoc(doc(a, `class_rooms/${YENI_SINIF}/staff/${YENI}`), { teacherUid: YENI, isHomeroom: true });
      await setDoc(doc(a, `class_rooms/${SINIF}`), { classCloudId: SINIF, teacherUid: OGRETMEN });
      await setDoc(doc(a, `parent_links/${ILK.veli}_${YENI_OGRENCI}`), {
        parentUid: ILK.veli,
        studentCloudId: YENI_OGRENCI,
        classCloudId: YENI_SINIF,
        teacherUid: YENI,
        status: 'active',
        codeHash: '',
        devirFrom: OGRETMEN,
      });
      await setDoc(doc(a, `parent_class_access/${ILK.veli}_${YENI_SINIF}`), {
        parentUid: ILK.veli,
        classCloudId: YENI_SINIF,
        studentCloudId: YENI_OGRENCI,
      });
    });
    const v = db(ILK.veli);
    await assertSucceeds(
      setDoc(doc(v, `class_rooms/${YENI_SINIF}/messages/m_devir`), {
        ...mesaj(ILK.veli),
        studentCloudId: YENI_OGRENCI,
        teacherUid: YENI,
      }),
    );
    const snap = await assertSucceeds(
      getDocs(
        query(
          collection(db(YENI), 'parent_links'),
          where('classCloudId', '==', YENI_SINIF),
          where('teacherUid', '==', YENI),
        ),
      ),
    );
    assert.equal(snap.size, 1);
    // Eski öğrenciye bağ yok: eski odaya yazamaz.
    await assertFails(setDoc(doc(v, `class_rooms/${SINIF}/messages/m_eski`), mesaj(ILK.veli)));
    // Veli A2 sorgusuyla yeni bağını görür (telefonu eşitlenir).
    const kendi = await assertSucceeds(
      getDocs(query(collection(v, 'parent_links'), where('parentUid', '==', ILK.veli), limit(50))),
    );
    assert.deepEqual(kendi.docs.map((d) => d.id), [`${ILK.veli}_${YENI_OGRENCI}`]);
  });
});

describe('Tayin: öğretmen başkasının kadrosundan kendini çıkarır (A4, 22 Aralık 2026)', () => {
  // Başka okula atanan öğretmen eski okulun kadrolarında kalıyor, o
  // sınıfların velileri ona yazmaya devam ediyordu.
  const BRANS = 'teacherBrans';

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (c) => {
      const a = c.firestore();
      await setDoc(doc(a, `class_rooms/${SINIF}`), { classCloudId: SINIF, teacherUid: OGRETMEN });
      await setDoc(doc(a, `class_rooms/${SINIF}/staff/${BRANS}`), { teacherUid: BRANS, branch: 'Matematik' });
      await setDoc(doc(a, `class_rooms/${SINIF}/staff/teacherBaska`), { teacherUid: 'teacherBaska', branch: 'Fen' });
    });
  });

  it('KRİTİK: branş öğretmeni kendi kadro satırını siler', async () => {
    await assertSucceeds(deleteDoc(doc(db(BRANS), `class_rooms/${SINIF}/staff/${BRANS}`)));
  });

  it('KRİTİK: başkasının kadro satırını silemez; kendini ekleyemez', async () => {
    await assertFails(deleteDoc(doc(db(BRANS), `class_rooms/${SINIF}/staff/teacherBaska`)));
    await assertFails(
      setDoc(doc(db('teacherYeni'), `class_rooms/${SINIF}/staff/teacherYeni`), { teacherUid: 'teacherYeni' }),
    );
  });

  it('sınıf öğretmeni kadroyu yönetmeye devam eder', async () => {
    await assertSucceeds(deleteDoc(doc(db(OGRETMEN), `class_rooms/${SINIF}/staff/teacherBaska`)));
  });
});
