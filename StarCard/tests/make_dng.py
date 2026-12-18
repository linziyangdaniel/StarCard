"""Build two disposable classic DNG test charts from known constant sensor levels.
Run from package root; intentionally does not overwrite previous test edits.
Each image uses an IFD0 JPEG thumbnail, a 16-bit uncompressed CFA SubIFD
and standard RGB primaries. This is not camera output.
"""
from pathlib import Path
from struct import pack
from shutil import copyfile
def le(fmt,*values): return pack('<'+fmt,*values)
def words(*vals): return (3,le(str(len(vals))+'H',*vals))
def num(v): return (4,le('I',v))
def text(s): return (2,s.encode('ascii')+b'\0')
def rational(values,signed=False):
    return (10 if signed else 5,b''.join(le('ii',v,10000) for v in values))
def image(score,jpeg,colors):
    attr='' if score is None else f' xmp:Rating="{score}"'
    xmp=('<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
         '<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/"'+attr+'/>'
         '</rdf:RDF></x:xmpmeta>'+' '*512).encode('ascii')
    w,h=512,320
    r,g,b=[round(65535*((v/255+.055)/1.055)**2.4) for v in colors]
    cfa=(le('HH',r,g)*(w//2)+le('HH',g,b)*(w//2))*(h//2)
    root={254:num(1),256:num(256),257:num(160),258:words(8,8,8),259:words(7),
          262:words(6),271:text('StarCard'),272:text('Synthetic CFA chart'),273:num(0),
          274:words(1),277:words(3),278:num(160),279:num(len(jpeg)),284:words(1),
          330:num(0),530:words(2,2),700:(1,xmp),50706:(1,bytes([1,4,0,0])),
          50707:(1,bytes([1,1,0,0])),50708:text('StarCard Synthetic CFA chart'),
          50721:rational([32405,-15371,-4985,-9693,18760,415,556,-2040,10572],True),
          50728:rational([10000]*3),50778:words(21)}
    raw={254:num(0),256:num(w),257:num(h),258:words(16),259:words(1),262:words(32803),
         273:num(0),277:words(1),278:num(h),279:num(len(cfa)),284:words(1),
         33421:words(2,2),33422:(1,bytes([0,1,1,2])),50710:(1,bytes([0,1,2])),
         50711:words(1),50714:words(0),50717:num(65535),50719:words(0,0),50720:words(w,h)}
    sub=8+6+12*len(root)
    root[330]=num(sub)
    start=sub+6+12*len(raw)
    def assemble():
        heap=bytearray()
        def directory(tags):
            entries=bytearray(le('H',len(tags)))
            for tag,(kind,value) in sorted(tags.items()):
                width={1:1,2:1,3:2,4:4,5:8,10:8}[kind]
                entries.extend(le('HHI',tag,kind,len(value)//width))
                if len(value)<=4: entries.extend(value.ljust(4,b'\0'))
                else:
                    entries.extend(le('I',start+len(heap)))
                    heap.extend(value)
                    if len(heap)%2: heap.append(0)
            return entries+bytes(4)
        return b'II'+le('HI',42,8)+directory(root)+directory(raw)+heap
    offset=len(assemble())
    root[273]=num(offset)
    raw[273]=num(offset+len(jpeg)+(len(jpeg)%2))
    return assemble()+jpeg+bytes(len(jpeg)%2)+cfa

if __name__=='__main__':
    path=Path('DNG-Test')
    path.mkdir(exist_ok=True)
    for i,score,colors in [(1,3,(82,91,108)),(2,None,(84,109,150))]:
        src=Path(f'TestCard/DCIM/100CANON/TEST_000{i}.JPG')
        stem=path/f'PAIR_0{i}'
        if stem.with_suffix('.DNG').exists() or stem.with_suffix('.JPG').exists():
            raise FileExistsError(stem)
        stem.with_suffix('.DNG').write_bytes(image(score,src.read_bytes(),colors))
        copyfile(src,stem.with_suffix('.JPG'))
