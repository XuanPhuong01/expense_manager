
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

const {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
  serverTimestamp,
  Timestamp,
} = require('firebase/firestore');

test('Kiem thu sua va xoa giao dich', async (t) => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-expense-manager-tnut',
    firestore: {
      host: '127.0.0.1',
      port: 8085,
      rules: fs.readFileSync(
        path.join(__dirname, '..', 'firestore.rules'),
        'utf8'
      ),
    },
  });

  const db = env.authenticatedContext('alice').firestore();

  const walletRef = doc(
    db,
    'users/alice/wallets/wallet1'
  );

  function transactionRef(id) {
    return doc(db, `users/alice/transactions/${id}`);
  }

  // Tao vi 100.000d da chi 20.000d, con 80.000d.
  async function seedData(id) {
    await env.clearFirestore();

    await env.withSecurityRulesDisabled(async (context) => {
      const adminDb = context.firestore();

      await setDoc(
        doc(adminDb, 'users/alice/wallets/wallet1'),
        {
          name: 'Vi thu nghiem',
          type: 'cash',
          initialBalance: 100000,
          balance: 80000,
          currency: 'VND',
          createdAt: Timestamp.now(),
          updatedAt: Timestamp.now(),
          lastTransactionId: id,
        }
      );

      await setDoc(
        doc(adminDb, `users/alice/transactions/${id}`),
        {
          walletId: 'wallet1',
          type: 'expense',
          amount: 20000,
          category: 'food',
          note: 'An trua',
          createdAt: Timestamp.now(),
        }
      );
    });
  }

  try {
    await t.test(
      'TC09 - Sua chi 20k thanh 30k, vi con 70k',
      async () => {
        const id = 'tx09';
        await seedData(id);

        const batch = writeBatch(db);

        batch.update(transactionRef(id), {
          amount: 30000,
        });

        batch.update(walletRef, {
          balance: 70000,
          lastTransactionId: id,
          updatedAt: serverTimestamp(),
        });

        await assertSucceeds(batch.commit());

        const wallet = await getDoc(walletRef);
        const transaction = await getDoc(transactionRef(id));

        assert.equal(wallet.data().balance, 70000);
        assert.equal(transaction.data().amount, 30000);
      }
    );

    await t.test(
      'TC10 - Xoa giao dich, vi tro lai 100k',
      async () => {
        const id = 'tx10';
        await seedData(id);

        const batch = writeBatch(db);

        batch.delete(transactionRef(id));

        batch.update(walletRef, {
          balance: 100000,
          lastTransactionId: id,
          updatedAt: serverTimestamp(),
        });

        await assertSucceeds(batch.commit());

        const wallet = await getDoc(walletRef);
        const transaction = await getDoc(transactionRef(id));

        assert.equal(wallet.data().balance, 100000);
        assert.equal(transaction.exists(), false);
      }
    );

    await t.test(
      'TC11 - Sua giao dich khong cap nhat vi',
      async () => {
        const id = 'tx11';
        await seedData(id);

        await assertFails(
          updateDoc(transactionRef(id), {
            amount: 30000,
          })
        );

        const wallet = await getDoc(walletRef);
        const transaction = await getDoc(transactionRef(id));

        assert.equal(wallet.data().balance, 80000);
        assert.equal(transaction.data().amount, 20000);
      }
    );

    await t.test(
      'TC12 - Xoa giao dich khong cap nhat vi',
      async () => {
        const id = 'tx12';
        await seedData(id);

        await assertFails(
          deleteDoc(transactionRef(id))
        );

        const wallet = await getDoc(walletRef);
        const transaction = await getDoc(transactionRef(id));

        assert.equal(wallet.data().balance, 80000);
        assert.equal(transaction.exists(), true);
      }
    );
  } finally {
    await env.cleanup();
  }
});
