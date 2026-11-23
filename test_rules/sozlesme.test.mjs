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
  doc,
  getDoc,
  getDocs,
  query,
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
