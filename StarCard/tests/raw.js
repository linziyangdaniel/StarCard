// Run from the extracted root with Node 18+. No changes to originals.
// The fixtures here target metadata layout, not model-specific sensor codecs.
const fs=require('node:fs'), assert=require('node:assert/strict'),vm=require('node:vm');
const read=x=>fs.readFileSync("StarCard.swiftpm/"+x+".swift","utf8");
const program=read("Metadata").split('static let program = #"""')[1].split('"""#')[0];
let file,bytes,total=0,edits=0;
const js=vm.createContext({readAt(at,n){
    assert(n>0 && n<=65536 && at>=0 && at<=file.length-n);
    bytes+=n;
    return file.subarray(at,at+n).toString("latin1");
}});
vm.runInContext(program,js);
const b=s=>Buffer.from(s,'latin1'),join=(...a)=>Buffer.concat(a);
const pad=n=>Buffer.alloc(n);
const word=(v,w=4,le=true)=>{
    const a=pad(w);
    if(w===8) a[le?'writeBigUInt64LE':'writeBigUInt64BE'](BigInt(v));
    else a[le?'writeUIntLE':'writeUIntBE'](v,0,w);
    return a;
};
const makes={nef:'NIKON CORPORATION',nrw:'NIKON',arw:'SONY',sr2:'SONY',srf:'SONY',rw2:'Panasonic',rwl:'LEICA',
    orf:'OM Digital Solutions',dng:'Test',pef:'PENTAX',srw:'SAMSUNG','3fr':'Hasselblad',fff:'Hasselblad'};
const extensions=[...Object.keys(makes),'raf'];
const declared=Array.from(read('Frame').split('static let raw: Set<String> = [')[1].split(']')[0].matchAll(/"([a-z0-9]+)"/g),x=>x[1]);
assert.deepEqual(declared.sort(),[...extensions,'cr2','cr3'].sort());
assert.deepEqual(Array.from(vm.runInContext('otherRaw',js)).sort(),extensions.slice().sort());
assert(read('Library').includes('PhotoFormats.scanned.contains(ext)'));
assert(read('Library').includes('embeddedPreview(url)'));
assert(read('Session').includes('frame.format != rawFormat'));
function packet(score,padding=130,element=false){
    const a=score==null?'':element?'><xmp:Rating>'+score+'</xmp:Rating></rdf:Description>':' xmp:Rating="'+score+'"/>';
    return b('<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"'+(a||'/>')+'</rdf:RDF></x:xmpmeta>'+' '.repeat(padding)+'<?xpacket end="w"?>');
}
const jpg=fs.readFileSync('TestCard/DCIM/100CANON/TEST_0001.JPG');
function tiff(ext,{le=true,big=false,make=makes[ext],xml=packet(3),binary=null,magic,extra=[],preview=false,version=true}={}){
    const u=(v,k=2)=>word(v,k,le), w=big?8:4,cw=big?8:2;
    const m=magic??(big?43:ext==='orf'?0x4f52:['rw2','rwl'].includes(ext)?85:42);
    const dir=big?16:m===85?24:8;
    const tags=[[271,2,b(make+'\0')],...extra];
    if(xml)tags.push([700,1,xml]);
    if(binary!==null)tags.push([0x4746,3,u(binary)]);
    if(version&&ext==='dng') tags.push([50706,1,b('\x01\x07\x00\x00')]);
    if(preview) tags.push([46,7,jpg],[274,3,u(6)]);
    tags.sort((a,b)=>a[0]-b[0]);
    let offset=dir+cw+tags.length*(4+2*w)+w;
    const header=join(b(le?'II':'MM'),u(m),big?join(u(8),u(0)):pad(0),u(dir,w),pad(dir-(big?16:8)),u(tags.length,cw));
    let fields=[],chunks=[];
    for(let [tag,kind,data] of tags){
        let stored;
        if(data.length>w) {
            stored=u(offset,w); chunks.push(data); offset+=data.length;
            if(offset%2){chunks.push(pad(1));offset++;}
        } else stored=join(data,pad(w-data.length));
        fields.push(join(u(tag),u(kind),u(data.length/({3:2,4:4}[kind]||1),w),stored));
    }
    return join(header,...fields,pad(w),...chunks);
}
function raf(xml=packet(3),duplicate=false){
    const payload=join(b("http://ns.adobe.com/xap/1.0/\0"),xml);
    const segment=join(b('\xff\xe1'),word(payload.length+2,2,false),payload);
    const body=join(jpg.subarray(0,2),segment,duplicate?segment:pad(0),jpg.subarray(2));
    const n=128+body.length;
    return join(b('FUJIFILMCCD-RAW '),pad(68),...[128,body.length,n,12,n+12,32].map(x=>word(x,4,false)),pad(20),body,pad(44));
}
function scan(ext,data,expected,preview=false){
    file=data;bytes=0;
    const value=js.scanRating(file.length,ext,preview);
    if(expected!==undefined)assert.equal(value,expected,ext+' scan');
    assert(bytes<=4*1024*1024);total++;
    return value;
}
function change(ext,data,old,next){
    scan(ext,data,old);
    const offset=js.editPlan(ext,old,next);
    assert(offset>=8,ext+' writable '+old+'->'+next);
    const before=Buffer.from(js.beforeBytes),after=Buffer.from(js.afterBytes);
    assert(before.length===after.length&&before.length>=1&&before.length<=512);
    assert(before.equals(data.subarray(offset,offset+before.length)));
    const result=Buffer.from(data);
    after.copy(result,offset);
    assert.equal(result.length,data.length);
    scan(ext,result,next);
    const reverse=Buffer.from(result);before.copy(reverse,offset);
    assert(reverse.equals(data));
    edits++;
    return result;
}
function blocked(ext,data,expected){
    let v=scan(ext,data,expected);
    assert.equal(js.editPlan(ext,v,5),-1,ext+' blocked '+v);
}
for(const ext of extensions){
    const fixture=(xml,le=true)=>ext==='raf'?raf(xml):tiff(ext,{xml,le});
    for(const le of [true,false]) for(let v=0;v<=5;v++) {
        const file=fixture(packet(v,50,!le),le);
        for(let target=0;target<=5;target++)change(ext,file,v,target);
        if(ext!=='raf')change(ext,tiff(ext,{le,binary:v,xml:null}),v,(v+1)%6);
    }
    const blank=fixture(packet(null));
    const filled=change(ext,blank,-2,4);
    change(ext,filled,4,0);
    blocked(ext,fixture(packet(null,6)),-2);
    blocked(ext,fixture(packet(-1)),-1);
    blocked(ext,fixture(packet(7)),-3);
    blocked(ext,fixture(b(packet(2).toString().replace('end="w"','end="r"'))),2);
    blocked(ext,fixture(join(packet(1),packet(4))),1);
    blocked(ext,blank.subarray(0,7),-3);
    if(ext!=='raf'){
        blocked(ext,tiff(ext,{binary:2}),3);
        blocked(ext,tiff(ext,{extra:[[700,1,packet(5)]]}),-3);
        blocked(ext,tiff(ext,{xml:null}),-2);
        if(ext!=='dng')blocked(ext,tiff(ext,{make:'UNKNOWN'}),3);
    }
}
for(const le of [true,false]) {
    change('dng',tiff('dng',{le,big:true}),3,0);
    change('dng',tiff('dng',{le,big:true,xml:null,binary:2}),2,4);
    change('dng',tiff('dng',{le,big:true,xml:packet(null)}),-2,2);
}
blocked('dng',tiff('dng',{version:false}),-3);
blocked('nef',tiff('nef',{magic:85}),-3);
blocked('arw',tiff('arw',{magic:43}),-3);
blocked('dng',tiff('dng',{extra:[[0xcd41,7,pad(100)]]}),3);
blocked('raf',raf(packet(3),true),-3);
change('orf',tiff('orf',{magic:0x5352}),3,4);
const rw2=tiff('rw2',{preview:true});
scan('rw2',rw2,-2,true);assert.equal(js.previewLength,jpg.length);assert.equal(js.previewOrientation,6);
assert(rw2.subarray(js.previewOffset,js.previewOffset+js.previewLength).equals(jpg));
scan('raf',raf(),-2,true);assert.equal(js.previewOffset,128);
for(let i=1;i<=2;i++){
    const dng=fs.readFileSync('DNG-Test/PAIR_0'+i+'.DNG');
    const jpeg=fs.readFileSync('DNG-Test/PAIR_0'+i+'.JPG');
    scan('jpg',jpeg,i===1?-2:1);
    const edited=change('dng',dng,i===1?3:-2,5);
    scan('dng',edited,-2,true);
    assert.equal(js.previewLength,jpeg.length);
    assert(edited.subarray(js.previewOffset,js.previewOffset+js.previewLength).equals(jpeg));
    assert(edited.subarray(js.previewOffset).equals(dng.subarray(js.previewOffset)));
    if(process.env.DNG_OUT) fs.writeFileSync(process.env.DNG_OUT+'/edit'+i+'.dng',edited);
}
for(const ext of extensions) {
    const data=ext==='raf'?raf():tiff(ext);
    for(let len=0;len<Math.min(data.length,215);len+=3)blocked(ext,data.subarray(0,len));
    scan(ext,data,3);
    for(const next of [-1,6,8,0.25,NaN])assert.equal(js.editPlan(ext,3,next),-1);
    assert.equal(js.editPlan(ext,4,1),-1);
}
console.log(extensions.length+' new RAW extensions, '+total+' scan checks, '+edits+' successful fixed-size edits in memory.');
// A Sony-only rating is visible but the private tag is left intact.
for (const le of [true,false]) for(const header of [true,false]) {
    const u=(v,n=2)=>word(v,n,le);
    const notes=join(header?b('SONY DSC \0\0\0'):pad(0),u(1),u(0x2002),u(4),u(1,4),u(4,4));
    const exif=join(u(1),u(37500),u(7),u(notes.length,4),u(530,4),pad(4));
    const body=tiff('arw',{le,xml:null,extra:[[34665,4,u(512,4)]]});
    const arw=join(body,pad(512-body.length),exif,notes);
    blocked('arw',arw,4);
    blocked('arw',arw.subarray(0,-2),-2);
}
console.log('Sony read-only maker-note checks passed.');
// Shared data offsets, fake ratings in preview images, malformed directories.
const overlap=tiff("dng",{extra:[[273,4,word(82)],[279,4,word(2000)]]});
const findTag=(data,tag)=>{
    for(let p=10;p<10+data.readUInt16LE(8)*12;p+=12)if(data.readUInt16LE(p)===tag)return p;
    throw Error('missing tag');
};
const xmpAt=overlap.readUInt32LE(findTag(overlap,700)+8);
overlap.writeUInt32LE(xmpAt-4,findTag(overlap,273)+8);
blocked('dng',overlap,3);
const outside=tiff("nef");
outside.writeUInt32LE(0xFFFFFFF0,findTag(outside,700)+8);
blocked("nef",outside,-3);
blocked('rw2',tiff('rw2',{xml:null,extra:[[46,7,fs.readFileSync('DNG-Test/PAIR_02.JPG')]]}),-2);
blocked('arw',tiff('arw',{xml:b(packet(2).toString().replace('</rdf:RDF>',''))}),2);
for(const name of ['PAIR_01','PAIR_02']) {
    const original=fs.readFileSync('DNG-Test/'+name+'.DNG');
    let score=scan('dng',original);
    let current=original;
    for(const target of [5,0,1,3,4,2,0]) {
        current=change('dng',current,score,target);
        score=target;
        assert(current.subarray(-327680).equals(original.subarray(-327680)));
    }
}
console.log('Overlap protection, preview isolation, repeated ratings and sensor bytes passed.');
