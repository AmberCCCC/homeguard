import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { readFileSync } from 'node:fs';
import { doc, getDoc, setDoc, updateDoc, deleteDoc, collection, query, where, getDocs } from 'firebase/firestore';

const env = await initializeTestEnvironment({
  projectId: 'rules-test',
  firestore: { rules: readFileSync('../../firestore.rules', 'utf8'), host: '127.0.0.1', port: 8085 },
});

// owner "own", member "mem" (accepted), stranger "str", invitee "inv" (pending)
await env.withSecurityRulesDisabled(async (ctx) => {
  const db = ctx.firestore();
  for (const [u, e] of [['own', 'own@x.com'], ['mem', 'mem@x.com'], ['str', 'str@x.com'], ['inv', 'inv@x.com'], ['ed', 'ed@x.com'], ['inv2', 'inv2@x.com']])
    await setDoc(doc(db, 'users', u), { userId: u, email: e, name: u, householdId: u });
  await setDoc(doc(db, 'familyGroups', 'g1'), { groupId: 'g1', ownerId: 'own' });
  await setDoc(doc(db, 'familyGroupMembers', 'm1'), { memberId: 'm1', groupId: 'g1', userId: 'mem', invitedEmail: 'mem@x.com', invitedName: 'Mem', isPending: false });
  await setDoc(doc(db, 'familyGroupMembers', 'm2'), { memberId: 'm2', groupId: 'g1', userId: null, invitedEmail: 'inv@x.com', invitedName: 'Inv', isPending: true, invitedByName: 'own' });
  await setDoc(doc(db, 'householdAccess', 'own_mem'), { householdId: 'own', memberUserId: 'mem', memberId: 'm1', canEdit: false });
  // "ed" joined and was given edit rights; "inv2" is invited as view-only
  await setDoc(doc(db, 'familyGroupMembers', 'm3'), { memberId: 'm3', groupId: 'g1', userId: 'ed', invitedEmail: 'ed@x.com', invitedName: 'Ed', isPending: false, canEdit: true });
  await setDoc(doc(db, 'householdAccess', 'own_ed'), { householdId: 'own', memberUserId: 'ed', memberId: 'm3', canEdit: true });
  // "fake" registered with someone else's address but never verified it
  await setDoc(doc(db, 'familyGroupMembers', 'm5'), { memberId: 'm5', groupId: 'g1', userId: null, invitedEmail: 'victim@x.com', invitedName: 'V', isPending: true, canEdit: false });
  await setDoc(doc(db, 'familyGroupMembers', 'm4'), { memberId: 'm4', groupId: 'g1', userId: null, invitedEmail: 'inv2@x.com', invitedName: 'Inv2', isPending: true, canEdit: false });
  // "rej" left once and has rejoined: an old access doc is still there
  await setDoc(doc(db, 'familyGroupMembers', 'm6'), { memberId: 'm6', groupId: 'g1', userId: 'rej', invitedEmail: 'rej@x.com', invitedName: 'Rej', isPending: false, canEdit: false });
  await setDoc(doc(db, 'householdAccess', 'own_rej'), { householdId: 'own', memberUserId: 'rej', memberId: 'm6', canEdit: false });
  await setDoc(doc(db, 'appliances', 'a1'), { applianceId: 'a1', householdId: 'own', brand: 'X' });
  await setDoc(doc(db, 'alerts', 'al1'), { alertId: 'al1', householdId: 'own', read: false });
});

const as = (uid, email, verified = true) =>
  env.authenticatedContext(uid, { email, email_verified: verified }).firestore();
const own = as('own', 'own@x.com'), mem = as('mem', 'mem@x.com'), str = as('str', 'str@x.com'), inv = as('inv', 'inv@x.com');
const ed = as('ed', 'ed@x.com'), inv2 = as('inv2', 'inv2@x.com');
const unauth = env.unauthenticatedContext().firestore();

let pass = 0, fail = 0;
async function check(name, p) {
  try { await p; pass++; console.log('  ok  ', name); }
  catch (e) { fail++; console.log('  FAIL', name, '-', e.message.split('\n')[0]); }
}

console.log('profiles (users)');
await check('owner reads own profile', assertSucceeds(getDoc(doc(own, 'users', 'own'))));
await check('owner reads member profile', assertSucceeds(getDoc(doc(own, 'users', 'mem'))));
await check('member reads owner profile', assertSucceeds(getDoc(doc(mem, 'users', 'own'))));
await check('stranger cannot read owner profile', assertFails(getDoc(doc(str, 'users', 'own'))));
await check('stranger cannot search users by email', assertFails(getDocs(query(collection(str, 'users'), where('email', '==', 'own@x.com')))));
await check('invitee cannot read owner profile', assertFails(getDoc(doc(inv, 'users', 'own'))));
await check('signed-out cannot read', assertFails(getDoc(doc(unauth, 'users', 'own'))));
await check('nobody edits another profile', assertFails(updateDoc(doc(mem, 'users', 'own'), { name: 'x' })));

console.log('family groups and members');
await check('owner lists own group', assertSucceeds(getDocs(query(collection(own, 'familyGroups'), where('ownerId', '==', 'own')))));
await check('member lists owner group', assertSucceeds(getDocs(query(collection(mem, 'familyGroups'), where('ownerId', '==', 'own')))));
await check('stranger cannot list owner group', assertFails(getDocs(query(collection(str, 'familyGroups'), where('ownerId', '==', 'own')))));
await check('invitee gets group by id', assertSucceeds(getDoc(doc(inv, 'familyGroups', 'g1'))));
await check('owner reads roster', assertSucceeds(getDocs(query(collection(own, 'familyGroupMembers'), where('groupId', '==', 'g1')))));
await check('member reads roster', assertSucceeds(getDocs(query(collection(mem, 'familyGroupMembers'), where('groupId', '==', 'g1')))));
await check('stranger cannot read roster', assertFails(getDocs(query(collection(str, 'familyGroupMembers'), where('groupId', '==', 'g1')))));
await check('invitee finds own pending invite', assertSucceeds(getDocs(query(collection(inv, 'familyGroupMembers'), where('invitedEmail', '==', 'inv@x.com'), where('isPending', '==', true)))));
await check('stranger cannot find someone else\'s invite', assertFails(getDocs(query(collection(str, 'familyGroupMembers'), where('invitedEmail', '==', 'inv@x.com'), where('isPending', '==', true)))));
await check('member finds own memberships', assertSucceeds(getDocs(query(collection(mem, 'familyGroupMembers'), where('userId', '==', 'mem'), where('isPending', '==', false)))));
await check('invitee accepts', assertSucceeds(updateDoc(doc(inv, 'familyGroupMembers', 'm2'), { userId: 'inv', isPending: false })));
await check('accepted invitee records own access', assertSucceeds(setDoc(doc(inv, 'householdAccess', 'own_inv'), { householdId: 'own', memberUserId: 'inv', memberId: 'm2' })));
await check('invitee (now member) reads owner profile', assertSucceeds(getDoc(doc(inv, 'users', 'own'))));
await check('stranger cannot grant self access', assertFails(setDoc(doc(str, 'householdAccess', 'own_str'), { householdId: 'own', memberUserId: 'str', memberId: 'm1' })));

console.log('household data');
await check('owner reads appliances', assertSucceeds(getDocs(query(collection(own, 'appliances'), where('householdId', '==', 'own')))));
await check('member reads appliances', assertSucceeds(getDocs(query(collection(mem, 'appliances'), where('householdId', '==', 'own')))));
await check('stranger cannot read appliances', assertFails(getDocs(query(collection(str, 'appliances'), where('householdId', '==', 'own')))));
await check('owner edits appliance', assertSucceeds(updateDoc(doc(own, 'appliances', 'a1'), { brand: 'Y' })));
await check('owner adds appliance', assertSucceeds(setDoc(doc(own, 'appliances', 'a2'), { applianceId: 'a2', householdId: 'own' })));
await check('member cannot edit appliance', assertFails(updateDoc(doc(mem, 'appliances', 'a1'), { brand: 'Z' })));
await check('member cannot add appliance', assertFails(setDoc(doc(mem, 'appliances', 'a3'), { applianceId: 'a3', householdId: 'own' })));
await check('member cannot delete appliance', assertFails(deleteDoc(doc(mem, 'appliances', 'a1'))));
await check('member cannot add inspection', assertFails(setDoc(doc(mem, 'inspections', 'i1'), { inspectionId: 'i1', householdId: 'own' })));
await check('member cannot move appliance to own household', assertFails(updateDoc(doc(mem, 'appliances', 'a1'), { householdId: 'mem' })));
await check('member marks alert read', assertSucceeds(updateDoc(doc(mem, 'alerts', 'al1'), { read: true })));
await check('member raises alert (notify family)', assertSucceeds(setDoc(doc(mem, 'alerts', 'al2'), { alertId: 'al2', householdId: 'own', read: false })));
await check('member cannot delete alert', assertFails(deleteDoc(doc(mem, 'alerts', 'al1'))));
await check('stranger cannot raise alert', assertFails(setDoc(doc(str, 'alerts', 'al3'), { alertId: 'al3', householdId: 'own' })));
await check('member edits own household', assertSucceeds(setDoc(doc(mem, 'appliances', 'b1'), { applianceId: 'b1', householdId: 'mem' })));
await check('owner deletes appliance', assertSucceeds(deleteDoc(doc(own, 'appliances', 'a2'))));

console.log('edit permission set by the owner');
await check('editor adds appliance', assertSucceeds(setDoc(doc(ed, 'appliances', 'e1'), { applianceId: 'e1', householdId: 'own' })));
await check('editor edits appliance', assertSucceeds(updateDoc(doc(ed, 'appliances', 'e1'), { brand: 'E' })));
await check('editor adds inspection', assertSucceeds(setDoc(doc(ed, 'inspections', 'ei1'), { inspectionId: 'ei1', householdId: 'own' })));
await check('editor deletes appliance', assertSucceeds(deleteDoc(doc(ed, 'appliances', 'e1'))));
await check('editor cannot invite people', assertFails(setDoc(doc(ed, 'familyGroupMembers', 'x1'), { memberId: 'x1', groupId: 'g1', invitedEmail: 'z@x.com', isPending: true })));
await check('editor cannot remove a member', assertFails(deleteDoc(doc(ed, 'familyGroupMembers', 'm1'))));
await check('editor cannot change permissions', assertFails(updateDoc(doc(ed, 'familyGroupMembers', 'm1'), { canEdit: true })));
await check('view-only member cannot give self edit rights (access doc)', assertFails(updateDoc(doc(mem, 'householdAccess', 'own_mem'), { canEdit: true })));
await check('view-only member cannot give self edit rights (member doc)', assertFails(updateDoc(doc(mem, 'familyGroupMembers', 'm1'), { canEdit: true })));
await check('invitee cannot accept as an editor', assertFails(updateDoc(doc(inv2, 'familyGroupMembers', 'm4'), { userId: 'inv2', isPending: false, canEdit: true })));
await check('invitee accepts as view-only', assertSucceeds(updateDoc(doc(inv2, 'familyGroupMembers', 'm4'), { userId: 'inv2', isPending: false })));
await check('accepted invitee cannot record edit access', assertFails(setDoc(doc(inv2, 'householdAccess', 'own_inv2'), { householdId: 'own', memberUserId: 'inv2', memberId: 'm4', canEdit: true })));
await check('accepted invitee records view access', assertSucceeds(setDoc(doc(inv2, 'householdAccess', 'own_inv2'), { householdId: 'own', memberUserId: 'inv2', memberId: 'm4', canEdit: false })));
const rej = as('rej', 'rej@x.com');
await check('rejoining member re-records own access over an old one', assertSucceeds(setDoc(doc(rej, 'householdAccess', 'own_rej'), { householdId: 'own', memberUserId: 'rej', memberId: 'm6', canEdit: false })));
await check('rejoining member cannot raise own access to edit', assertFails(setDoc(doc(rej, 'householdAccess', 'own_rej'), { householdId: 'own', memberUserId: 'rej', memberId: 'm6', canEdit: true })));
await check('owner gives member edit rights', assertSucceeds(Promise.all([
  updateDoc(doc(own, 'familyGroupMembers', 'm1'), { canEdit: true }),
  setDoc(doc(own, 'householdAccess', 'own_mem'), { householdId: 'own', memberUserId: 'mem', memberId: 'm1', canEdit: true }),
])));
await check('member can now edit', assertSucceeds(setDoc(doc(mem, 'appliances', 'a4'), { applianceId: 'a4', householdId: 'own' })));
await check('owner sets member back to view only', assertSucceeds(setDoc(doc(own, 'householdAccess', 'own_mem'), { householdId: 'own', memberUserId: 'mem', memberId: 'm1', canEdit: false })));
await check('member can no longer edit', assertFails(updateDoc(doc(mem, 'appliances', 'a4'), { brand: 'no' })));

console.log('email must be verified to use an invitation');
const fake = as('fake', 'victim@x.com', false);
await check('unverified email cannot see the invitation', assertFails(getDocs(query(collection(fake, 'familyGroupMembers'), where('invitedEmail', '==', 'victim@x.com'), where('isPending', '==', true)))));
await check('unverified email cannot accept it', assertFails(updateDoc(doc(fake, 'familyGroupMembers', 'm5'), { userId: 'fake', isPending: false })));
await check('unverified email cannot decline it', assertFails(deleteDoc(doc(fake, 'familyGroupMembers', 'm5'))));
const real = as('real', 'victim@x.com', true);
await check('the verified owner of that email can accept it', assertSucceeds(updateDoc(doc(real, 'familyGroupMembers', 'm5'), { userId: 'real', isPending: false })));

console.log('leaving and deleting an account');
await check('member cannot delete someone else\'s access', assertFails(deleteDoc(doc(mem, 'householdAccess', 'own_ed'))));
await check('member cannot remove another member', assertFails(deleteDoc(doc(mem, 'familyGroupMembers', 'm3'))));
await check('member leaves: drops own access', assertSucceeds(deleteDoc(doc(mem, 'householdAccess', 'own_mem'))));
await check('member leaves: deletes own membership', assertSucceeds(deleteDoc(doc(mem, 'familyGroupMembers', 'm1'))));
await check('after leaving, cannot read the household', assertFails(getDocs(query(collection(mem, 'appliances'), where('householdId', '==', 'own')))));
await check('stranger cannot delete a profile', assertFails(deleteDoc(doc(str, 'users', 'own'))));
await check('member cannot delete owner household data', assertFails(deleteDoc(doc(mem, 'alerts', 'al1'))));
await check('owner deletes household data', assertSucceeds(deleteDoc(doc(own, 'alerts', 'al1'))));
await check('owner deletes family group', assertSucceeds(deleteDoc(doc(own, 'familyGroups', 'g1'))));
await check('owner deletes own profile', assertSucceeds(deleteDoc(doc(own, 'users', 'own'))));

console.log(`\n${pass} passed, ${fail} failed`);
await env.cleanup();
process.exit(fail ? 1 : 0);
