const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, updateDoc, getDoc, serverTimestamp, writeBatch } = require('firebase/firestore');
test('Wallet types preserve ownership and transaction integrity', async (t) => {
  const env = await initializeTestEnvironment({projectId:'demo-expense-manager-tnut',firestore:{host:'127.0.0.1',port:8085,rules:fs.readFileSync(path.join(__dirname,'..','firestore.rules'),'utf8')}});
  const db = env.authenticatedContext('alice').firestore();
  const other = env.authenticatedContext('bob').firestore();
  const wallet = (id, client=db) => doc(client,'users/alice/wallets/'+id);
  const data = type => ({name:'Ví test',type,initialBalance:1000000,balance:1000000,currency:'VND',createdAt:serverTimestamp()});
  try {
    await env.clearFirestore();
    await t.test('owner creates savings and ewallet; invalid type rejected', async()=>{
      await assertSucceeds(setDoc(wallet('saving'), data('savings')));
      await assertSucceeds(setDoc(wallet('electronic'), data('ewallet')));
      await assertFails(setDoc(wallet('bad'), data('unknown')));
    });
    await t.test('cross-account access and unauthorized balance change denied', async()=>{
      await assertFails(getDoc(wallet('saving',other)));
      await assertFails(updateDoc(wallet('saving',other),{name:'Sai',updatedAt:serverTimestamp()}));
      await assertFails(updateDoc(wallet('saving'),{balance:999999,updatedAt:serverTimestamp()}));
    });
    await t.test('change type keeps balance; atomic expense still works', async()=>{
      await assertSucceeds(updateDoc(wallet('saving'),{type:'bank',updatedAt:serverTimestamp()}));
      assert.equal((await getDoc(wallet('saving'))).data().balance,1000000);
      await assertSucceeds(updateDoc(wallet('saving'),{type:'savings',updatedAt:serverTimestamp()}));
      const tx = doc(db,'users/alice/transactions/wallet-test');
      const batch = writeBatch(db);
      batch.set(tx,{walletId:'saving',type:'expense',amount:100000,category:'Ăn uống',note:'Test',createdAt:serverTimestamp()});
      batch.update(wallet('saving'),{balance:900000,lastTransactionId:tx.id,updatedAt:serverTimestamp()});
      await assertSucceeds(batch.commit());
      assert.equal((await getDoc(wallet('saving'))).data().balance,900000);
    });
  } finally { await env.cleanup(); }
});
