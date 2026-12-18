// Exhaustive model test of the membership rule, not a SwiftUI runtime test.
const fs = require("node:fs"), assert = require('node:assert/strict');
const session=fs.readFileSync("StarCard.swiftpm/Session.swift","utf8");
const view=fs.readFileSync("StarCard.swiftpm/StarCardApp.swift","utf8");
assert.ok(view.includes("ForEach([1,2,3,4,5,0,-1,-3]"));
assert.ok(!/PickMode|atLeast|\.exact|至少|仅此星级/.test(view+session));
assert.ok(session.includes("if !levels.insert(level).inserted { levels.remove(level) }"));
const rule = session.match(/return (levels\.isEmpty .*bucket\(f\.stars\)\))/)[1];
const normalize = session.match(/func bucket\(_ score: Int\) -> Int \{ (.*?) \}/)[1];
const bucket = Function("score", "return "+normalize);
const show = Function("levels","bucket","f","return "+rule.replace("levels.isEmpty","levels.size === 0").replace("levels.contains","levels.has"));
const levels = [0,1,2,3,4,5,-1,-3];
for(let bits=0;bits<256;bits++) {
  const on = new Set(levels.filter((v,i)=>bits & (1<<i)));
  for(const stars of [...levels,-2]) {
    const idx=levels.indexOf(stars===-2?0:stars);
    assert.equal(show(on,bucket,{stars}),bits===0 || Boolean(bits & (1<<idx)));
  }
}
console.log("256 level combinations checked against translated Swift predicate");
