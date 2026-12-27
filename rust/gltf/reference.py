import argparse
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bridge"))
import swift_bridge

parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--swift-tree", type=Path)
parser.add_argument("--target")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(exist_ok=True, parents=True)
tree = args.swift_tree
if tree is None:
    last_with_swift_reader = "3f9fa226e"
    tree = out/"swift"
    archive = subprocess.check_output(["git", "archive", last_with_swift_reader, "Sources/LoomFuzz", "Sources/LoomGLTF",
                                       "Sources/Loom3D/Portable", "Sources/LoomUI/Portable", "Sources/LoomPortableSIMD", "Sources/LoomSIMD",
                                       "Sources/LoomWireBytes", "Sources/LoomModelPayload", "Tests/LoomGLTFTests"], cwd=Path(__file__).resolve().parents[2])
    tarfile.open(fileobj=io.BytesIO(archive)).extractall(tree, filter="data")
src = tree.resolve()/"Sources"
fuzz = (src/"LoomFuzz/Fuzz.swift").read_text()
gltf = (src/"LoomFuzz/FuzzGLTF.swift").read_text()
rng = fuzz[fuzz.index("public struct LoomFuzzRng"):fuzz.index("public enum LoomFuzz")]
mutate = fuzz[fuzz.index("    static let extremeU32"):fuzz.index("    static func mutateModelPayload")]
corpus = gltf[gltf.index("    static let gltfCorpus:"):gltf.index("    static func executeGLTF")]
demo = src/"Loom3D/Portable"
robot = (demo/"DemoGLTF3D.swift").read_text().replace("import LoomUI","")
types = (demo/"Math3D.swift").read_text().split("enum M3D")[0]
driver = "import LoomWireBytes\nimport LoomModelPayload\n"+types+robot+rng+"enum LoomFuzz {\n"+mutate+corpus+"}\n"+r"""
let args = CommandLine.arguments
if args.count == 4 {
    for i in Int(args[2])!..<(Int(args[2])!+Int(args[3])!) {
        var rng = LoomFuzzRng(seed:UInt64(args[1])!,iteration:i)
        print(LoomFuzz.mutateGLTF(&rng).base64EncodedString())
    }
} else if args.count == 2 && args[1] == "seeds" {
    for data in LoomFuzz.gltfCorpus { print(data.base64EncodedString()) }
} else {
    var policies = [GLTFImportOptions.untrusted,.plugin,.standard]
    if args.count == 2 && args[1] == "limits" {
        policies = Array(repeating: GLTFImportOptions.plugin, count: 32)
        policies[0].maxJSONBytes = 16
        policies[1].maxJSONDepth = 1
        policies[2].maxNodes = 0
        policies[3].maxAccessors = 0
        policies[4].maxBufferViews = 0
        policies[5].maxBuffers = 0
        policies[6].maxImages = 0
        policies[7].maxAnimations = 0
        policies[8].maxChannels = 1
        policies[9].maxNodeDepth = 0
        policies[10].maxMorphTargets = 0
        policies[11].maxMorphBytes = 1
        policies[12].maxBufferBytes = 1
        policies[13].maxImageBytes = 1
        policies[14].maxSourceImagePixels = 1
        policies[15].maxReadComponents = 8
        policies[16].limits.maxFileSize = 128
        policies[17].limits.maxMeshes = 0
        policies[18].limits.maxMaterials = 0
        policies[19].limits.maxTextures = 0
        policies[20].limits.maxVertices = 2
        policies[21].limits.maxTriangles = 0
        policies[22].limits.maxTextureDimension = 1
        policies[23].limits.maxTextureBytes = 1
        policies[24].limits.maxPayloadBytes = 16
        policies[25].limits.maxJoints = 8
        policies[26].limits.maxAnimationClips = 0
        policies[27].limits.maxKeyframesPerTrack = 1
        policies[28].limits.maxTotalKeyframes = 1
        policies[29].limits.maxEventsPerClip = 0
        policies[30].limits.maxNameBytes = 1
        policies[31].limits.maxAnimationDuration = 0.125
    }
    while let line = readLine() {
        let data = Data(base64Encoded:line)!
        for options in policies {
            do {
                if args.count == 2 && args[1] == "scene" {
                    guard data.count <= options.limits.maxFileSize else {
                        throw GLTFError.limitExceeded("file is larger than \(options.limits.maxFileSize) bytes")
                    }
                    let c = try GLTFContainer(data, options:options)
                    var d = try GLTFDocument(c,options:options)
                    print(try d.comparisonScene().base64EncodedString())
                    continue
                }
                if args.count == 2 && args[1] == "buffers" {
                    guard data.count <= options.limits.maxFileSize else {
                        throw GLTFError.limitExceeded("file is larger than \(options.limits.maxFileSize) bytes")
                    }
                    let c = try GLTFContainer(data, options:options)
                    let store = try GLTFStore(json:c.json, bin:c.bin, options:options)
                    var fields = Data()
                    func word(_ v:UInt32) {
                        for shift in stride(from:0,to:32,by:8) { fields.append(UInt8(truncatingIfNeeded:v >> shift)) }
                    }
                    word(UInt32(store.views.count))
                    word(UInt32(store.accessors.count))
                    var remaining = 65536
                    for (i,a) in store.accessors.enumerated() {
                        word(UInt32(a.count))
                        if a.count > remaining / a.element.components { continue }
                        remaining -= a.count*a.element.components
                        for f in try store.floats(i,[a.element],what:"comparison") { word(f.bitPattern) }
                        if [.ubyte,.ushort,.uint].contains(a.component) {
                            for n in try store.uints(i,[a.element],what:"comparison") { word(n) }
                        }
                    }
                    print(fields.base64EncodedString())
                    continue
                }
                let value = try GLTFImporter.encodedPayload(from:data, options:options)
                print(value.base64EncodedString())
            } catch GLTFError.notGLTF { print("!notGLTF") }
              catch let GLTFError.malformed(s) { print("!malformed " + Data(s.utf8).base64EncodedString()) }
              catch let GLTFError.limitExceeded(s) { print("!limitExceeded " + Data(s.utf8).base64EncodedString()) }
              catch let GLTFError.unsupported(s) { print("!unsupported " + Data(s.utf8).base64EncodedString()) }
              catch { fatalError(String(describing:error)) }
        }
    }
}
"""
(out/"main.swift").write_text(driver)
swift = [os.environ.get("SWIFTC","swiftc"),"-O","-j","6","-package-name","Loom","-I",out,*swift_bridge.include(out/"target"),"-module-cache-path",out/"modules"]
if args.target:
    swift.extend(["-target",args.target])
objects = swift_bridge.build(out/"target",swift)
modules = ["LoomSIMD","LoomWireBytes","LoomModelPayload"]
if sys.platform!="darwin":
    modules.insert(0,"LoomPortableSIMD")
for module in modules:
    obj = out/(module+(".obj" if os.name=="nt" else ".o"))
    subprocess.run([*swift,"-parse-as-library","-whole-module-optimization","-emit-object","-emit-module","-module-name",module,
                    "-emit-module-path",out/(module+".swiftmodule"),*sorted((src/module).glob("*.swift")),"-o",obj],check=True,cwd=out)
    objects.append(obj)
probe = out/"GLTFDocument.swift"
probe.write_text((src/"LoomGLTF"/probe.name).read_text()+r"""
extension GLTFDocument {
    mutating func comparisonScene() throws -> Data {
        try parseNodes()
        try parseScene()
        meshesJSON = try J.list(json,"meshes",max:max(1,limits.maxMeshes * 4),what:"meshes")
        materialsJSON = try J.list(json,"materials",max:limits.maxMaterials,what:"materials")
        texturesJSON = try J.list(json,"textures",max:options.maxImages,what:"textures")
        imagesJSON = try J.list(json,"images",max:options.maxImages,what:"images")
        try parseSkins()
        var bytes=Data()
        func word(_ n:Int) {
            for shift in stride(from:0,to:32,by:8) { bytes.append(UInt8(truncatingIfNeeded:n >> shift)) }
        }
        func floats<V:SIMD>(_ values:V) where V.Scalar == Float {
            for i in 0..<values.scalarCount { word(Int(values[i].bitPattern)) }
        }
        word(nodes.count)
        for i in order {
            let node=nodes[i]
            word(i)
            word(parent[i])
            word(inScene[i] ? 1 : 0)
            word(node.isHidden ? 1 : 0)
            word(node.mesh ?? -1)
            word(node.skin ?? -1)
            word(node.instances?.count ?? 0)
            word(node.name.utf8.count)
            bytes.append(contentsOf:node.name.utf8)
            floats(node.t)
            floats(node.r)
            floats(node.s)
            for col in 0..<4 { floats(global[i][col]) }
        }
        word(skins.count)
        for skin in skins {
            word(skin.joints.count)
            for (i,m) in zip(skin.joints,skin.inverseBind) {
                word(i)
                for col in 0..<4 { floats(m[col]) }
            }
        }
        return bytes
    }
}
""")
files = sorted(f for f in (src/"LoomGLTF").glob("*.swift") if f.name!=probe.name)
subprocess.run([*swift,*files,probe,out/"main.swift",demo/"GLTFWriter3D.swift",
                src/"LoomUI/Portable/PortablePNG.swift",*objects,
                "-o",out/("swift-reference.exe" if os.name=="nt" else "swift-reference")],check=True,cwd=out)
