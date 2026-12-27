import argparse
import base64
import gzip
import json
import os
import random
from pathlib import Path
import struct
import zlib
import subprocess
import time

parser = argparse.ArgumentParser(description="Compare the GLTF container, store and decoded accessors against Swift.")
parser.add_argument("out", type=Path)
parser.add_argument("--seed", type=int, default=403)
parser.add_argument("--iterations",type=int,default=4096)
parser.add_argument("--seconds",type=int)
parser.add_argument("--first",type=int,default=0)
parser.add_argument("--stage",choices=["limits","buffers","scene","static","animated","textures","payload"],default="buffers")
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--record",type=Path)
mode.add_argument("--replay",type=Path)
args = parser.parse_args()
out = args.out.resolve()
pkg = Path(__file__).resolve().parent
suffix = ".exe" if os.name=="nt" else ""
swift = out/("swift-reference"+suffix)
tests = out/"swift" if (out/"swift/Tests").exists() else pkg.parents[1]
rust = out/"target/release/examples"/("buffers_compare"+suffix)
record = gzip.open(args.record,"wb",compresslevel=1) if args.record else None
if args.replay:
    rust = out/("rust-reference"+suffix)
else:
    subprocess.run(["cargo","build","-j","6","--release","--manifest-path",pkg/"Cargo.toml","--example","buffers_compare","--target-dir",out/"target"],check=True)
compared = accepted = 0

def compare(rows):
    global compared,accepted
    data = b"\n".join(rows)+b"\n"
    if record:
        record.write(f"{args.stage} {len(rows)}\n".encode()+data)
    try:
        reference = subprocess.check_output([swift,args.stage],input=data).splitlines()
        candidate = subprocess.check_output([rust,args.stage],input=data)
    except subprocess.CalledProcessError:
        (out/"failed-batch.txt").write_bytes(data)
        raise
    policies=32 if args.stage=="limits" else 3
    if len(reference)!=len(rows)*policies:
        raise RuntimeError("incomplete Swift batch")
    offset = 0
    for i,expected in enumerate(reference):
        kind,size = struct.unpack_from("<BQ",candidate,offset)
        offset += 9
        actual = candidate[offset:offset+size]
        tag = 0
        if expected.startswith(b"!"):
            error,_,expected = expected.partition(b" ")
            tag = [b"",b"!notGLTF",b"!malformed",b"!limitExceeded",b"!unsupported"].index(error)
        expected = base64.b64decode(expected,validate=True)
        if actual!=expected or len(actual)!=size or kind!=tag:
            (out/"difference.glb").write_bytes(base64.b64decode(rows[i//policies]))
            (out/"swift.bytes").write_bytes(expected)
            (out/"rust.bytes").write_bytes(actual)
            pos = next((k for k,(x,y) in enumerate(zip(actual,expected)) if x!=y),min(len(actual),len(expected)))
            raise SystemExit(f"comparison {compared} differs at byte {pos}, tags {tag} {kind}, saved in {out}")
        offset += size
        compared += 1
        accepted += tag==0
    if offset!=len(candidate):
        raise RuntimeError("extra Rust output")

def fixtures():
    seeds=subprocess.check_output([swift,"seeds"]).splitlines()
    if args.stage=="textures":
        rng=random.Random(390)
        case=json.loads(base64.b64decode(seeds[2]))
        case["textures"]=[dict(source=0)]
        case["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]=dict(index=0)
        def textured(data):
            case["images"]=[dict(uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode())]
            for mode in ("BLEND","OPAQUE"):
                case["materials"][0]["alphaMode"]=mode
                yield base64.b64encode(json.dumps(case).encode())
        import re
        sample=(tests/"Tests/LoomGLTFTests/GLTFKTX2Tests.swift").read_text()
        for value in re.findall(r'ktx: "([^"]+)"',sample):
            image=base64.b64decode(value)
            yield from textured(image)
        sample=(tests/"Tests/LoomGLTFTests/GLTFWebPTests.swift").read_text()
        for value in re.findall(r'webp: "([^"]+)"',sample):
            image=base64.b64decode(value)
            yield from textured(image)
        sample=(tests/"Tests/LoomGLTFTests/GLTFJPEGTests.swift").read_text()
        for value in re.findall(r'jpeg: "([^"]+)"',sample):
            yield from textured(base64.b64decode(value))
        chunk=lambda tag,body:struct.pack(">I",len(body))+tag+body+struct.pack(">I",zlib.crc32(tag+body))
        adam7=[(0,0,8,8),(4,0,8,8),(0,4,4,8),(2,0,4,4),(0,2,2,4),(1,0,2,2),(0,1,1,2)]
        for kind,channels,depths in [(0,1,(1,2,4,8,16)),(2,3,(8,16)),(3,1,(1,2,4,8)),(4,2,(8,16)),(6,4,(8,16))]:
            for depth in depths:
                for width,height in [(1,1),(2,3),(7,5),(9,9),(33,17),(1025,3),(3,1025)]:
                    for interlace in (0,1):
                        raw=bytearray()
                        for x,y,dx,dy in adam7 if interlace else [(0,0,1,1)]:
                            if x<width and y<height:
                                columns,rows=(width-x+dx-1)//dx,(height-y+dy-1)//dy
                                for row in range(rows):
                                    raw.append(rng.randrange(5))
                                    raw+=bytes(rng.choice([0,0,1,127,254,255,rng.randrange(256)]) for _ in range((columns*channels*depth+7)//8))
                        head=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",width,height,depth,kind,0,0,interlace))
                        if kind==3:
                            head+=chunk(b"PLTE",rng.randbytes(3*rng.randrange(1,min(256,1<<depth)+1)))
                            if rng.random()<0.5:
                                head+=chunk(b"tRNS",rng.randbytes(rng.randrange(1,9)))
                        elif kind in (0,2) and rng.random()<0.5:
                            head+=chunk(b"tRNS",b"".join(struct.pack(">H",rng.choice([0,1,255,rng.randrange(1<<depth)])) for _ in range(channels)))
                        end=chunk(b"IEND",b"")
                        yield from textured(head+chunk(b"IDAT",zlib.compress(bytes(raw)))+end)
                        if width==7:
                            broken=bytearray(raw)
                            broken[0]=rng.choice([5,255])
                            for body in (bytes(broken),bytes(raw[:-1]),bytes(raw)+b"\0"):
                                yield from textured(head+chunk(b"IDAT",zlib.compress(body))+end)
                            whole=head+chunk(b"IDAT",zlib.compress(bytes(raw)))+end
                            yield from textured(whole[:-rng.randrange(1,len(whole)-8)])
                            damaged=bytearray(whole)
                            damaged[rng.randrange(8,len(damaged))]^=1
                            yield from textured(bytes(damaged))
        for codec in (71,74,77,80,83,98):
            for size in (1,4,11,48):
                header=bytearray(148)
                for pos,value in [(4,124),(12,size),(16,size),(76,32),(80,4),(128,codec),(132,3),(140,1)]:
                    struct.pack_into("<I",header,pos,value)
                header[:4]=b"DDS "
                header[84:88]=b"DX10"
                count=((size+3)//4)**2
                data=bytearray(rng.randbytes(count*(8 if codec in (71,80) else 16)))
                if codec==98:
                    for j in range(count):
                        data[j*16]=(data[j*16] | 1) << (j%8) & 255
                yield from textured(header+data)
                yield from textured(header+data[:-1])
        return
    if args.stage=="animated":
        yield seeds[0]
        draco=base64.b64decode(seeds[4])
        assert b'"NORMAL":2,"POSITION":0' in draco
        damaged=bytearray(draco)
        damaged[damaged.index(b"DRACO")+30]^=32
        yield base64.b64encode(damaged)
        yield base64.b64encode(draco.replace(b'"NORMAL":2,"POSITION":0',b'"NORMAL":2,"POSITION":2'))
        for mode in ("STEP","LINEAR","CUBICSPLINE"):
            for count in (1,2,4,6):
                for normals in (False,True):
                    case=json.loads(base64.b64decode(seeds[2]))
                    primitive=case["meshes"][0]["primitives"][0]
                    if normals:
                        primitive["attributes"]["NORMAL"]=0
                    primitive["targets"]=[dict(POSITION=0,NORMAL=0)]*count
                    def scalars(numbers):
                        data=struct.pack("<"+"f"*len(numbers),*numbers)
                        case["buffers"].append(dict(byteLength=len(data),uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode()))
                        case["bufferViews"].append(dict(buffer=len(case["buffers"])-1,byteLength=len(data)))
                        case["accessors"].append(dict(bufferView=len(case["bufferViews"])-1,componentType=5126,count=len(numbers),type="SCALAR"))
                        return len(case["accessors"])-1
                    sam=dict(input=scalars([0,0.33,1]),output=scalars([i*0.125-1.3 for i in range(count*(9 if mode=="CUBICSPLINE" else 3))]),interpolation=mode)
                    case["animations"]=[dict(samplers=[sam],channels=[dict(sampler=0,target=dict(node=1,path="weights"))])]
                    for w in ([],[0.5],[10,0,0.8],[-1001]):
                        case["nodes"][1]["weights"]=w
                        yield base64.b64encode(json.dumps(case).encode())
        clip=json.loads(open(pkg/"tests/clip.rs").read().split('br#"')[1].split('"#')[0])
        yield base64.b64encode(json.dumps(clip).encode())
        nan=struct.unpack("<f",struct.pack("<I",0x7fc00000))[0]
        inf=float("inf")
        patterns=([0,1,2],[0,1,1,2],[1,1,1],[0,0],[0,2**-149,2*2**-149],[0,1e30,3e38],[0,0.5,0.25],[-1,0,1],[nan,1,2],[0,nan,2],[0,1,nan],[nan,nan],[0,1,inf],[inf,inf],[0,0.001,0.002,0.003,5,5,5,9],[0.25])
        for pattern_index,(first,second) in enumerate([(a,b) for a in patterns for b in ([0,1,2],[0,0.5,1,1.5],[2,3],[nan,1])]):
            for mode in ("LINEAR","STEP","CUBICSPLINE"):
                rng=random.Random(pattern_index*3+len(mode))
                case=json.loads(base64.b64decode(seeds[2]))
                def accessor(numbers,kind,width):
                    data=struct.pack("<"+"f"*len(numbers),*numbers)
                    case["buffers"].append(dict(byteLength=len(data),uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode()))
                    case["bufferViews"].append(dict(buffer=len(case["buffers"])-1,byteLength=len(data)))
                    case["accessors"].append(dict(bufferView=len(case["bufferViews"])-1,componentType=5126,count=len(numbers)//width,type=kind))
                    return len(case["accessors"])-1
                case["nodes"][0].pop("rotation",None)
                samplers,channels=[],[]
                for node,path,kind,width,times in ((0,"rotation","VEC4",4,first),(1,"translation","VEC3",3,second),(1,"rotation","VEC4",4,second)):
                    rows=len(times)*(3 if mode=="CUBICSPLINE" else 1)
                    values=[rng.uniform(-1,1) for _ in range(rows*width)]
                    samplers.append(dict(input=accessor(times,"SCALAR",1),output=accessor(values,kind,width),interpolation=mode))
                    channels.append(dict(sampler=len(samplers)-1,target=dict(node=node,path=path)))
                case["animations"]=[dict(samplers=samplers,channels=channels)]
                yield base64.b64encode(json.dumps(case).encode())
        for case_index in range(40):
            rng=random.Random(700+case_index)
            keys=rng.choice([2,3,15,16,17,33,100])
            pool=[[0,0,0,0],[0,0,0,1],[0,0,0,-1],[1,0,0,0],[0,-1,0,0],[1e-20,0,0,0],[1e20,1e20,0,0],[0.5,0.5,0.5,0.5],[-0.5,-0.5,-0.5,-0.5],[3e-7,0,0,0],[1e-6,0,0,0]]
            case=json.loads(base64.b64decode(seeds[2]))
            case["nodes"][0].pop("rotation",None)
            def accessor(numbers,kind,width):
                data=struct.pack("<"+"f"*len(numbers),*numbers)
                case["buffers"].append(dict(byteLength=len(data),uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode()))
                case["bufferViews"].append(dict(buffer=len(case["buffers"])-1,byteLength=len(data)))
                case["accessors"].append(dict(bufferView=len(case["bufferViews"])-1,componentType=5126,count=len(numbers)//width,type=kind))
                return len(case["accessors"])-1
            times=sorted(rng.choice([0,0.5,1,1.5,2,2.5,3,rng.random()*3]) for _ in range(keys))
            other=sorted(rng.random()*3 for _ in range(rng.choice([1,2,5,40])))
            values=[]
            for _ in range(keys):
                values.extend(rng.choice(pool) if rng.random()<0.4 else [rng.gauss(0,1) for _ in range(4)])
            second=[]
            for _ in other:
                second.extend([rng.gauss(0,1) for _ in range(4)])
            samplers=[dict(input=accessor(times,"SCALAR",1),output=accessor(values,"VEC4",4),interpolation="LINEAR"),
                      dict(input=accessor(other,"SCALAR",1),output=accessor(second,"VEC4",4),interpolation="LINEAR")]
            case["animations"]=[dict(samplers=samplers,channels=[dict(sampler=0,target=dict(node=1,path="rotation")),dict(sampler=1,target=dict(node=0,path="rotation"))])]
            yield base64.b64encode(json.dumps(case).encode())
        return
    if args.stage=="static":
        for count in (3,300000):
            data=struct.pack("<9f",-0.0,0,0,1,-0.0,0,-0.0,1,2**-149)*(count//3)
            primitive=dict(attributes=dict(POSITION=0))
            value=dict(asset=dict(version="2.0"),buffers=[dict(byteLength=len(data))],bufferViews=[dict(buffer=0,byteLength=len(data))],accessors=[dict(bufferView=0,componentType=5126,count=count,type="VEC3")],meshes=[dict(primitives=[primitive]*(2 if count==3 else 1))],nodes=[dict(mesh=0)],scenes=[dict(nodes=[0])],scene=0)
            doc=json.dumps(value).encode()
            doc+=b" "*(-len(doc)%4)
            yield base64.b64encode(struct.pack("<5I",0x46546c67,2,28+len(doc)+len(data),len(doc),0x4e4f534a)+doc+struct.pack("<2I",len(data),0x004e4942)+data)
        for seed in (1,2,3,5):
            yield seeds[seed]
        glb=base64.b64decode(seeds[5])
        size=struct.unpack_from("<I",glb,12)[0]
        painted=json.loads(glb[20:20+size])
        for normal in (None,0,1):
            for shade in (None,0,1):
                for gloss in (None,0,1):
                    for strength in (0,0.625,1):
                        material={"pbrMetallicRoughness":{}}
                        painted["materials"][0]=material
                        if normal is not None:
                            material["normalTexture"]=dict(index=normal,scale=0.33)
                        if shade is not None:
                            material["occlusionTexture"]=dict(index=shade,strength=strength)
                        if gloss is not None:
                            material["pbrMetallicRoughness"]["metallicRoughnessTexture"]=dict(index=gloss)
                        yield base64.b64encode(json.dumps(painted).encode())
        case=json.loads(base64.b64decode(seeds[2]))
        for i in range(100):
            case["nodes"][0]["rotation"]=[i*0.136,0.1,1.1,-1]
            case["nodes"][1]["translation"]=[i,-2.1,4]
            case["nodes"][1]["scale"]=[i/14,-i/19,1]
            case["materials"][0]["pbrMetallicRoughness"]["baseColorFactor"]=[i/100,0.3,0.8,1]
            yield base64.b64encode(json.dumps(case).encode())
        for kind,component,bound,pack in ((0,5123,65536,"<H"),(1,5121,256,"<B"),(2,5126,0,"<f")):
            rng=random.Random(900+kind)
            vertices=16384
            order=list(range(65536))
            rng.shuffle(order)
            numbers=[order[i]%bound if bound else 0 for i in range(vertices*4)]
            if kind==0:
                numbers=order
            elif kind==2:
                numbers=[rng.random() for _ in range(vertices*4)]
            colour=b"".join(struct.pack(pack,n) for n in numbers)
            positions=struct.pack("<"+"f"*(vertices*3),*[rng.uniform(-1,1) for _ in range(vertices*3)])
            indices=struct.pack("<3H",0,1,2)+b"\0\0"
            data=positions+colour+indices
            case=dict(asset=dict(version="2.0"),buffers=[dict(byteLength=len(data),uri="data:application/octet-stream;base64,"+base64.b64encode(data).decode())],
                      bufferViews=[dict(buffer=0,byteOffset=0,byteLength=len(positions)),dict(buffer=0,byteOffset=len(positions),byteLength=len(colour)),dict(buffer=0,byteOffset=len(positions)+len(colour),byteLength=6)],
                      accessors=[dict(bufferView=0,componentType=5126,count=vertices,type="VEC3",min=[-1,-1,-1],max=[1,1,1]),
                                 dict(bufferView=1,componentType=component,count=vertices,type="VEC4",normalized=component!=5126),
                                 dict(bufferView=2,componentType=5123,count=3,type="SCALAR")],
                      meshes=[dict(primitives=[dict(attributes=dict(POSITION=0,COLOR_0=1),indices=2)])],nodes=[dict(mesh=0)],scenes=[dict(nodes=[0])],scene=0)
            yield base64.b64encode(json.dumps(case).encode())
        for mode in range(8):
            for attr in ("POSITION","NORMAL","TEXCOORD_0","_CARD","COLOR_0"):
                for n in (0,1,2,3):
                    case=json.loads(base64.b64decode(seeds[2]))
                    primitive=case["meshes"][0]["primitives"][0]
                    primitive["mode"]=mode
                    primitive["attributes"][attr]=n
                    yield base64.b64encode(json.dumps(case).encode())
        return
    yield from seeds
    if args.stage=="payload":
        base=base64.b64decode(seeds[2])
        for token in ("0e29999999999999999","0e000000000000001","0e0000000000000001","-1e309","1e309",
                      "0.12345678901234567e-129","0.123456789012345678e-110","0.123456789012345678e-111",
                      "123456789012345678e127","123456789012345678e128","0.12345678901234e-0100"):
            yield base64.b64encode(b'{"extra":'+token.encode()+b','+base[1:])
    if args.stage in ("limits","payload"):
        return
    if args.stage=="scene":
        def encoded(**fields):
            return base64.b64encode(json.dumps(dict(asset=dict(version="2.0"),**fields)).encode())
        for n in (0,1,2,255,256,257,258,1024):
            nodes = [dict(children=[i+1]) for i in range(n)]+[{}]
            yield encoded(nodes=nodes)
            nodes[-1]=dict(children=[0])
            yield encoded(nodes=nodes)
        for field in ("translation","scale","rotation","matrix","weights","children","skin","mesh"):
            for value in (False,None,-1,1,[],[2],[1,2,3],[0,0,0,0],[1e39]*3):
                yield encoded(nodes=[{field:value}])
        for i in range(64):
            node=dict(scale=[0.2,1.2,-3],translation=[1.25,1e-4,0],rotation=[i/84,1/3,-0.257,0.5],name="\x07x/名前")
            yield encoded(nodes=[dict(children=[1],**node),node])
            yield encoded(nodes=[dict(matrix=[1,0,0,0,0,0.2,i/84,0,0,-0.3,1,0,4,5,6,1])])
        return
    for typ in (5120,5121,5122,5123,5124,5125,5126):
        for shape in ("SCALAR","VEC2","VEC3","VEC4","MAT2","MAT3","MAT4"):
            for stride in (0,4,8,12,16,64):
                for normalized in (True,False):
                    b = bytes(range(256))
                    view = dict(buffer=0,byteLength=len(b))
                    if stride:
                        view["byteStride"] = stride
                    a = dict(bufferView=0,componentType=typ,type=shape,count=4,normalized=normalized)
                    value = dict(asset=dict(version="2.0"),buffers=[dict(byteLength=len(b),uri="data:;base64,"+base64.b64encode(b).decode())],bufferViews=[view],accessors=[a])
                    for index in (None,0,2,3,4,250):
                        if index is not None:
                            a["sparse"] = dict(count=2,indices=dict(bufferView=0,componentType=5121,byteOffset=index),values=dict(bufferView=0,byteOffset=5))
                        yield base64.b64encode(json.dumps(value).encode())

def run():
    batch = []
    for row in fixtures():
        batch.append(row)
        if len(batch)==(1 if args.stage=="limits" else 64):
            compare(batch)
            batch = []
    if batch:
        compare(batch)
    start = last = time.monotonic()
    index = args.first
    while args.stage not in ("limits","static","animated","textures"):
        count = 32
        if args.seconds is None:
            count = min(count,args.first+args.iterations-index)
            if count<=0:
                break
        elif time.monotonic()-start>=args.seconds:
            break
        rows = subprocess.check_output([swift,str(args.seed),str(index),str(count)]).splitlines()
        if len(rows)!=count:
            raise RuntimeError("incomplete generator batch")
        compare(rows)
        index += count
        now = time.monotonic()
        if now-last>=60:
            print(f"{now-start:.1f}s next {index}, {compared} comparisons",flush=True)
            last = now
    print(f"{time.monotonic()-start:.1f}s seed {args.seed} iterations [{args.first}, {index})")

if args.replay:
    with gzip.open(args.replay,"rb") as source:
        while header:=source.readline():
            args.stage,count=header.decode().split()
            rows=[source.readline() for _ in range(int(count))]
            if not rows or not all(row.endswith(b"\n") for row in rows):
                raise RuntimeError("incomplete replay")
            compare([row[:-1] for row in rows])
    if not compared:
        raise RuntimeError("empty replay")
elif record:
    with record:
        for args.stage in ("limits","textures","animated","static","payload"):
            run()
else:
    run()
print(f"{compared} comparisons, {accepted} decoded, {compared-accepted} refused, zero differences")
