import { initializeTestEnvironment, assertSucceeds } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, setDoc, updateDoc, getDoc } from 'firebase/firestore';
const env = await initializeTestEnvironment({ projectId: 'rules-repro', firestore: { rules: readFileSync('../../firestore.rules', 'utf8'), host: '127.0.0.1', port: 8085 } });
await env.withSecurityRulesDisabled(async (ctx) => {
  const db = ctx.firestore();
  await setDoc(doc(db, 'users', 'amber'), { userId: 'amber', email: 'a@x.com', name: 'Amber', householdId: 'amber' });
  await setDoc(doc(db, 'familyGroups', 'gA'), { groupId: 'gA', ownerId: 'amber' });
  // new invitation (full toJson shape), owner later set it to Can edit
  await setDoc(doc(db, 'familyGroupMembers', 'mNew'), { memberId: 'mNew', groupId: 'gA', userId: null, invitedName: 'Zi Wei', invitedEmail: 'zw@x.com', joinedAt: '2026-12-22T18:00:00.000', isPending: true, invitedByName: 'Amber', invitedByEmail: 'a@x.com', canEdit: true });
  // stale access doc from an earlier membership, pointing at the OLD member id
  await setDoc(doc(db, 'householdAccess', 'amber_zw'), { householdId: 'amber', memberUserId: 'zw', memberId: 'mOld', canEdit: false });
});
const zw = env.authenticatedContext('zw', { email: 'zw@x.com', email_verified: true }).firestore();
for (const [name, p] of [
  ['read group', () => getDoc(doc(zw, 'familyGroups', 'gA'))],
  ['update member', () => updateDoc(doc(zw, 'familyGroupMembers', 'mNew'), { userId: 'zw', isPending: false })],
  ['write access', () => setDoc(doc(zw, 'householdAccess', 'amber_zw'), { householdId: 'amber', memberUserId: 'zw', memberId: 'mNew', canEdit: true })],
]) {
  try { await p(); console.log('OK  ', name); } catch (e) { console.log('DENY', name, '-', e.message.split('\n')[0].slice(0, 160)); }
}
await env.cleanup();
