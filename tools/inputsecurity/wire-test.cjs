const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const {expression, expected} = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const context = vm.createContext({marker:false});
assert.equal(vm.runInContext(expression, context).text,expected);
assert.equal(context.marker,false);
console.log('bridge hostile text stayed literal');
