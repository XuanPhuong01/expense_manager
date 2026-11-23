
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
  writeBatch,
  serverTimestamp,
  Timestamp,
} = require('firebase/firestore');

test('Kiem thu giao dich va so du vi', async (t) => {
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

  // Tao vi mau co so du 100.000 dong.
  async function seedWallet() {
    await env.clearFirestore();

    await env.withSecurityRulesDisabled(async (context) => {
      await setDoc(
        doc(
          context.firestore(),
          'users/alice/wallets/wallet1'
        ),
        {
          name: 'Vi thu nghiem',
          type: 'cash',
          initialBalance: 100000,
          balance: 100000,
          lastTransactionId: 'seed-init',
          currency: 'VND',
          createdAt: Timestamp.now(),
        }
      );
    });
  }

  // Du lieu cua mot giao dich chi tieu.
  function expenseData(amount) {
    return {
      walletId: 'wallet1',
      type: 'expense',
      amount: amount,
      category: 'food',
      note: 'Kiem thu giao dich',
      createdAt: serverTimestamp(),
    };
  }

  // Ghi giao dich va cap nhat so du trong cung batch.
  function addExpense(id, amount, newBalance) {
    const batch = writeBatch(db);

    const transactionRef = doc(
      db,
      `users/alice/transactions/${id}`
    );

    batch.set(transactionRef, expenseData(amount));

    batch.update(walletRef, {
      balance: newBalance,
      lastTransactionId: id,
      updatedAt: serverTimestamp(),
    });

    return batch.commit();
  }

  try {
    // TC05: Giao dich hop le phai duoc chap nhan.
    await t.test(
      'TC05 - Them giao dich hop le',
      async () => {
        await seedWallet();

        await assertSucceeds(
          addExpense('tx05', 20000, 80000)
        );

        const wallet = await getDoc(walletRef);

        const transaction = await getDoc(
          doc(db, 'users/alice/transactions/tx05')
        );

        assert.equal(wallet.data().balance, 80000);
        assert.equal(transaction.exists(), true);
        assert.equal(transaction.data().amount, 20000);
      }
    );

    // TC06: Khong cho phep cap nhat sai so du.
    await t.test(
      'TC06 - Cap nhat sai so du bi tu choi',
      async () => {
        await seedWallet();

        await assertFails(
          addExpense('tx06', 20000, 90000)
        );

        const wallet = await getDoc(walletRef);

        const transaction = await getDoc(
          doc(db, 'users/alice/transactions/tx06')
        );

        assert.equal(wallet.data().balance, 100000);
        assert.equal(transaction.exists(), false);
      }
    );

    // TC07: So tien giao dich phai lon hon 0.
    await t.test(
      'TC07 - Giao dich 0 dong bi tu choi',
      async () => {
        await seedWallet();

        await assertFails(
          addExpense('tx07', 0, 100000)
        );

        const transaction = await getDoc(
          doc(db, 'users/alice/transactions/tx07')
        );

        assert.equal(transaction.exists(), false);
      }
    );

    // TC08: Khong duoc them giao dich rieng le.
    await t.test(
      'TC08 - Khong cap nhat vi bi tu choi',
      async () => {
        await seedWallet();

        const transactionRef = doc(
          db,
          'users/alice/transactions/tx08'
        );

        await assertFails(
          setDoc(transactionRef, expenseData(20000))
        );

        const wallet = await getDoc(walletRef);

        assert.equal(wallet.data().balance, 100000);
      }
    );

  } finally {
    await env.cleanup();
  }
});
