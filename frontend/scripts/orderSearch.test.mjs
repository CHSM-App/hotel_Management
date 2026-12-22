// node scripts/orderSearch.test.mjs
import assert from 'node:assert/strict';
import { matches, parseSearch } from '../src/pages/lodge/orderSearch.js';

assert.deepEqual(parseSearch(' Paneer*2 '), { words: ['paneer'], qty: 2 });
assert.deepEqual(parseSearch('whisky 60'), { words: ['whisky', '60'], qty: 1 });
assert.equal(parseSearch('pt*0').qty, 1);
assert.equal(parseSearch('pt*999').qty, 100);
assert.equal(matches(['pt'], 'Paneer Tikka'), true);
assert.equal(matches(['whisky', '60'], 'Old Monk Whisky 60ml'), true);
assert.equal(matches(['whisky', '90'], 'Old Monk Whisky 60ml'), false);
assert.equal(matches(['dal'], 'Paneer Tikka'), false);
console.log('orderSearch ok');
