import hashlib
import math

SHA256 = bytes.fromhex("608648016503040201")
RSA = bytes.fromhex("2a864886f70d010101")
ECDSA = bytes.fromhex("2a8648ce3d040302")
EC_KEY = bytes.fromhex("2a8648ce3d0201")
DATA = bytes.fromhex("2a864886f70d010701")
SIGNED = bytes.fromhex("2a864886f70d010702")
TYPE = bytes.fromhex("2a864886f70d010903")
DIGEST = bytes.fromhex("2a864886f70d010904")
OTHER = bytes.fromhex("2a03040506")
CURVES = {"p256": "2a8648ce3d030107", "p384": "2b81040022", "p521": "2b81040023"}
NULL = b"\x05\x00"


def der(tag, *parts):
    body = b"".join(parts)
    count = len(body)
    if count < 0x80:
        return bytes([tag, count]) + body
    digits = count.to_bytes((count.bit_length() + 7) // 8, "big")
    return bytes([tag, 0x80 | len(digits)]) + digits + body


def ber(tag, *parts):
    return bytes([tag, 0x80]) + b"".join(parts) + b"\0\0"


def nested(depth, wrap, tag=0x30):
    value = NULL
    for _ in range(depth):
        value = wrap(tag, value)
    return value


def name(identifier, *parameters):
    return der(0x30, der(0x06, identifier), *parameters)


def integer(value):
    return der(0x02, value.to_bytes(value.bit_length() // 8 + 1, "big"))


def children(value):
    found = []
    while value:
        start, count = 2, value[1]
        if count >= 0x80:
            start = 2 + count - 0x80
            count = int.from_bytes(value[2:start], "big")
        found.append((value[0], value[start:start + count], value[:start + count]))
        value = value[start + count:]
    return found


def padded(make, size):
    count = size - len(make(b""))
    for pad in range(count, max(count - 12, -1), -1):
        value = make(bytes(pad))
        if len(value) == size:
            return value
    raise ValueError(size)


def is_prime(value, dice):
    if any(value % small == 0 for small in (3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37)):
        return False
    odd = value - 1
    shift = (odd & -odd).bit_length() - 1
    odd >>= shift
    for _ in range(12):
        power = pow(dice.randrange(2, value - 1), odd, value)
        if power in (1, value - 1):
            continue
        for _ in range(shift - 1):
            power = power * power % value
            if power == value - 1:
                break
        else:
            return False
    return True


class Key:
    def __init__(self, bits, exponent, dice):
        self.modulus, order = 1, 1
        while self.modulus.bit_length() < bits:
            left = bits - self.modulus.bit_length()
            low, high = 1 << 120, 1 << 121
            if left < 250:
                low = (1 << bits - 1) // self.modulus + 1
                high = ((1 << bits) - 1) // self.modulus
                if left > 130:
                    low, high = 1 << 110, 1 << 111
            prime = dice.randrange(low, high) | 1
            if prime < high and math.gcd(prime - 1, exponent) == 1 and order % prime and is_prime(prime, dice):
                self.modulus *= prime
                order *= prime - 1
        assert self.modulus.bit_length() == bits
        self.exponent, self.secret = exponent, pow(exponent, -1, order)

    def info(self, *parameters):
        key = der(0x30, integer(self.modulus), integer(self.exponent))
        return der(0x30, name(RSA, *(parameters or [NULL])), der(0x03, b"\0", key))

    def sign(self, content):
        size = (self.modulus.bit_length() + 7) // 8
        info = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(content).digest()
        block = b"\0\1" + b"\xff" * (size - len(info) - 3) + b"\0" + info
        return pow(int.from_bytes(block, "big"), self.secret, self.modulus).to_bytes(size, "big")


def certificate(info, serial=b"\x05", issuer=der(0x30, der(0x0c, b"Issuer")), extra=b""):
    body = der(0x30, der(0xa0, integer(2)), der(0x02, serial), name(RSA, NULL), issuer, der(0x30), der(0x30), info, extra)
    return der(0x30, body, name(RSA, NULL), der(0x03, b"\0"))


def message(content, pinned, value, kind=RSA, serial=b"\x05", issuer=der(0x30, der(0x0c, b"Issuer")), attributes=b"", unsigned=b"",
            digests=None, revocations=b"", others=b"", identity=None):
    signer = der(0x30, integer(1), identity or der(0x30, issuer, der(0x02, serial)), name(SHA256, NULL), attributes, name(kind), der(0x04, value), unsigned)
    body = der(0x30, integer(1), digests or der(0x31, name(SHA256, NULL)), der(0x30, der(0x06, DATA), der(0xa0, der(0x04, content))),
               der(0xa0, pinned, others), revocations, der(0x31, signer))
    return der(0x30, der(0x06, SIGNED), der(0xa0, body))


def odd_cases(recorded, content, dice):
    key = Key(1024, 65537, dice)
    own, value = certificate(key.info()), key.sign(content)
    for curve, identifier in CURVES.items():
        plain, pinned = recorded[f"good-plain-{curve}"]
        fields = [field for field in children(children(children(pinned)[0][1])[0][1]) if field[0] != 0xa0]
        point = children(fields[5][1])[1][1][1:]
        size = len(point) // 2
        x, y = point[1:1 + size], point[1 + size:]
        signer = children(children(children(children(plain)[0][1])[1][1])[0][1])[-1][1]
        signature = children(children(signer)[0][1])[-1][1]
        forms = {"04 x y": point, "02 x": b"\2" + x, "03 x": b"\3" + x, "06 x y": b"\6" + point[1:], "07 x y": b"\7" + point[1:],
                 "05 x": b"\5" + x, "00": b"\0", "04 x y 00": point + b"\0", "x y": point[1:], "04 y x": b"\4" + y + x}
        for form, encoded in forms.items():
            info = der(0x30, name(EC_KEY, der(0x06, bytes.fromhex(identifier))), der(0x03, b"\0", encoded))
            yield f"{curve}: point as {form}", message(content, certificate(info), signature, ECDSA), certificate(info)
        for title, parameters in {"no parameters": [], "NULL": [NULL], "explicit parameters": [der(0x30, integer(1))],
                                  "two names": [der(0x06, bytes.fromhex(identifier))] * 2, "unknown name": [der(0x06, OTHER)]}.items():
            info = der(0x30, name(EC_KEY, *parameters), der(0x03, b"\0", point))
            yield f"{curve}: {title}", message(content, certificate(info), signature, ECDSA), certificate(info)
    for exponent in (3, 65537, 2**32 + 1, 2**33 - 1, 2**33 + 1, 2**63 - 1, 2**64 - 1, 2**64 + 1, 2**65 - 1):
        other = Key(1024, exponent, dice)
        yield f"exponent {exponent}", message(content, certificate(other.info()), other.sign(content)), certificate(other.info())
    for exponent in (0, 1, 2, 65536):
        info = der(0x30, name(RSA, NULL), der(0x03, b"\0", der(0x30, integer(key.modulus), integer(exponent))))
        yield f"exponent {exponent}", message(content, certificate(info), value), certificate(info)
    for bits in (1016, 1023, 1024, 1025, 1031, 1032, 1033, 2047, 2048, 2049, 3072, 4095, 4096, 4097, 8184, 8185, 8191, 8192, 8193, 8200):
        other = Key(bits, 65537, dice)
        yield f"modulus of {bits} bits", message(content, certificate(other.info()), other.sign(content)), certificate(other.info())
    for title, parameters in {"other parameters": [der(0x30)], "NULL with content": [der(0x05, b"\0")], "two parameters": [NULL, NULL]}.items():
        info = key.info(*parameters)
        yield f"RSA key with {title}", message(content, certificate(info), value), certificate(info)
    for count in (20, 21, 64, 127, 128, 300):
        serial = b"\x01" * count
        pinned = certificate(key.info(), serial)
        yield f"serial number of {count} bytes", message(content, pinned, value, serial=serial), pinned
    pinned = certificate(key.info(), b"\0\0\5")
    yield "serial number with zeros in front", message(content, pinned, value, serial=b"\0\0\5"), pinned
    yield "the same serial number, written shorter", message(content, pinned, value), pinned
    issuer = b"\x30\x81\x08" + der(0x0c, b"Issuer")
    pinned = certificate(key.info(), issuer=issuer)
    yield "issuer with a long length", message(content, pinned, value, issuer=issuer), pinned
    yield "the same issuer, written shorter", message(content, pinned, value), pinned

    inner = {"right": der(0x04, b"key"), "other": der(0x04, b"yek"), "of another type": der(0x02, b"key"), "cut": b"\x04\x09key", "with more after it": der(0x04, b"key") + NULL}
    for first in inner:
        for second in inner:
            both = b"".join(der(0x30, der(0x06, b"\x55\x1d\x0e"), der(0x04, inner[kind])) for kind in (first, second))
            pinned = certificate(key.info(), extra=der(0xa3, der(0x30, both)))
            yield f"two key identifiers, {first}, then {second}", message(content, pinned, value, identity=der(0x80, b"key")), pinned

    def signed(*attributes, wrap=der):
        required = [der(0x30, der(0x06, TYPE), der(0x31, der(0x06, DATA))), der(0x30, der(0x06, DIGEST), der(0x31, der(0x04, hashlib.sha256(content).digest())))]
        body = [*required, *attributes]
        return {"attributes": wrap(0xa0, *body), "value": key.sign(wrap(0x31, *body))}

    def attribute(value, wrap=der):
        return der(0x30, der(0x06, OTHER), wrap(0x31, value))

    for title, extra in {"00 00": b"\0\0", "a long length": b"\x04\x81\x01\0", "a list without length": ber(0x30, NULL)}.items():
        yield f"attribute with {title}", message(content, own, **signed(attribute(extra))), own
        yield f"revocations with {title}", message(content, own, value, revocations=der(0xa1, extra)), own
        yield f"revocations without length, with {title}", message(content, own, value, revocations=ber(0xa1, extra)), own
        yield f"certificates with {title}", message(content, own, value, others=extra), own
        yield f"unsigned attributes with {title}", message(content, own, value, unsigned=der(0xa1, extra)), own
        pinned = certificate(key.info(), extra=extra)
        yield f"certificate with {title}", message(content, pinned, value), pinned
    deep = {"200 levels with length": nested(200, der), "200 levels without length": nested(200, ber)}
    for count in (64, 65, 300):
        deep[f"{count} elements in a list with length"] = der(0x30, NULL * count)
        deep[f"{count} elements in a list without length"] = ber(0x30, NULL * count)
        deep[f"{count} elements two lists down, without length"] = ber(0x30, ber(0x30, NULL * count))
        deep[f"{count} elements in a list without length, inside one with length"] = der(0x30, ber(0x30, NULL * count))
    for title, extra in deep.items():
        yield f"revocations: {title}", message(content, own, value, revocations=der(0xa1, extra)), own
        yield f"attribute: {title}", message(content, own, **signed(attribute(extra))), own
        pinned = certificate(key.info(), extra=extra)
        yield f"certificate: {title}", message(content, pinned, value), pinned
        yield f"another certificate: {title}", message(content, own, value, others=certificate(key.info(), b"\6", extra=extra)), own
    for wrap in (der, ber):
        kind = "without length" if wrap is ber else "with length"
        for depth in range(1, 21):
            deep = nested(depth, wrap)
            yield f"{depth} levels {kind} in revocations", message(content, own, value, revocations=der(0xa1, deep)), own
            yield f"{depth} levels {kind} in an attribute", message(content, own, **signed(attribute(deep))), own
            pinned = certificate(key.info(), extra=deep)
            yield f"{depth} levels {kind} in the certificate", message(content, pinned, value), pinned
            yield f"{depth} levels {kind} in another certificate", message(content, own, value, others=certificate(key.info(), b"\6", extra=deep)), own
    for count in (63, 64, 65):
        yield f"{count} revocations", message(content, own, value, revocations=der(0xa1, NULL * count)), own
        yield f"{count} digest algorithms", message(content, own, value, digests=der(0x31, name(SHA256, NULL) * count)), own
        yield f"{count} certificates", message(content, own, value, others=own * (count - 1)), own
        yield f"{count} attributes", message(content, own, **signed(*[attribute(NULL)] * (count - 2))), own
        yield f"{count} values of an attribute", message(content, own, **signed(attribute(NULL * count))), own
        pinned = certificate(key.info(), extra=NULL * (count - 7))
        yield f"{count} fields of the certificate", message(content, pinned, value), pinned
    for count in range(1, 6):
        extra = bytes([0x04, 0x80 | count]) + (5).to_bytes(count, "big") + bytes(5)
        yield f"length in {count} bytes, in revocations", message(content, own, value, revocations=der(0xa1, extra)), own
        pinned = certificate(key.info(), extra=extra)
        yield f"length in {count} bytes, in the certificate", message(content, pinned, value), pinned
    for size in (32767, 32768, 32769):
        yield f"message of {size} bytes", padded(lambda pad: message(content, own, value, revocations=der(0xa1, der(0x04, pad))), size), own
    for size in (16383, 16384, 16385):
        pinned = padded(lambda pad: certificate(key.info(), extra=der(0x04, pad)), size)
        yield f"certificate of {size} bytes", message(content, pinned, value), pinned
    for size in (4095, 4096, 4097):
        extra = padded(lambda pad: signed(attribute(der(0x04, pad)))["attributes"], size)
        body = extra[4:]
        yield f"attributes of {size} bytes", message(content, own, key.sign(der(0x31, body)), attributes=extra), own
    for size in (0, 1, 1023, 1024, 1025):
        yield f"signature of {size} bytes", message(content, own, value.ljust(size, b"\1")[:size]), own
