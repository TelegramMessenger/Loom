import Foundation

while let row = readLine() {
    let v = row.split(separator: " ").map { Double(bitPattern: UInt64($0, radix: 16)!) }
    let transform = Affine(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
    let rect = transform.bounds(CGRect(x: v[6], y: v[7], width: v[8], height: v[9]))
    print([rect.origin.x, rect.origin.y, rect.size.width, rect.size.height].map { String(Double($0).bitPattern, radix: 16) }.joined(separator: " "))
}
