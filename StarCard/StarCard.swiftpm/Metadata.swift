import Foundation
import JavaScriptCore

struct RatingEdit {
    let offset: Int
    let insert: Bool
    let before: Data
    let after: Data
}

// A synchronous, bounded, seekable reader. Only bundled code runs in JSCore.
// No file contents are interpreted as code. The same functions run in tests/check.js.
final class MetadataReader {
    private let js = JSContext()!
    private var file: FileHandle?
    private var ioFailed = false

    init() {
        let read: @convention(block) (Double, Int32) -> String = { [weak self] offset, size in
            guard let self, let handle = self.file, offset.isFinite, offset >= 0,
                  offset < 9007199254740992, size >= 0, size <= 65536 else { return "" }
            do {
                try handle.seek(toOffset: UInt64(offset))
                var bytes = Data()
                while bytes.count < Int(size) {
                    guard let part = try handle.read(upToCount: Int(size) - bytes.count),
                          !part.isEmpty else { self.ioFailed = true; return "" }
                    bytes.append(part)
                }
                return String(decoding: bytes.map { UInt16($0) }, as: UTF16.self)
            } catch { self.ioFailed = true; return "" }
        }
        js.setObject(read, forKeyedSubscript: "readAt" as NSString)
        js.evaluateScript(Self.program)
    }

    func rating(_ url: URL, lookingForPreview: Bool = false) throws -> Int {
        let handle = try FileHandle(forReadingFrom: url)
        file = handle
        defer { try? handle.close(); file = nil }
        ioFailed = false
        let count = try handle.seekToEnd()
        js.exception = nil
        let args: [Any] = [Double(count), url.pathExtension.lowercased(), lookingForPreview]
        guard let output = js.objectForKeyedSubscript("scanRating")?.call(withArguments: args),
              output.isNumber, js.exception == nil, !ioFailed else {
            throw CocoaError(.fileReadUnknown)
        }
        return Int(output.toInt32())
    }

    // Query immediately after reading this file, before reading any sidecar.
    func canEdit(_ url: URL, current: Int) -> Bool {
        editCode(url, current: current, new: 1) != nil
    }

    private func editCode(_ url: URL, current: Int, new: Int) -> Int? {
        let args: [Any] = [url.pathExtension.lowercased(), current, new]
        guard let result = js.objectForKeyedSubscript("editPlan")?.call(withArguments: args),
              js.exception == nil, result.isNumber, let code = Int(exactly: result.toDouble()),
              code != -1, code != Int.min else { return nil }
        return code
    }

    func plan(_ url: URL, old: Int, new: Int) throws -> RatingEdit {
        let current = try rating(url)
        guard current == old else { throw CardError.changed }
        guard let code = editCode(url, current: current, new: new) else { throw WriteIssue.incompatible }
        if code < -1 {
            return RatingEdit(offset: -code, insert: true, before: Data(), after: Self.jpegMarker(new))
        }
        func bytes(_ name: String) throws -> Data {
            guard let values = js.objectForKeyedSubscript(name)?.toArray() as? [NSNumber],
                  !values.isEmpty, values.count <= 512, values.allSatisfy({ (0...127).contains($0.intValue) })
            else { throw WriteIssue.incompatible }
            return Data(values.map { $0.uint8Value })
        }
        let before = try bytes("beforeBytes"), after = try bytes("afterBytes")
        guard before.count == after.count else { throw WriteIssue.incompatible }
        return RatingEdit(offset: code, insert: false, before: before, after: after)
    }

    // The preview path never supplies the offset of an editable metadata field.
    func embeddedPreview(_ url: URL) throws -> (Data, Int)? {
        _ = try rating(url, lookingForPreview: true)
        guard let at = js.objectForKeyedSubscript("previewOffset")?.toDouble(),
              let count = js.objectForKeyedSubscript("previewLength")?.toInt32(),
              let orientation = js.objectForKeyedSubscript("previewOrientation")?.toInt32(),
              let start = UInt64(exactly: at), start >= 8, count > 0, count <= 32*1024*1024
        else { return nil }
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let size = try h.seekToEnd()
        guard start < size, UInt64(count) <= size-start else { return nil }
        try h.seek(toOffset: start)
        guard let data = try h.read(upToCount: Int(count)), data.count == Int(count),
              data.starts(with: [0xff,0xd8]) else { return nil }
        return (data, Int(orientation))
    }

    static func jpegMarker(_ rating: Int) -> Data {
        let xml = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="\(rating)"/>
          </rdf:RDF>
        </x:xmpmeta>
        """
        var packet = Data("http://ns.adobe.com/xap/1.0/\0".utf8)
        packet.append(Data(xml.utf8))
        let n = packet.count + 2
        var marker = Data([0xff,0xe1,UInt8(n/256),UInt8(n%256)])
        marker.append(packet)
        return marker
    }

    static let program = #"""
// -3 malformed/unsupported, -2 no tag, -1 rejected, 0...5 explicit XMP rating.
var ratingOffset=-1, insertAt=-1, safeHeader=false;
var rawSlot=null, beforeBytes=[], afterBytes=[];
var previewOffset=-1, previewLength=0, previewOrientation=1;
const otherRaw=["nef","nrw","arw","sr2","srf","rw2","rwl","dng","raf","orf","pef","srw","3fr","fff"];
// For non-Canon RAW, accept only a single recognized primary rating location.
// JPEG previews in TIFF files are display data, never an edit target.
function rawEdit(ext,old,next) {
    if (!safeHeader || !rawSlot || rawSlot.ext!==ext || rawSlot.old!==old ||
        !Number.isInteger(next) || next<0 || next>5) return -1;
    const slot=rawSlot;
    const replacement=slot.prefix+String.fromCharCode(slot.binary?next:48+next)+slot.suffix;
    if(replacement.length!==slot.original.length || replacement.length>512) return -1;
    beforeBytes=Array.from(slot.original,c=>c.charCodeAt(0));
    afterBytes=Array.from(replacement,c=>c.charCodeAt(0));
    return slot.at;
}

function editPlan(ext,old,next){
    beforeBytes=[]; afterBytes=[];
    if(otherRaw.includes(ext)) return rawEdit(ext,old,next);
    if(!safeHeader || !Number.isInteger(next) || next<0 || next>5) return -1;
    if(old>=0 && old<=5 && ratingOffset>=0) {
        beforeBytes=[48+old]; afterBytes=[48+next];
        return ratingOffset;
    }
    if((ext==="jpg" || ext==="jpeg") && old===-2 && insertAt>=2) return -insertAt;
    return -1;
}
function scanRating(size, ext, lookingForPreview=false) {
    rawSlot=null; beforeBytes=[]; afterBytes=[];
    previewOffset=-1; previewLength=0; previewOrientation=1;
    ratingOffset=-1; insertAt=-1; safeHeader=false;
    const missing = -2, invalid = -3, windowSize = 16384;
    let cache = "", start = -1, budget = 4*1024*1024;
    function get(p,n) {
        if (p<0 || n<0 || p+n>size || n>1024*1024) throw Error("range");
        if (start>=0 && p>=start && p+n<=start+cache.length)
            return cache.slice(p-start,p-start+n);
        if (n>65536) {
            let t="";
            for(let i=0; i<n; i+=65536) t+=get(p+i,Math.min(65536,n-i));
            return t;
        }
        let len=Math.min(size-p,Math.max(windowSize,n));
        budget-=len;
        if(budget<0) throw Error("limit");
        start=p; cache=readAt(p,len);
        if(cache.length!==len) throw Error("read");
        return cache.slice(0,n);
    }
    function num(s,p,n,le) {
        if(p<0 || p+n>s.length) throw Error("short");
        let v=0;
        for(let i=0;i<n;i++) v=v*256+s.charCodeAt(p+(le?n-i-1:i));
        if(!Number.isSafeInteger(v)) throw Error("large");
        return v;
    }
    function be(p,n){return num(get(p,n),0,n,false);}
    function xmp(s,offset=-1) {
        const original=s;
        if(s.slice(0,2)==="\xff\xfe" || s.slice(0,2)==="\xfe\xff" || s.indexOf("\x00")>=0)
            s=s.replace(/\x00/g,"");
        let match=/(?:\s|^)(?:xmp|xap):Rating\s*=\s*["']\s*(-?[0-9]+(?:\.0+)?)\s*["']/i.exec(s)
            || /<(?:xmp|xap):Rating\s*>\s*(-?[0-9]+(?:\.0+)?)\s*<\//i.exec(s);
        if(!match) return missing;
        const v=Number(match[1]);
        if(offset>=0 && /^[0-5]$/.test(match[1]) &&
           (s.match(/(?:xmp|xap):Rating\b/gi)||[]).length === (match[0].startsWith("<") ? 2 : 1) &&
           s.includes("http://ns.adobe.com/xap/1.0/") && s.includes("rdf:Description")) {
            const pos=original.indexOf(match[0]);
            if(pos>=0) ratingOffset=offset+pos+match[0].indexOf(match[1]);
        }
        return Number.isInteger(v) && v>=-1 && v<=5 ? v : invalid;
    }
    function slot(at,old,original,prefix="",suffix="",binary=false) {
        rawSlot={ext,at,old,original,prefix,suffix,binary};
    }
    function rawPacket(packet,at,writable) {
        ratingOffset=-1;
        const v=xmp(packet,at);
        let last=packet.length;
        while(last && packet.charCodeAt(last-1)===0) last--;
        const body=packet.slice(0,last);
        const ambiguous=body.includes("\x00") || /<!|<\?xpacket\s+end\s*=\s*['"]r['"]|HasExtendedXMP|c2pa:/i.test(body);
        if(!writable || ambiguous || v===invalid || v===-1) return v;
        if((body.match(/<rdf:RDF\b/g)||[]).length!==1 ||
           (body.match(/<\/rdf:RDF>/g)||[]).length!==1 ||
           !/xmlns:rdf\s*=\s*["']http:\/\/www.w3.org\/1999\/02\/22-rdf-syntax-ns#["']/.test(body) ||
           body.indexOf("<rdf:Description")<=body.indexOf("<rdf:RDF") ||
           body.lastIndexOf("<rdf:Description")>=body.indexOf("</rdf:RDF>")) return v;
        if(v>=0) {
            const rel=ratingOffset-at;
            if(rel<body.indexOf("<rdf:Description") || rel>=body.indexOf("</rdf:RDF>")) return v;
            if(ratingOffset>=at && /xmlns:(?:xmp|xap)\s*=\s*["']http:\/\/ns.adobe.com\/xap\/1\.0\/["']/.test(body) &&
               !/\bRatingPercent\b/i.test(body) &&
               (body.match(/\bRating\b/gi)||[]).length===(/<(?:xmp|xap):Rating\s*>/i.test(body)?2:1))
                slot(ratingOffset,v,String(v));
            return v;
        }
        // Use only XMP's own explicit whitespace reserve. No moving directories,
        // image bytes, maker notes or offsets. Original and replacement are ASCII.
        if(/\bRating(?:Percent)?\b/i.test(body)) return v;
        const tail=/<\/rdf:RDF>(?:[ \t\r\n]*<\/x:xmpmeta>)?/.exec(body);
        if(!tail || tail[0].length>128) return v;
        const rest=body.slice(tail.index+tail[0].length);
        if(!/^[ \t\r\n]+(?:<\?xpacket\s+end\s*=\s*["']w["']\s*\?>[ \t\r\n]*)?$/.test(rest)) return v;
        const prefix='<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="';
        const suffix='"/>'+tail[0], length=prefix.length+1+suffix.length;
        const original=body.slice(tail.index,tail.index+length);
        if(original.length===length && /^[ \t\r\n]+$/.test(original.slice(tail[0].length)))
            slot(at+tail.index,missing,original,prefix,suffix);
        return v;
    }
    function preview(at,n,orientation=1) {
        if(!Number.isSafeInteger(at) || !Number.isSafeInteger(n) || at<8 || n<16 ||
           n>32*1024*1024 || at>size-n || n<=previewLength || be(at,2)!==0xffd8) return;
        previewOffset=at; previewLength=n;
        previewOrientation=orientation>=1 && orientation<=8 ? orientation : 1;
    }
    function fuji() {
        if(size<108 || get(0,16)!=="FUJIFILMCCD-RAW ") return invalid;
        const at=be(84,4), len=be(88,4), end=at+len;
        if(at<108 || len<4 || end>size || be(at,2)!==0xffd8) return invalid;
        if(lookingForPreview) { preview(at,len); return missing; }
        const meta=be(92,4), mn=be(96,4), cfa=be(100,4), cn=be(104,4);
        let writable=meta>=end && mn>0 && meta+mn<=cfa && cn>0 && cfa+cn<=size;
        let p=at+2, score=missing, packets=0;
        const id="http://ns.adobe.com/xap/1.0/\0";
        for(let i=0;i<256 && p<end;i++){
            if(be(p++,1)!==255) return invalid;
            while(p<end && be(p,1)===255) p++;
            if(p>=end) return invalid;
            const marker=be(p++,1);
            if(marker===0xd9) return invalid;
            if(marker===1 || (marker>=208 && marker<=215)) continue;
            if(p+2>end) return invalid;
            const n=be(p,2);
            if(n<2 || p+n>end) return invalid;
            if(marker===0xda) {
                safeHeader=writable && packets===1 && n>=6 && score!==invalid;
                return score;
            }
            if(marker===0xe1) {
                const segment=get(p+2,n-2);
                if(segment.startsWith(id)) {
                    if(++packets>1) return invalid;
                    score=rawPacket(segment.slice(id.length),p+2+id.length,writable);
                } else if(segment.startsWith("http://ns.adobe.com/xmp/extension/")) writable=false;
            }
            if(marker===0xeb) writable=false;
            p+=n;
        }
        return invalid;
    }
    function rawTiff() {
        if(size<8) return invalid;
        const order=get(0,2), le=order==="II";
        if(!le && order!=="MM") return invalid;
        const w=(at,n)=>num(get(at,n),0,n,le);
        const magic=w(2,2), big=magic===43 && ext==="dng";
        const pana=ext==="rw2" || ext==="rwl";
        if(big) {
            if(size<16 || w(4,2)!==8 || w(6,2)!==0) return invalid;
        } else if(pana) {
            if(magic!==85 && magic!==42) return invalid;
        } else if(ext==="orf") {
            if(magic!==0x4f52 && magic!==0x5352 && magic!==42) return invalid;
        } else if(magic!==42) return invalid;
        const width=big?8:4, countWidth=big?8:2, stride=big?20:12, header=big?16:8;
        const dir=w(width,width);
        if(dir<header || dir>size-countWidth) return invalid;
        const widths=[0,1,1,2,4,8,1,1,2,4,8,4,8,4,0,0,8,8,8];
        const seen=new Set();
        function directory(d,orientation=1) {
            if(seen.has(d) || d<header || d>size-countWidth || seen.size>=20) return;
            seen.add(d);
            const count=w(d,countWidth), first=d+countWidth, next=first+count*stride;
            if(count<1 || count>4096 || next>size-width) return;
            const fields=new Map(), ranges=[];
            let writable=true;
            for(let i=0;i<count;i++) {
                const p=first+i*stride, tag=w(p,2), type=w(p+2,2), n=w(p+4,width), pos=p+4+width;
                const bytes=(widths[type]||0)*n;
                if(!Number.isSafeInteger(bytes)) throw Error("large field");
                const at=bytes>width?w(pos,width):pos;
                if(fields.has(tag)) {
                    if(tag===700 || tag===0x4746 || tag===50706) throw Error("duplicate");
                    writable=false;
                }
                if(bytes>width) {
                    if(at<header || at>size-bytes || (at<next+width && at+bytes>d)) writable=false;
                    ranges.push({tag,at,end:at+bytes});
                }
                if(!widths[type] || tag===0x4749 || tag===0xcd41) writable=false;
                fields.set(tag,{type,n,at,bytes});
            }
            function values(tag,limit=1) {
                const f=fields.get(tag);
                if(!f || ![3,4,13,16,18].includes(f.type) || f.n>limit || f.at>size-f.bytes) return [];
                const a=[];
                for(let i=0;i<f.n;i++) a.push(w(f.at+i*widths[f.type],widths[f.type]));
                return a;
            }
            const one=tag=>values(tag)[0]||0;
            if(lookingForPreview) {
                const o=one(274)||orientation;
                if(pana && fields.has(46)) {
                    const f=fields.get(46);
                    if(f.type===7 || f.type===1) preview(f.at,f.bytes,o);
                }
                preview(one(513),one(514),o);
                if([6,7].includes(one(259)) && [2,6].includes(one(262)))
                    preview(one(273),one(279),o);
                const subs=values(330,16), sibling=w(next,width);
                for(const sub of subs) if(sub) directory(sub,o);
                if(sibling) directory(sibling,o);
                return;
            }
            if(ext==="dng") {
                const version=fields.get(50706);
                if(!version || version.type!==1 || version.n!==4 || w(version.at,1)!==1) return invalid;
            } else if(fields.has(50706)) writable=false;
            if(pana && magic!==85) writable=false;
            const make=fields.get(271);
            const makers={nef:/NIKON/,nrw:/NIKON/,arw:/SONY/,sr2:/SONY/,srf:/SONY/,
                rw2:/PANASONIC|LEICA/,rwl:/LEICA|PANASONIC/,orf:/OLYMPUS|OM (?:DIGITAL|SYSTEM)/,
                pef:/PENTAX|RICOH/,srw:/SAMSUNG/,"3fr":/HASSELBLAD/,fff:/HASSELBLAD/};
            if(ext!=="dng" && (!make || make.type!==2 || make.n>256 || make.at>size-make.n ||
                !makers[ext].test(get(make.at,make.n).toUpperCase()))) writable=false;
            const successor=w(next,width);
            if(successor!==0 && (successor<header || successor>size-countWidth || successor===d)) writable=false;
            // Sony's private Rating can be present without standard XMP.
            // Check the EXIF IFD and the exact MakerNote directory, read only.
            function sonyRating() {
                if(!["arw","sr2","srf"].includes(ext) || !make || make.type!==2 || make.n>256 ||
                   make.at>size-make.n || !/^SONY\b/i.test(get(make.at,make.n))) return missing;
                const exif=one(34665);
                if(exif<header || exif>size-2) return missing;
                const entries=w(exif,2);
                if(entries>1024 || exif+2+entries*12>size) return missing;
                for(let j=0;j<entries;j++) {
                    const p=exif+2+12*j;
                    if(w(p,2)!==37500 || w(p+2,2)!==7) continue;
                    const n=w(p+4,4), at=w(p+8,4);
                    if(at<header || n<14 || at>size-n) return missing;
                    const start=at+(get(at,12)==="SONY DSC \0\0\0"?12:0);
                    const count=w(start,2);
                    if(count>2048 || start+2+count*12>at+n) return missing;
                    for(let i=0;i<count;i++){
                        const pos=start+2+i*12;
                        if(w(pos,2)!==0x2002 || w(pos+2,2)!==4 || w(pos+4,4)!==1) continue;
                        const score=w(pos+8,4);
                        return score<=5 ? score : missing;
                    }
                }
                return missing;
            }
            const rating=fields.get(0x4746), packet=fields.get(700);
            let fallback=missing;
            if(rating) {
                if(rating.type!==3 || rating.n!==1 || w(rating.at,2)>5) return invalid;
                fallback=w(rating.at,2);
            }
            if(packet) {
                if(![1,7].includes(packet.type) || packet.n<=width || packet.n>1048576 ||
                   packet.at<header || packet.at>size-packet.n) return invalid;
                const lo=packet.at, hi=lo+packet.n;
                if(lo<next+width || rating || ranges.some(r=>r.tag!==700 && r.at<hi && r.end>lo))
                    writable=false;
                for(const tag of [330,34665,34853,513,273,324]) {
                    if(values(tag,512).some(offset=>offset>=lo && offset<hi)) writable=false;
                }
                if(successor>=lo && successor<hi) writable=false;
                for(const [a,b] of [[513,514],[273,279],[324,325]]) {
                    const offsets=values(a,512), sizes=values(b,512);
                    if(fields.has(a) && (!offsets.length || offsets.length!==sizes.length)) writable=false;
                    if(offsets.some((offset,i)=>offset<hi && offset+sizes[i]>lo)) writable=false;
                }
                const v=rawPacket(get(lo,packet.n),lo,writable);
                if(v===missing && !rating) {
                    const privateScore=sonyRating();
                    if(privateScore!==missing) { rawSlot=null; return privateScore; }
                }
                safeHeader=writable && v!==invalid;
                return v===missing?fallback:v;
            }
            if(rating && writable) {
                slot(rating.at+(le?0:1),fallback,String.fromCharCode(fallback),"","",true);
                safeHeader=true;
            }
            return rating ? fallback : sonyRating();
        }
        const v=directory(dir);
        return lookingForPreview?missing:(v===undefined?invalid:v);
    }
    function tiff(base,end){
        if(end-base<8) return invalid;
        let order=get(base,2), le=order==="II";
        if(!le && order!=="MM") return invalid;
        function word(at,n){ if(at+n>end) throw Error("IFD");return num(get(at,n),0,n,le); }
        if(word(base+2,2)!==42) return invalid;
        let dir=base+word(base+4,4), count=word(dir,2), score=missing;
        if(count>4096 || dir+2+count*12>end) return invalid;
        for(let i=0;i<count;i++) {
            let p=dir+2+i*12, tag=word(p,2), type=word(p+2,2), n=word(p+4,4);
            if(tag===700 && n>4) {
                let at=base+word(p+8,4);
                if(at+n>end) return invalid;
                let v=xmp(get(at,Math.min(n,1048576)),ext==="cr2" && n<=1048576 && at>=dir+2+12*count+4 ? at : -1);
                if(v!==missing) return v;
            }
            if(tag===0x4746 && type===3 && n===1) {
                let v=word(p+8,2);
                if(v<=5) score=v;
            }
        }
        return score;
    }
    function jpeg(){
        if(be(0,2)!==0xffd8) return invalid;
        let score=missing, p=2, canInsert=true, after=2;
        for(let k=0;k<256 && p<size;k++){
            if(be(p++,1)!==255) return invalid;
            while(p<size && be(p,1)===255) p++;
            let m=be(p++,1);
            if(m===218 || m===217) {
                if(m===218 && canInsert && score===missing) insertAt=after;
                return score;
            }
            if(m===1 || (m>=208 && m<=215)) continue;
            let len=be(p,2);
            if(len<2 || p+len>size) return invalid;
            if(m===225 && get(p+2,Math.min(6,len-2))==="Exif\x00\x00" && after===p-2) after=p+len;
            if(m===224 && after===p-2) after=p+len;
            if(m===226 && get(p+2,Math.min(4,len-2))==="MPF\x00") canInsert=false;
            if(m===225) {
                let s=get(p+2,len-2);
                if(s.startsWith("Exif\x00\x00")) {
                    let v=tiff(p+8,p+len);
                    if(v!==missing) score=v;
                } else {
                    canInsert=false;
                    let v=xmp(s,s.startsWith("http://ns.adobe.com/xap/1.0/\x00") ? p+2 : -1);
                    if(v!==missing) return v;
                }
            }
            p+=len;
        }
        return invalid;
    }
    function cr3() {
        if(size<16 || get(4,4)!=="ftyp") return invalid;
        let p=0;
        for(let k=0; k<1024 && p<size;k++){
            let len=be(p,4), type=get(p+4,4), h=8;
            if(len===1){ len=be(p+8,8); h=16; }
            else if(len===0) len=size-p;
            if(len<h || p+len>size) return invalid;
            if(type==="uuid" || type==="XMP " || type==="xml "){
                let skip=h+(type==="uuid"?16:0);
                if(len<skip) return invalid;
                let s=get(p+skip,Math.min(len-skip,1048576));
                const standard=type==="uuid" && get(p+h,16)==="\xbe\x7a\xcf\xcb\x97\xa9\x42\xe8\x9c\x71\x99\x94\x91\xe3\xaf\xac";
                let v=xmp(s,standard && len-skip<=1048576 ? p+skip : -1);
                if(v!==missing) return v;
            }
            p+=len; // Skip mdat completely, even if it precedes XMP.
        }
        return p===size ? missing : invalid;
    }
    try {
        if(!Number.isSafeInteger(size) || size<2) return invalid;
        if(otherRaw.includes(ext)) return ext==="raf" ? fuji() : rawTiff();
        if(lookingForPreview) return ext==="cr2" ? rawTiff() : missing;
        if(ext==="jpg" || ext==="jpeg") {
            safeHeader=size>8 && be(size-2,2)===0xffd9;
            return jpeg();
        }
        if(ext==="cr2") {
            safeHeader=size>=16 && get(0,12).slice(8)==="CR\x02\x00";
            return tiff(0,size);
        }
        if(ext==="cr3") { safeHeader=size>=16 && get(0,12).slice(8)==="crx "; return cr3(); }
        if(ext==="xmp") return xmp(get(0,Math.min(size,1048576)));
        return invalid;
    } catch (_) {safeHeader=false;rawSlot=null;return invalid;}
}
"""#
}
