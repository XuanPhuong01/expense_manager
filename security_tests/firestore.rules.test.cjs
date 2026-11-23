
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
  Timestamp,
} = require('firebase/firestore');

test('Kiem thu bao mat vi Firestore', async (t) => {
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

  try {
    await env.clearFirestore();

    const walletPath = 'users/alice/wallets/wallet1';

    // Tao du lieu mau, bo qua rules chi khi chuan bi du lieu.
    await env.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), walletPath), {
        name: 'Vi thu nghiem',
        type: 'cash',
        balance: 100000,
lastTransactionId: 'seed-init',
currency: 'VND',
createdAt: Timestamp.now(),
      });
    });

    const alice = env.authenticatedContext('alice');
    const bob = env.authenticatedContext('bob');
    const guest = env.unauthenticatedContext();

    await t.test('TC01 - Chu vi doc duoc vi cua minh', async () => {
      const snapshot = await assertSucceeds(
        getDoc(doc(alice.firestore(), walletPath))
      );
      assert.equal(snapshot.exists(), true);
    });

    await t.test('TC02 - Nguoi khac khong doc duoc vi', async () => {
      await assertFails(
        getDoc(doc(bob.firestore(), walletPath))
      );
    });

    await t.test('TC03 - Chua dang nhap khong doc duoc vi', async () => {
      await assertFails(
        getDoc(doc(guest.firestore(), walletPath))
      );
    });

    await t.test('TC04 - Khong duoc tu y thay doi so du', async () => {
      await assertFails(
        updateDoc(doc(alice.firestore(), walletPath), {
          balance: 999999,
        })
      );
    });
  } finally {
    await env.cleanup();
  }
});
