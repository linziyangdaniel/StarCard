// Run from the unzipped directory with Node 18+. No network or dependencies.
const fs = require("fs"), vm = require("vm"), assert = require("node:assert/strict");
const source = fs.readFileSync("StarCard.swiftpm/Metadata.swift","utf8")
  .split('static let program = #"""')[1].split('"""#')[0];
let input, n = 0, consumed;
const js = vm.createContext({ readAt(pos,len) {
  assert.ok(len<=65536 && pos>=0 && pos+len<=input.length);
  consumed+=len;
  return input.subarray(pos,pos+len).toString("latin1");
}});
vm.runInContext(source, js);
function check(ext, data, expected, label) {
  input=data; consumed=0;
  let answer=js.scanRating(input.length,ext);
  assert.equal(answer,expected,label);
  ++n;
}
const b = s=>Buffer.from(s,"latin1"), concat=(...chunks)=>Buffer.concat(chunks);
function u(n,k=4,le=false) {
  let z=Buffer.alloc(k);
  if(le) z.writeUIntLE(n,0,k); else z.writeUIntBE(n,0,k);
  return z;
}
const x = r=>b('<rdf:Description xmp:Rating="'+r+'"/>');
const elem = r=>b("<xmp:Rating>\n "+r+" </xmp:Rating>");
const jpg = (...payloads)=>concat(b("\xff\xd8"),...payloads.map(p=>concat(b("\xff\xe1"),u(p.length+2,2),p)),b("\xff\xda"));
const box = (type,body,large=false)=>concat(u(large?1:body.length+8),b(type),large?concat(u(0),u(body.length+16)):b(""),body);
let ftyp=box("ftyp",b("crx \0\0\0\0crx "));
const uuid=Buffer.from("be7acfcb97a942e89c71999491e3afac","hex");
const cr3=(r,ext=false)=>box("uuid",concat(uuid,x(r)),ext);
function tiff(le,val,xml=b("")) {
  const w=(v,k=2)=>u(v,k,le);
  return concat(b(le?"II":"MM"),w(42),w(8,4),w(2),
    w(0x4746),w(3),w(1,4),w(val),w(0),
    w(700),w(1),w(xml.length,4),w(38,4),w(0,4),xml);
}
for(let r=-1;r<=5;r++){
  check("xmp",x(r),r,"XMP attribute");
  check("jpeg",jpg(elem(r)),r,"XMP element");
  check("cr3",concat(ftyp,cr3(r,true)),r,"64-bit uuid");
  check("cr2",tiff(true,0,elem(r)),r,"IFD0 XMP");
}
check("cr2",tiff(false,3),3,"big-endian TIFF");
check("jpg",jpg(concat(b("Exif\0\0"),tiff(true,4))),4,"little-endian Exif");
check("jpg",jpg(concat(b("Exif\0\0"),tiff(true,4)),x(2)),2,"XMP priority");
check("jpg",jpg(b("xmp:RatingPercent=\"5\"")),-2,"unrelated field");
check("jpg",jpg(b("<rdf:Description xap:Rating = '4.0'/>")),4,"legacy namespace");
check("xmp",Buffer.from("<xmp:Rating>5</xmp:Rating>","utf16le"),5,"UTF16");
check("xmp",x(6),-3,"bad rating");
check("cr3",concat(ftyp,box("mdat",Buffer.alloc(20*1024*1024)),cr3(5)),5,"after mdat");
assert.ok(consumed<33000); console.log("20 MiB mdat test, bytes read:",consumed);
check("cr3",concat(ftyp,box("mdat",x(4))),-2,"ignore embedded preview");
check("cr3",concat(ftyp,box("uuid",concat(uuid,Buffer.alloc(80000),elem(3)))),3,"large XMP");
check("cr3",concat(ftyp,cr3(4).subarray(0,20)),-3,"truncated CR3");
check("jpg",b("\xff\xd8\xff\xe1\xff\xff"),-3,"truncated JPEG");
check("cr2",b("II*\0\xff\xff\xff\xff"),-3,"offset past EOF");
check("cr3",concat(ftyp,u(1),b("uuid"),Buffer.alloc(8,255)),-3,"unsafe offset");
for (const [i,r] of [-2,1,3,4,5].entries()) {
  check("jpg",fs.readFileSync("TestCard/DCIM/100CANON/TEST_000"+(i+1)+".JPG"),r,"sample "+i);
}
console.log(n+" checks passed.");

// Exercise the production byte planner. Patch disposable copies only.
const readSample = i=>fs.readFileSync("TestCard/DCIM/100CANON/TEST_000"+i+".JPG");
const xmlFor = r=>b('<rdf:Description xmlns:xmp="http://ns.adobe.com/xap/1.0/"><xmp:Rating>'+r+'</xmp:Rating></rdf:Description>');
function cr2body(r){
  const tag=xmlFor(r);
  return concat(b("II"),u(42,2,true),u(16,4,true),b("CR\x02\x00"),u(0,4,true),
     u(1,2,true),u(700,2,true),u(1,2,true),u(tag.length,4,true),u(34,4,true),u(0,4,true),tag);
}
function rateCopy(ext,original,old,next) {
  check(ext,original,old,"before patch "+ext);
  const at=js.editPlan(ext,old,next);
  assert.ok(at>=0 && at<original.length, "writable position "+ext);
  assert.equal(original[at],48+old);
  const copy=Buffer.from(original);
  copy[at]=48+next;
  check(ext,copy,next,"after patch "+ext);
  copy[at]=48+old;
  assert.ok(original.equals(copy));
}
for(const [i,score] of [[2,1],[3,3],[4,4],[5,5]]) rateCopy("jpg",readSample(i),score,0);
for(let i=0;i<=5;i++){
  rateCopy("cr2",cr2body(i),i,(i+1)%6);
  rateCopy("cr3",concat(ftyp,box("mdat",Buffer.alloc(131072)),box("uuid",concat(uuid,xmlFor(i)),i%2===0)),i,5-i);
}
const rawJPG = readSample(1);
check("jpg",rawJPG,-2,"clean JPEG");
const at = -js.editPlan("jpg",-2,4);
assert.ok(at>=2 && at<rawJPG.length);
const packet=concat(b("http://ns.adobe.com/xap/1.0/\0"),xmlFor(4));
const addition=concat(b("\xff\xe1"),u(packet.length+2,2),packet);
const withRating=concat(rawJPG.subarray(0,at),addition,rawJPG.subarray(at));
check("jpg",withRating,4,"added segment");
assert.ok(concat(withRating.subarray(0,at),withRating.subarray(at+addition.length)).equals(rawJPG));
rateCopy("jpg",withRating,4,2);
for(const [ext,file,score] of [
 ["cr3",concat(ftyp,box("uuid",concat(Buffer.alloc(16),xmlFor(3)))),3],
 ["cr3",concat(ftyp,box("mdat",xmlFor(2))),-2],
 ["cr3",concat(ftyp,box("uuid",concat(uuid,xmlFor(2),xmlFor(3)))),2],
 ["cr2",tiff(true,3,xmlFor(1)),1],
 ["jpg",readSample(2).subarray(0,-2),1],
 ["jpg",b("\xff\xd8\xff\xe1\xff\xff"),-3],
 ["jpg",concat(jpg(b("http://ns.adobe.com/xap/1.0/\0<rdf:Description/>")),b("\xff\xd9")),-2]
]) {
  check(ext,file,score,"read blocked example "+ext);
  assert.equal(js.editPlan(ext,score,1),-1,"must refuse unsafe write "+ext);
}
check("jpg",readSample(5),5,"bounds");
for(const score of [-1,6,2.5,NaN]) assert.equal(js.editPlan("jpg",5,score),-1);
console.log(n+" total read assertions passed including edit planner cases.");
// Model-based tests of the Swift sync rule expressions with the real JS byte planner.
const pairing = fs.readFileSync("StarCard.swiftpm/Pairing.swift","utf8");
const modes = {};
for(const [_,key,expr] of pairing.matchAll(/case \.(higher|raw|jpeg): value = (.+)/g)) {
  modes[key] = Function("raw","jpg","return "+expr.replace("max(","Math.max("));
}
assert.deepEqual(Object.keys(modes).sort(),["higher","jpeg","raw"]);
function modifyPair(ext, data, score, desired) {
  input=data; consumed=0;
  assert.equal(js.scanRating(data.length,ext),score);
  if (score===desired) return data;
  const offset=js.editPlan(ext,score,desired);
  assert.ok(offset>=0);
  const modified=Buffer.from(data);
  modified[offset]=48+desired; input=modified; consumed=0;
  assert.equal(js.scanRating(modified.length,ext),desired);
  assert.equal(modified.length,data.length);
  modified[offset]=48+score; assert.ok(modified.equals(data));
}
let cases=0;
for (let rawStars=0;rawStars<=5;rawStars++) for(let jpgStars=0;jpgStars<=5;jpgStars++){
  const cr3file=concat(ftyp,box("uuid",concat(uuid,xmlFor(rawStars))));
  const jpeg=Buffer.from(readSample(5));
  input=jpeg; consumed=0; js.scanRating(jpeg.length,"jpg");
  jpeg[js.editPlan("jpg",5,jpgStars)]=48+jpgStars;
  for (const rule of ["higher","raw","jpeg",0,1,2,3,4,5]) {
    const desired = typeof rule==="number" ? rule : modes[rule](rawStars,jpgStars);
    assert.equal(desired, rule==="higher" ? Math.max(rawStars,jpgStars) : rule==="raw" ? rawStars : rule==="jpeg" ? jpgStars : rule);
    modifyPair("cr3",cr3file,rawStars,desired);
    modifyPair("jpg",jpeg,jpgStars,desired);
    ++cases;
  }
}
console.log(cases+" model cases of paired rating and sync passed");
